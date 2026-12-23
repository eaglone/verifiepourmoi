import CryptoKit
import Foundation
import Testing
@testable import VerifiePourMoi

// Tests de la réputation de numéros. Les documents sont signés PAR LE TEST avec une clé jetable :
// le vecteur signé fourni par le serveur viendra les compléter (voir PhoneReputationModels.swift).

private enum Fixture {
    static let future: Int64 = Int64(Date().timeIntervalSince1970) + 86_400

    static func entry(_ phone: String, status: String = "suspicious", extra: [String: JSONValue] = [:]) -> JSONValue {
        var object: [String: JSONValue] = ["phoneNumber": .string(phone), "status": .string(status), "confidence": .integer(90)]
        object.merge(extra) { _, new in new }
        return .object(object)
    }

    static func envelope(version: String, checksum: String, signature: String, payload: JSONValue) -> Data {
        CanonicalJSON.canonicalData(.object([
            "version": .string(version), "checksum": .string(checksum), "signature": .string(signature), "payload": payload,
        ]))
    }

    static func signed(_ payload: [String: JSONValue], version: String, key: Curve25519.Signing.PrivateKey) throws -> Data {
        let value = JSONValue.object(payload)
        let canonical = CanonicalJSON.canonicalData(value)
        let signature = try key.signature(for: canonical)
        return envelope(version: version, checksum: Hashing.sha256Hex(canonical), signature: signature.base64EncodedString(), payload: value)
    }

    static func fullPayload(_ entries: [JSONValue], expires: Int64 = future) -> [String: JSONValue] {
        ["kind": .string("full"), "expiresAt": .integer(expires), "phones": .array(entries)]
    }

    /// sha256 du JSON canonique de la liste triée (longueur puis ordre lexicographique), calculé indépendamment du code testé.
    static func listChecksum(_ entries: [JSONValue]) -> String {
        let sorted = entries.sorted {
            let a = $0.objectValue?["phoneNumber"]?.stringValue ?? "", b = $1.objectValue?["phoneNumber"]?.stringValue ?? ""
            return a.utf8.count != b.utf8.count ? a.utf8.count < b.utf8.count : a < b
        }
        return Hashing.sha256Hex(CanonicalJSON.canonicalData(.array(sorted)))
    }

    static func database(_ entries: [JSONValue], version: String = "2026.12.1", key: Curve25519.Signing.PrivateKey) throws -> PhoneReputationDatabase {
        let data = try signed(fullPayload(entries), version: version, key: key)
        return try PhoneReputationDatabase.full(from: ReputationDocumentVerifier.verify(data, publicKey: key.publicKey))
    }
}

// MARK: - Vérification

struct ReputationDocumentVerifierTests {
    private let key = Curve25519.Signing.PrivateKey()

    @Test func validDocumentIsAccepted() throws {
        let data = try Fixture.signed(Fixture.fullPayload([Fixture.entry("+33612345678")]), version: "2026.12.1", key: key)
        let document = try ReputationDocumentVerifier.verify(data, publicKey: key.publicKey)
        #expect(document.version == "2026.12.1")
        #expect(document.mode == "full")
    }

    @Test func modifiedPayloadIsRejected() throws {
        var payload = Fixture.fullPayload([Fixture.entry("+33612345678")])
        let original = try Fixture.signed(payload, version: "2026.12.1", key: key)
        // Même enveloppe (checksum et signature d'origine), payload modifié.
        let object = try #require(try CanonicalJSON.parse(original).objectValue)
        payload["phones"] = .array([Fixture.entry("+33699999999")])
        let tampered = Fixture.envelope(version: "2026.12.1", checksum: object["checksum"]?.stringValue ?? "",
                                        signature: object["signature"]?.stringValue ?? "", payload: .object(payload))
        #expect(throws: ReputationDocumentError.checksumMismatch) {
            try ReputationDocumentVerifier.verify(tampered, publicKey: key.publicKey)
        }
    }

    @Test func recomputedChecksumWithStaleSignatureIsRejected() throws {
        let payload = Fixture.fullPayload([Fixture.entry("+33612345678")])
        let original = try Fixture.signed(payload, version: "2026.12.1", key: key)
        let signature = try #require(try CanonicalJSON.parse(original).objectValue?["signature"]?.stringValue)
        var changed = payload
        changed["phones"] = .array([Fixture.entry("+33699999999")])
        let checksum = Hashing.sha256Hex(CanonicalJSON.canonicalData(.object(changed)))
        let forged = Fixture.envelope(version: "2026.12.1", checksum: checksum, signature: signature, payload: .object(changed))
        #expect(throws: ReputationDocumentError.badSignature) {
            try ReputationDocumentVerifier.verify(forged, publicKey: key.publicKey)
        }
    }

    @Test func wrongKeyIsRejected() throws {
        let data = try Fixture.signed(Fixture.fullPayload([]), version: "2026.12.1", key: key)
        #expect(throws: ReputationDocumentError.badSignature) {
            try ReputationDocumentVerifier.verify(data, publicKey: Curve25519.Signing.PrivateKey().publicKey)
        }
    }

    @Test func expiredDocumentIsRejected() throws {
        let past = Int64(Date().timeIntervalSince1970) - 10
        let data = try Fixture.signed(Fixture.fullPayload([], expires: past), version: "2026.12.1", key: key)
        #expect(throws: ReputationDocumentError.expired) {
            try ReputationDocumentVerifier.verify(data, publicKey: key.publicKey)
        }
    }

    @Test func malformedDocumentsAreRejected() throws {
        #expect(throws: ReputationDocumentError.malformed) { try ReputationDocumentVerifier.verify(Data("pas du json".utf8), publicKey: key.publicKey) }
        #expect(throws: ReputationDocumentError.malformed) { try ReputationDocumentVerifier.verify(Data("{\"version\":\"1\"}".utf8), publicKey: key.publicKey) }
        // Un nombre non entier ne peut pas être canonicalisé comme le serveur : document refusé.
        #expect(throws: ReputationDocumentError.malformed) {
            try ReputationDocumentVerifier.verify(Data(#"{"version":"1","checksum":"x","signature":"y","payload":{"expiresAt":1.5}}"#.utf8), publicKey: key.publicKey)
        }
    }

    @Test func embeddedProductionKeyIsAValidEd25519Key() throws {
        let raw = try #require(Data(base64Encoded: PhoneReputationPublicKey.rawBase64))
        #expect(raw.count == 32)
        _ = try PhoneReputationPublicKey.load()
    }
}

// MARK: - Base locale, delta, tri

struct PhoneReputationDatabaseTests {
    private let key = Curve25519.Signing.PrivateKey()

    @Test func entriesAreSortedByLengthThenLexicographically() throws {
        let database = try Fixture.database([
            Fixture.entry("+33612345678"), Fixture.entry("+4930123456"), Fixture.entry("+33162123456"), Fixture.entry("+2250712345678"),
        ], key: key)
        let order = database.sortedEntries.map(\.phoneNumber)
        #expect(order == ["+4930123456", "+33162123456", "+33612345678", "+2250712345678"])
    }

    @Test func callDirectoryNumbersAreAscendingAndOnlyVerifiedThreats() throws {
        let database = try Fixture.database([
            Fixture.entry("+33612345678", status: "verified_threat"), Fixture.entry("+33162123456", status: "verified_threat"),
            Fixture.entry("+33700000000", status: "suspicious"), Fixture.entry("+33800000000", status: "disputed"),
        ], key: key)
        let numbers = database.callDirectoryNumbers()
        #expect(numbers == [33162123456, 33612345678])
        #expect(numbers == numbers.sorted())
    }

    @Test func duplicatesAreRejected() throws {
        let data = try Fixture.signed(Fixture.fullPayload([Fixture.entry("+33612345678"), Fixture.entry("+33612345678")]), version: "2026.12.1", key: key)
        let document = try ReputationDocumentVerifier.verify(data, publicKey: key.publicKey)
        #expect(throws: ReputationDocumentError.duplicateEntry) { try PhoneReputationDatabase.full(from: document) }
    }

    @Test func invalidPhoneNumbersAreRejected() throws {
        let data = try Fixture.signed(Fixture.fullPayload([Fixture.entry("0612345678")]), version: "2026.12.1", key: key)
        let document = try ReputationDocumentVerifier.verify(data, publicKey: key.publicKey)
        #expect(throws: ReputationDocumentError.malformed) { try PhoneReputationDatabase.full(from: document) }
    }

    private func deltaDocument(
        base: String = "2026.12.1", version: String = "2026.12.2",
        removed: [JSONValue], added: [JSONValue], updated: [JSONValue],
        resulting: [JSONValue], count: Int64? = nil, checksum: String? = nil
    ) throws -> VerifiedReputationDocument {
        let payload: [String: JSONValue] = [
            "kind": .string("delta"), "baseVersion": .string(base), "expiresAt": .integer(Fixture.future),
            "removed": .array(removed), "added": .array(added), "updated": .array(updated),
            "resultCount": .integer(count ?? Int64(resulting.count)),
            "resultPhonesChecksum": .string(checksum ?? Fixture.listChecksum(resulting)),
        ]
        return try ReputationDocumentVerifier.verify(Fixture.signed(payload, version: version, key: key), publicKey: key.publicKey)
    }

    @Test func deltaRemovesAddsAndUpdates() throws {
        let base = try Fixture.database([
            Fixture.entry("+33612345678"), Fixture.entry("+33162123456"), Fixture.entry("+33700000000"),
        ], key: key)
        let updated = Fixture.entry("+33162123456", status: "verified_threat")
        let added = Fixture.entry("+33800000000")
        let resulting = [Fixture.entry("+33612345678"), updated, added]
        let delta = try deltaDocument(removed: [.string("+33700000000")], added: [added], updated: [updated], resulting: resulting)

        let result = try base.applying(delta: delta)
        #expect(result.version == "2026.12.2")
        #expect(result.count == 3)
        #expect(result.lookup("+33700000000") == nil)
        #expect(result.lookup("+33162123456")?.reputationStatus == .verifiedThreat)
        #expect(result.lookup("+33800000000") != nil)
        #expect(result.phonesChecksum() == Fixture.listChecksum(resulting))
    }

    @Test func deltaWithWrongBaseVersionIsRejected() throws {
        let base = try Fixture.database([Fixture.entry("+33612345678")], key: key)
        let delta = try deltaDocument(base: "2026.11.9", removed: [], added: [], updated: [], resulting: [Fixture.entry("+33612345678")])
        #expect(throws: ReputationDocumentError.baseVersionMismatch) { try base.applying(delta: delta) }
    }

    @Test func deltaWithWrongResultCountOrChecksumIsRejected() throws {
        let base = try Fixture.database([Fixture.entry("+33612345678")], key: key)
        let kept = [Fixture.entry("+33612345678")]
        let badCount = try deltaDocument(removed: [], added: [], updated: [], resulting: kept, count: 5)
        #expect(throws: ReputationDocumentError.resultMismatch) { try base.applying(delta: badCount) }
        let badChecksum = try deltaDocument(removed: [], added: [], updated: [], resulting: kept, checksum: String(repeating: "0", count: 64))
        #expect(throws: ReputationDocumentError.resultMismatch) { try base.applying(delta: badChecksum) }
    }

    @Test func deltaDuplicateInAddedAndUpdatedIsRejected() throws {
        let base = try Fixture.database([Fixture.entry("+33612345678")], key: key)
        let same = Fixture.entry("+33700000000")
        let delta = try deltaDocument(removed: [], added: [same], updated: [same], resulting: [Fixture.entry("+33612345678"), same])
        #expect(throws: ReputationDocumentError.duplicateEntry) { try base.applying(delta: delta) }
    }

    @Test func fileRoundTripKeepsEverythingAndTamperedFileIsRefused() throws {
        let database = try Fixture.database([Fixture.entry("+33612345678"), Fixture.entry("+33162123456")], key: key)
        let restored = try PhoneReputationDatabase(fileData: database.fileRepresentation())
        #expect(restored == database)

        let text = try #require(String(data: database.fileRepresentation(), encoding: .utf8))
        let tampered = Data(text.replacingOccurrences(of: "+33612345678", with: "+33699999999").utf8)
        #expect(throws: ReputationDocumentError.resultMismatch) { try PhoneReputationDatabase(fileData: tampered) }
    }

    @Test func expiryIsDetected() throws {
        let database = try Fixture.database([], key: key)
        #expect(!database.isExpired())
        #expect(database.isExpired(now: database.expiresAt.addingTimeInterval(1)))
    }
}

// MARK: - Store, synchronisation

private final class MemoryStorage: PhoneReputationStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    var failWrites = false
    func load() -> Data? { lock.withLock { data } }
    func save(_ data: Data) throws {
        if failWrites { throw CocoaError(.fileWriteOutOfSpace) }
        lock.withLock { self.data = data }
    }
}

private final class MemoryState: PhoneReputationStateStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var state = PhoneReputationSyncState()
    func load() -> PhoneReputationSyncState { lock.withLock { state } }
    func save(_ state: PhoneReputationSyncState) { lock.withLock { self.state = state } }
}

/// Faux serveur : réponses programmées, aucun appel réseau.
private final class MockClient: PhoneReputationClient, @unchecked Sendable {
    private let lock = NSLock()
    var versionReplies: [Result<VersionReply, PhoneReputationError>] = []
    var updatesReplies: [Result<UpdatesReply, PhoneReputationError>] = []
    private(set) var updatesSince: [String?] = []
    private(set) var versionCalls = 0
    var checkReply: Result<PhoneCheckResponse, PhoneReputationError> = .failure(.transport)
    var reportReply: Result<ReportReceipt, PhoneReputationError> = .failure(.transport)
    var statusReply: Result<String, PhoneReputationError> = .failure(.transport)
    private(set) var reportBodies: [Data] = []
    private(set) var statusTokens: [String] = []

    func version(etag: String?) async throws -> VersionReply {
        try lock.withLock { versionCalls += 1; return try (versionReplies.isEmpty ? .failure(.transport) : versionReplies.removeFirst()).get() }
    }
    func updates(since: String?) async throws -> UpdatesReply {
        try lock.withLock { updatesSince.append(since); return try (updatesReplies.isEmpty ? .failure(.transport) : updatesReplies.removeFirst()).get() }
    }
    func check(phoneNumber: String) async throws -> PhoneCheckResponse { try checkReply.get() }
    func submitReport(_ body: Data) async throws -> ReportReceipt { lock.withLock { reportBodies.append(body) }; return try reportReply.get() }
    func reportStatus(id: String, trackingToken: String) async throws -> String { lock.withLock { statusTokens.append(trackingToken) }; return try statusReply.get() }
}

struct PhoneReputationSyncTests {
    private let key = Curve25519.Signing.PrivateKey()

    private func makeSync(client: MockClient, storage: MemoryStorage = MemoryStorage(), enabled: Bool = true,
                          now: @escaping @Sendable () -> Date = { Date() }) -> (PhoneReputationSync, PhoneReputationStore) {
        let store = PhoneReputationStore(storage: storage, stateStorage: MemoryState())
        return (PhoneReputationSync(client: client, store: store, publicKey: key.publicKey, isEnabled: { enabled }, now: now), store)
    }

    private func fullDocument(_ entries: [JSONValue], version: String) throws -> UpdatesReply {
        .document(try Fixture.signed(Fixture.fullPayload(entries), version: version, key: key))
    }

    @Test func firstLaunchInstallsTheFullDatabase() async throws {
        let client = MockClient()
        client.updatesReplies = [.success(try fullDocument([Fixture.entry("+33612345678", status: "verified_threat")], version: "2026.12.1"))]
        let (sync, store) = makeSync(client: client)
        let outcome = await sync.sync()
        #expect(outcome == .installed(version: "2026.12.1"))
        #expect(client.updatesSince == [nil])           // sans `since` au premier lancement
        let verdict = await store.lookup("+33612345678")
        #expect(verdict.status == .verifiedThreat)
        #expect(await store.snapshot().state.lastSyncedAt != nil)
    }

    @Test func nothingIsSentWhenOnlineVerificationIsDisabled() async {
        let client = MockClient()
        let (sync, _) = makeSync(client: client, enabled: false)
        #expect(await sync.sync() == .disabled)
        #expect(client.versionCalls == 0 && client.updatesSince.isEmpty)
    }

    @Test func serverWithNothingPublishedIsNotAnError() async {
        let client = MockClient()
        client.updatesReplies = [.failure(.unavailable)]
        let (sync, store) = makeSync(client: client)
        let outcome = await sync.sync()
        #expect(outcome == .nothingPublished)
        #expect(outcome.isSuccess)
        #expect(await store.snapshot().database == nil)
    }

    @Test func offlineServerKeepsTheCurrentDatabase() async throws {
        let client = MockClient()
        client.updatesReplies = [.success(try fullDocument([Fixture.entry("+33612345678")], version: "2026.12.1")), .failure(.transport)]
        client.versionReplies = [.failure(.transport)]
        let (sync, store) = makeSync(client: client)
        _ = await sync.sync()
        let outcome = await sync.sync(force: true)
        #expect(outcome == .offline)
        #expect(await store.lookup("+33612345678").status == .suspicious)   // la base reste utilisable hors ligne
    }

    @Test func invalidSignatureIsRejectedAndOldDatabaseKept() async throws {
        let client = MockClient()
        let other = Curve25519.Signing.PrivateKey()
        let forged = try Fixture.signed(Fixture.fullPayload([Fixture.entry("+33699999999")]), version: "2026.12.2", key: other)
        client.updatesReplies = [
            .success(try fullDocument([Fixture.entry("+33612345678")], version: "2026.12.1")),
            .success(.document(forged)),
        ]
        client.versionReplies = [.success(.current(version: "2026.12.2", etag: nil))]
        let (sync, store) = makeSync(client: client)
        _ = await sync.sync()
        let outcome = await sync.sync(force: true)
        #expect(outcome == .rejected)
        #expect(await store.snapshot().database?.version == "2026.12.1")
        #expect(await store.lookup("+33699999999").status == .unknown)
    }

    @Test func unchangedVersionNeedsNoDownload() async throws {
        let client = MockClient()
        client.updatesReplies = [.success(try fullDocument([Fixture.entry("+33612345678")], version: "2026.12.1"))]
        client.versionReplies = [.success(.notModified)]
        let (sync, _) = makeSync(client: client)
        _ = await sync.sync()
        #expect(await sync.sync(force: true) == .upToDate)
        #expect(client.updatesSince.count == 1)
    }

    @Test func recentCheckIsSkippedWithoutForce() async throws {
        let client = MockClient()
        client.updatesReplies = [.success(try fullDocument([Fixture.entry("+33612345678")], version: "2026.12.1"))]
        let (sync, _) = makeSync(client: client)
        _ = await sync.sync()
        #expect(await sync.sync() == .skippedRecent)
        #expect(client.versionCalls == 0)
    }

    @Test func deltaIsAppliedFromTheLocalVersion() async throws {
        let client = MockClient()
        let first = [Fixture.entry("+33612345678"), Fixture.entry("+33700000000")]
        let added = Fixture.entry("+33800000000")
        let deltaPayload: [String: JSONValue] = [
            "kind": .string("delta"), "baseVersion": .string("2026.12.1"), "expiresAt": .integer(Fixture.future),
            "removed": .array([.string("+33700000000")]), "added": .array([added]), "updated": .array([]),
            "resultCount": .integer(2), "resultPhonesChecksum": .string(Fixture.listChecksum([Fixture.entry("+33612345678"), added])),
        ]
        client.updatesReplies = [.success(try fullDocument(first, version: "2026.12.1")),
                                 .success(.document(try Fixture.signed(deltaPayload, version: "2026.12.2", key: key)))]
        client.versionReplies = [.success(.current(version: "2026.12.2", etag: nil))]
        let (sync, store) = makeSync(client: client)
        _ = await sync.sync()
        let outcome = await sync.sync(force: true)
        #expect(outcome == .installed(version: "2026.12.2"))
        #expect(client.updatesSince == [nil, "2026.12.1"])
        #expect(await store.lookup("+33700000000").status == .unknown)
        #expect(await store.lookup("+33800000000").status == .suspicious)
    }

    @Test func inapplicableDeltaFallsBackToTheFullDocument() async throws {
        let client = MockClient()
        let badDelta: [String: JSONValue] = [
            "kind": .string("delta"), "baseVersion": .string("2026.12.1"), "expiresAt": .integer(Fixture.future),
            "removed": .array([]), "added": .array([]), "updated": .array([]),
            "resultCount": .integer(99), "resultPhonesChecksum": .string(String(repeating: "0", count: 64)),
        ]
        client.updatesReplies = [
            .success(try fullDocument([Fixture.entry("+33612345678")], version: "2026.12.1")),
            .success(.document(try Fixture.signed(badDelta, version: "2026.12.2", key: key))),
            .success(try fullDocument([Fixture.entry("+33612345678"), Fixture.entry("+33800000000")], version: "2026.12.2")),
        ]
        client.versionReplies = [.success(.current(version: "2026.12.2", etag: nil))]
        let (sync, store) = makeSync(client: client)
        _ = await sync.sync()
        #expect(await sync.sync(force: true) == .installed(version: "2026.12.2"))
        #expect(client.updatesSince == [nil, "2026.12.1", nil])
        #expect(await store.snapshot().database?.count == 2)
    }

    @Test func failedWriteKeepsThePreviousDatabase() async throws {
        let storage = MemoryStorage()
        let client = MockClient()
        client.updatesReplies = [.success(try fullDocument([Fixture.entry("+33612345678")], version: "2026.12.1")),
                                 .success(try fullDocument([Fixture.entry("+33699999999")], version: "2026.12.2"))]
        client.versionReplies = [.success(.current(version: "2026.12.2", etag: nil))]
        let (sync, store) = makeSync(client: client, storage: storage)
        _ = await sync.sync()
        storage.failWrites = true
        let outcome = await sync.sync(force: true)
        #expect(outcome == .failed)
        #expect(await store.snapshot().database?.version == "2026.12.1")
        // Le fichier précédent est intact : un redémarrage retrouve l'ancienne base.
        let reloaded = PhoneReputationStore(storage: storage, stateStorage: MemoryState())
        await reloaded.loadStored()
        #expect(await reloaded.snapshot().database?.version == "2026.12.1")
    }

    /// Collecte les listes publiées pour l'extension d'appels, sans toucher au dossier partagé réel.
    private final class PublishedLists: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [[Int64]] = []
        var lists: [[Int64]] { lock.withLock { stored } }
        func record(_ numbers: [Int64]) { lock.withLock { stored.append(numbers) } }
    }

    @Test func onlyVerifiedThreatsArePublishedForBlockingOnInstallAndReload() async throws {
        let published = PublishedLists()
        let storage = MemoryStorage()
        let store = PhoneReputationStore(storage: storage, stateStorage: MemoryState(), publishVerifiedThreats: { published.record($0) })
        let database = try Fixture.database([
            Fixture.entry("+33612345678", status: "verified_threat"), Fixture.entry("+33162123456", status: "verified_threat"),
            Fixture.entry("+33700000000", status: "suspicious"), Fixture.entry("+33800000000", status: "disputed"),
        ], key: key)
        try await store.install(database)
        // Seules les menaces vérifiées, en ordre croissant : ni « suspect » ni « contesté » ne sont jamais bloqués.
        #expect(published.lists == [[33162123456, 33612345678]])

        // Au redémarrage, la liste est republiée à partir de la base enregistrée.
        let reloaded = PhoneReputationStore(storage: storage, stateStorage: MemoryState(), publishVerifiedThreats: { published.record($0) })
        await reloaded.loadStored()
        #expect(published.lists.last == [33162123456, 33612345678])

        // Une nouvelle base sans menace vérifiée publie une liste vide : les anciens blocages disparaissent.
        let withoutThreat = try Fixture.database([Fixture.entry("+33700000000", status: "suspicious")], version: "2026.12.2", key: key)
        try await store.install(withoutThreat)
        #expect(published.lists.last == [])
    }

    @Test func storeWithoutHookPublishesNothingAndStillWorks() async throws {
        let store = PhoneReputationStore(storage: MemoryStorage(), stateStorage: MemoryState())
        try await store.install(Fixture.database([Fixture.entry("+33612345678", status: "verified_threat")], key: key))
        #expect(await store.lookup("+33612345678").status == .verifiedThreat)
    }

    @Test func expiredDatabaseStillShowsKnownThreatsButIsMarkedOld() async throws {
        let client = MockClient()
        client.updatesReplies = [.success(try fullDocument([Fixture.entry("+33612345678", status: "verified_threat")], version: "2026.12.1"))]
        let (sync, store) = makeSync(client: client)
        _ = await sync.sync()
        let future = Date().addingTimeInterval(10 * 86_400)
        let known = await store.lookup("+33612345678", now: future)
        #expect(known.status == .verifiedThreat)
        #expect(known.source == .localBase(version: "2026.12.1", expired: true))
        let unknown = await store.lookup("+33000000000", now: future)
        #expect(unknown.status == .unknown)
    }
}

// MARK: - Règles d'affichage

struct PhoneReputationPresenterTests {
    private func verdict(_ status: ReputationStatus, source: PhoneReputationVerdict.Source = .localBase(version: "1", expired: false)) -> PhoneReputationVerdict {
        PhoneReputationVerdict(e164: "+33612345678", status: status, confidence: .percent(80), threatCategory: nil, numberCategory: .mobile, source: source)
    }

    @Test func unknownIsNeverPresentedAsSafe() {
        let presentation = PhoneReputationPresenter.present(verdict(.unknown))
        let text = (presentation.title + presentation.summary).lowercased()
        #expect(presentation.tone == .neutral)
        #expect(presentation.title == "Numéro inconnu")
        #expect(!text.contains("sûr") && !text.contains("sécurisé"))
        #expect(text.contains("pas dire") && text.contains("fiable"))
    }

    @Test func onlyVerifiedThreatIsAStrongWarning() {
        #expect(PhoneReputationPresenter.present(verdict(.verifiedThreat)).tone == .strongWarning)
        #expect(PhoneReputationPresenter.present(verdict(.suspicious)).tone == .toVerify)
        #expect(PhoneReputationPresenter.present(verdict(.disputed)).tone == .toVerify)
        #expect(PhoneReputationPresenter.present(verdict(.unknown)).tone == .neutral)
    }

    @Test func spoofingNoticeIsAlwaysShown() {
        for status in [ReputationStatus.unknown, .suspicious, .disputed, .verifiedThreat] {
            #expect(PhoneReputationPresenter.present(verdict(status)).spoofingNotice.contains("usurpé"))
        }
    }

    @Test func suspiciousIsNotPresentedAsProofOfFraud() {
        let summary = PhoneReputationPresenter.present(verdict(.suspicious)).summary.lowercased()
        #expect(summary.contains("pas une preuve") || summary.contains("ne suffisent pas"))
    }

    @Test func missingOrStaleDataIsAnnounced() {
        #expect(PhoneReputationPresenter.present(verdict(.unknown, source: .noLocalBase)).dataNotice != nil)
        #expect(PhoneReputationPresenter.present(verdict(.unknown, source: .localBase(version: "1", expired: true))).dataNotice != nil)
        #expect(PhoneReputationPresenter.present(verdict(.unknown)).dataNotice == nil)
    }

    @Test func confidenceIsShownSeparatelyFromRisk() {
        let details = PhoneReputationPresenter.present(verdict(.suspicious)).details
        #expect(details.contains { $0.hasPrefix("Confiance dans les données") })
    }

    @Test func unknownServerStatusBecomesUnknownNeverSafe() {
        #expect(ReputationStatus(serverValue: "safe") == .unknown)
        #expect(ReputationStatus(serverValue: nil) == .unknown)
        #expect(ReputationStatus(serverValue: "verified_threat") == .verifiedThreat)
    }

    @Test func checkResponseIsParsedLeniently() throws {
        let data = Data(#"{"status":"unknown","reputationStatus":"disputed","confidence":"high","threatCategory":"fake_parcel","numberCategory":"mobile","warning":"caller_id_can_be_spoofed"}"#.utf8)
        let response = try #require(PhoneCheckResponse(data: data))
        #expect(response.reputationStatus == .disputed)
        #expect(response.confidence == .label("high"))
        #expect(response.numberCategory == .mobile)
        #expect(response.warning == "caller_id_can_be_spoofed")
        #expect(PhoneCheckResponse(data: Data("pas du json".utf8)) == nil)
    }
}

// MARK: - Signalements

struct ReportServiceTests {
    private let now = Date()
    private func draft(number: String = "06 12 34 56 78", daysAgo: Int = 2, comment: String = "", consent: Bool = true) -> PhoneReportDraft {
        PhoneReportDraft(phoneNumber: number, category: .fakeBankAdvisor,
                         approximateDate: Calendar.current.date(byAdding: .day, value: -daysAgo, to: now) ?? now,
                         comment: comment, consent: consent)
    }
    private func service(_ client: MockClient, secrets: InMemorySecretStore = InMemorySecretStore()) -> (ReportService, URL) {
        let url = FileManager.default.temporaryDirectory.appending(path: "reports-\(UUID().uuidString).json")
        return (ReportService(client: client, secrets: secrets, ledgerURL: url), url)
    }

    @Test func validationRules() {
        #expect(draft().validate(now: now).isEmpty)
        #expect(draft(number: "abc").validate(now: now).contains(.invalidNumber))
        #expect(draft(daysAgo: 91).validate(now: now).contains(.dateTooOld))
        #expect(draft(daysAgo: 90).validate(now: now).isEmpty)
        #expect(draft(daysAgo: -1).validate(now: now).contains(.dateInFuture))
        #expect(draft(comment: String(repeating: "a", count: 501)).validate(now: now).contains(.commentTooLong))
        #expect(draft(comment: String(repeating: "a", count: 500)).validate(now: now).isEmpty)
        #expect(draft(consent: false).validate(now: now).contains(.consentMissing))
    }

    @Test func personalDataInCommentIsRefused() {
        #expect(draft(comment: "écrivez à jean.dupont@exemple.fr").validate(now: now).contains(.commentContainsPersonalData))
        #expect(draft(comment: "il rappelait au 06 98 76 54 32").validate(now: now).contains(.commentContainsPersonalData))
        #expect(draft(comment: "carte 4970 1234 5678 9012").validate(now: now).contains(.commentContainsPersonalData))
        #expect(draft(comment: "Il a parlé d’un colis vers 14h30").validate(now: now).isEmpty)
        #expect(draft(comment: "FR76 3000 6000 0112 3456 7890 189").validate(now: now).contains(.commentContainsPersonalData))
        #expect(draft(comment: "rappel au +33 6 12 34 56 78").validate(now: now).contains(.commentContainsPersonalData))
        #expect(draft(comment: "numéro sans espaces 0612345678").validate(now: now).contains(.commentContainsPersonalData))
    }

    @Test func datesAndTimesInCommentAreNotMistakenForPersonalData() {
        #expect(draft(comment: "Appel le 12 03 2026 à 14h30").validate(now: now).isEmpty)
        #expect(draft(comment: "appelé le 12/03/2026 puis le 13/03/2026 vers 9 45").validate(now: now).isEmpty)
        #expect(draft(comment: "Ils demandaient 500 euros pour un colis de 3 kg").validate(now: now).isEmpty)
    }

    @Test func missingTrackingTokenIsReportedClearly() async throws {
        /// Trousseau qui refuse d'écrire un jeton de suivi (mais accepte l'identifiant d'installation).
        final class TokenRefusingStore: SecretStore, @unchecked Sendable {
            private let inner = InMemorySecretStore()
            func string(for account: String) -> String? { inner.string(for: account) }
            func set(_ value: String, for account: String) throws {
                if account.hasPrefix("reportToken.") { throw KeychainError(status: -25299) }
                try inner.set(value, for: account)
            }
            func remove(_ account: String) { inner.remove(account) }
        }
        let client = MockClient()
        client.reportReply = .success(ReportReceipt(id: "rep_lost", status: "pending_verification", trackingToken: "tok"))
        let url = FileManager.default.temporaryDirectory.appending(path: "reports-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let service = ReportService(client: client, secrets: TokenRefusingStore(), ledgerURL: url)

        // Le signalement est bien envoyé et enregistré, mais son suivi ne peut pas être relu.
        _ = try await service.submit(draft(), now: now)
        await #expect(throws: ReportError.trackingUnavailable) { try await service.refresh(id: "rep_lost", now: now) }
        #expect(ReportError.trackingUnavailable.message.contains("suivi"))
    }

    @Test func numberIsNormalizedToE164() throws {
        #expect(draft(number: "06 12 34 56 78").normalizedNumber == "+33612345678")
        #expect(draft(number: "07.12.34.56.78").normalizedNumber == "+33712345678")
        #expect(draft(number: "+33 6 12 34 56 78").normalizedNumber == "+33612345678")
    }

    @Test func requestBodyContainsOnlyTheContractFields() throws {
        let installation = UUID().uuidString.lowercased()
        let body = try draft(comment: "Faux conseiller").requestBody(installationId: installation)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(object.keys) == ["phoneNumber", "category", "approximateDate", "comment", "consent", "installationId"])
        #expect(object["phoneNumber"] as? String == "+33612345678")
        #expect(object["consent"] as? Bool == true)
        #expect(object["installationId"] as? String == installation)
        let date = try #require(object["approximateDate"] as? String)
        #expect(date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)
        // Sans commentaire, le champ est absent.
        let bare = try JSONSerialization.jsonObject(with: draft().requestBody(installationId: installation)) as? [String: Any]
        #expect(bare?["comment"] == nil)
    }

    @Test func installationIdentityIsAStableRandomUUID() throws {
        let secrets = InMemorySecretStore()
        let first = try InstallationIdentity(secrets: secrets).current()
        let second = try InstallationIdentity(secrets: secrets).current()
        #expect(first == second)
        #expect(UUID(uuidString: first) != nil)
        #expect(try InstallationIdentity(secrets: InMemorySecretStore()).current() != first)
    }

    @Test func acceptedReportStoresTokenInTheKeychainStoreAndMasksTheNumber() async throws {
        let client = MockClient()
        client.reportReply = .success(ReportReceipt(id: "rep_123", status: "pending_verification", trackingToken: "secret-token"))
        let secrets = InMemorySecretStore()
        let (service, url) = service(client, secrets: secrets)
        defer { try? FileManager.default.removeItem(at: url) }

        let record = try await service.submit(draft(), now: now)
        #expect(record.id == "rep_123")
        #expect(record.reportStatus == .pendingVerification)
        #expect(secrets.string(for: "reportToken.rep_123") == "secret-token")
        #expect(!record.maskedNumber.contains("612345678"))
        // Le jeton n'est écrit dans aucun fichier.
        let ledger = try String(contentsOf: url, encoding: .utf8)
        #expect(!ledger.contains("secret-token") && !ledger.contains("612345678"))
        #expect(await service.records.count == 1)
    }

    @Test func serverFailuresNeverLookLikeSuccess() async throws {
        let cases: [(PhoneReputationError, ReportError)] = [
            (.rateLimited(retryAfter: 60), .tooManyReports), (.duplicate, .duplicate), (.rejected, .rejected),
            (.transport, .offline), (.unavailable, .unavailable), (.unexpectedStatus(500), .failed),
        ]
        for (serverError, expected) in cases {
            let client = MockClient()
            client.reportReply = .failure(serverError)
            let (service, url) = service(client)
            defer { try? FileManager.default.removeItem(at: url) }
            await #expect(throws: expected) { try await service.submit(draft(), now: now) }
            #expect(await service.records.isEmpty)
        }
        #expect(ReportError.tooManyReports.message == "Trop de signalements, réessayez plus tard.")
        #expect(ReportError.duplicate.message.contains("déjà reçu"))
    }

    @Test func invalidDraftIsNeverSent() async {
        let client = MockClient()
        let (service, url) = service(client)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: ReportError.self) { try await service.submit(draft(consent: false), now: now) }
        #expect(client.reportBodies.isEmpty)
    }

    @Test func statusIsReadFromTheServerWithTheStoredToken() async throws {
        let client = MockClient()
        client.reportReply = .success(ReportReceipt(id: "rep_9", status: "pending_verification", trackingToken: "tok-9"))
        client.statusReply = .success("accepted")
        let (service, url) = service(client)
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await service.submit(draft(), now: now)
        let updated = try await service.refresh(id: "rep_9", now: now)
        #expect(updated.reportStatus == .accepted)
        #expect(client.statusTokens == ["tok-9"])
        #expect(ReportStatus.accepted.label == "Pris en compte")   // jamais « publié »
    }

    @Test func allTwelveCategoriesAreOffered() {
        #expect(ReportCategory.allCases.count == 12)
        #expect(Set(ReportCategory.allCases.map(\.serverValue)).count == 12)
    }
}
