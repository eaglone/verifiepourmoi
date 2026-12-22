import CryptoKit
import Foundation
import Testing
@testable import VerifiePourMoi

/// Vecteur de test du serveur (`docs/test-vectors/phone-reputation.json` du dépôt serveur) : réponses exactes du
/// serveur signées avec la clé de TEST jetable. Copier le fichier à côté de ce test sous le nom
/// `phone-reputation.json` ; tant qu'il est absent, ces tests sont ignorés (et signalés comme tels).
///
/// Format attendu : { fullV1, fullV2, deltaV1toV2 }, chacun { response, canonicalPayload }.
private enum Vector {
    /// Clé de TEST : uniquement dans la cible de tests, jamais compilée dans l'app.
    static let testKeyBase64 = "sbf65LEBI89SKYEqkbfNFR2LUjpDEmN+YSN8STtr/ak="

    private final class BundleToken {}

    /// Le fichier est copié dans le bundle de tests (dossier synchronisé) ; à défaut, on le cherche à côté de ce source.
    static let url: URL = Bundle(for: BundleToken.self).url(forResource: "phone-reputation", withExtension: "json")
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "phone-reputation.json")
    static var isPresent: Bool { FileManager.default.fileExists(atPath: url.path) }

    struct Case {
        let response: Data               // réponse du serveur, ré-encodée (l'ordre des clés n'a pas d'importance)
        let payload: JSONValue
        let canonicalPayload: String
    }

    static func testKey() throws -> Curve25519.Signing.PublicKey {
        try Curve25519.Signing.PublicKey(rawRepresentation: #require(Data(base64Encoded: testKeyBase64)))
    }

    static func load(_ name: String) throws -> Case {
        let root = try #require(try CanonicalJSON.parse(Data(contentsOf: url)).objectValue)
        let item = try #require(root[name]?.objectValue, "section \(name) absente du vecteur")
        let response = try #require(item["response"], "response absente de \(name)")
        let payload = try #require(response.objectValue?["payload"])
        let canonical = try #require(item["canonicalPayload"]?.stringValue)
        return Case(response: CanonicalJSON.canonicalData(response), payload: payload, canonicalPayload: canonical)
    }

    /// Date de référence : juste après la génération du document, donc avant son expiration.
    static func now(for item: Case) throws -> Date {
        let object = try #require(item.payload.objectValue)
        guard case .integer(let generated)? = object["generatedAt"] else { throw ReputationDocumentError.malformed }
        return Date(timeIntervalSince1970: TimeInterval(generated + 1))
    }
}

@Suite(.enabled(if: Vector.isPresent, "phone-reputation.json absent : copier le vecteur du serveur à côté de ce fichier"))
struct PhoneReputationVectorTests {
    @Test(arguments: ["fullV1", "fullV2", "deltaV1toV2"])
    func canonicalPayloadMatchesServerByteForByte(name: String) throws {
        let item = try Vector.load(name)
        #expect(String(decoding: CanonicalJSON.canonicalData(item.payload), as: UTF8.self) == item.canonicalPayload)
    }

    @Test(arguments: ["fullV1", "fullV2", "deltaV1toV2"])
    func checksumAndSignatureAreValid(name: String) throws {
        let item = try Vector.load(name)
        let document = try ReputationDocumentVerifier.verify(item.response, publicKey: Vector.testKey(), now: Vector.now(for: item))
        #expect(Hashing.sha256Hex(Data(item.canonicalPayload.utf8)) == document.checksum)
    }

    @Test func deltaV1toV2ProducesFullV2() throws {
        let key = try Vector.testKey()
        let v1 = try Vector.load("fullV1"), v2 = try Vector.load("fullV2"), delta = try Vector.load("deltaV1toV2")
        let base = try PhoneReputationDatabase.full(from: ReputationDocumentVerifier.verify(v1.response, publicKey: key, now: Vector.now(for: v1)))
        let result = try base.applying(delta: ReputationDocumentVerifier.verify(delta.response, publicKey: key, now: Vector.now(for: delta)))
        let expected = try PhoneReputationDatabase.full(from: ReputationDocumentVerifier.verify(v2.response, publicKey: key, now: Vector.now(for: v2)))

        #expect(result.version == expected.version)
        #expect(result.sortedEntries.map(\.json) == expected.sortedEntries.map(\.json))
        // Même liste que `fullV2.payload.phones`, dans l'ordre du serveur.
        let phones = try #require(v2.payload.objectValue?["phones"])
        #expect(CanonicalJSON.canonicalData(.array(result.sortedEntries.map(\.json))) == CanonicalJSON.canonicalData(phones))
    }

    @Test func payloadModifiedByOneCharacterIsRejected() throws {
        let item = try Vector.load("fullV1")
        let text = String(decoding: item.response, as: UTF8.self)
        let tampered = text.replacingOccurrences(of: "\"type\":\"phone-reputation\"", with: "\"type\":\"phone-reputatioo\"")
        #expect(tampered != text)
        #expect(throws: ReputationDocumentError.checksumMismatch) {
            try ReputationDocumentVerifier.verify(Data(tampered.utf8), publicKey: Vector.testKey(), now: Vector.now(for: item))
        }
    }

    @Test func wrongKeyIsRejected() throws {
        let item = try Vector.load("fullV1")
        #expect(throws: ReputationDocumentError.badSignature) {
            try ReputationDocumentVerifier.verify(item.response, publicKey: PhoneReputationPublicKey.load(), now: Vector.now(for: item))
        }
    }

    @Test func expiredDocumentIsRejected() throws {
        let item = try Vector.load("fullV1")
        guard case .integer(let expiry)? = item.payload.objectValue?["expiresAt"] else { throw ReputationDocumentError.malformed }
        #expect(throws: ReputationDocumentError.expired) {
            try ReputationDocumentVerifier.verify(item.response, publicKey: Vector.testKey(), now: Date(timeIntervalSince1970: TimeInterval(expiry + 1)))
        }
    }

    /// (d) Les valeurs annoncées par le delta du serveur sont bien celles de la base reconstruite.
    @Test func deltaAnnouncedResultMatchesRebuiltDatabase() throws {
        let key = try Vector.testKey()
        let v1 = try Vector.load("fullV1"), delta = try Vector.load("deltaV1toV2")
        let base = try PhoneReputationDatabase.full(from: ReputationDocumentVerifier.verify(v1.response, publicKey: key, now: Vector.now(for: v1)))
        let result = try base.applying(delta: ReputationDocumentVerifier.verify(delta.response, publicKey: key, now: Vector.now(for: delta)))
        let payload = try #require(delta.payload.objectValue)
        guard case .integer(let count)? = payload["resultCount"] else { throw ReputationDocumentError.malformed }
        #expect(Int64(result.sortedEntries.count) == count)
        let announced = try #require(payload["resultPhonesChecksum"]?.stringValue)
        let phones = JSONValue.array(result.sortedEntries.map(\.json))
        #expect(Hashing.sha256Hex(CanonicalJSON.canonicalData(phones)) == announced)
    }

    /// (e) Un delta dont `baseVersion` n'est pas la version locale est refusé (l'app retélécharge alors la base complète).
    @Test func deltaWithWrongBaseVersionIsRejected() throws {
        let key = try Vector.testKey()
        let v2 = try Vector.load("fullV2"), delta = try Vector.load("deltaV1toV2")
        let base = try PhoneReputationDatabase.full(from: ReputationDocumentVerifier.verify(v2.response, publicKey: key, now: Vector.now(for: v2)))
        let document = try ReputationDocumentVerifier.verify(delta.response, publicKey: key, now: Vector.now(for: delta))
        #expect(throws: ReputationDocumentError.baseVersionMismatch) { try base.applying(delta: document) }
    }
}
