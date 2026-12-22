import CryptoKit
import XCTest
@testable import VerifiePourMoi

/// Étape 1 : canonicalisation et signature, validées contre les vecteurs générés par le serveur (DevVectors).
final class CanonicalJSONTests: XCTestCase {
    // MARK: - Aides

    private func vectors() throws -> [String: JSONValue] {
        let value = try CanonicalJSON.parse(Data(DevVectors.vectorsJSON.utf8))
        return try XCTUnwrap(value.objectValue)
    }

    private func vectorString(_ section: String, _ field: String) throws -> String {
        let sectionValue = try XCTUnwrap(try vectors()[section]?.objectValue, "section \(section)")
        return try XCTUnwrap(sectionValue[field]?.stringValue, "\(section).\(field)")
    }

    private func payload(of documentJSON: String) throws -> JSONValue {
        let document = try CanonicalJSON.parse(Data(documentJSON.utf8))
        return try XCTUnwrap(document.objectValue?["payload"])
    }

    private func devKey() throws -> Curve25519.Signing.PublicKey {
        let hex = try XCTUnwrap(try vectors()["publicKeyRawHex"]?.stringValue)
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(try XCTUnwrap(UInt8(hex[index..<next], radix: 16)))
            index = next
        }
        XCTAssertEqual(bytes.count, 32)
        return try Curve25519.Signing.PublicKey(rawRepresentation: Data(bytes))
    }

    // MARK: - 1. Canonicalisation : octet pour octet contre le serveur

    func testManifestCanonicalPayloadMatchesServerByteForByte() throws {
        let expected = try vectorString("manifest", "canonicalPayload")
        let actual = CanonicalJSON.canonicalData(try payload(of: DevVectors.manifestJSON))
        XCTAssertEqual(String(decoding: actual, as: UTF8.self), expected)
        XCTAssertEqual(Array(actual), Array(expected.utf8), "Les octets doivent être identiques")
    }

    func testVersionCanonicalPayloadMatchesServerByteForByte() throws {
        // Contient « Café Été » (non ASCII), des domaines punycode, des tableaux imbriqués et des clés à trier.
        let expected = try vectorString("2026.12.1", "canonicalPayload")
        let actual = CanonicalJSON.canonicalData(try payload(of: DevVectors.versionJSON))
        XCTAssertEqual(String(decoding: actual, as: UTF8.self), expected)
        XCTAssertEqual(Array(actual), Array(expected.utf8), "Les octets doivent être identiques")
        XCTAssertTrue(String(decoding: actual, as: UTF8.self).contains("Café Été"), "UTF-8 brut, sans échappement")
    }

    func testCanonicalSHA256MatchesServer() throws {
        let manifest = CanonicalJSON.canonicalData(try payload(of: DevVectors.manifestJSON))
        let version = CanonicalJSON.canonicalData(try payload(of: DevVectors.versionJSON))
        XCTAssertEqual(Hashing.sha256Hex(manifest), try vectorString("manifest", "canonicalSha256"))
        XCTAssertEqual(Hashing.sha256Hex(version), try vectorString("2026.12.1", "canonicalSha256"))
    }

    func testManifestDeclaresTheDigestOfTheVersion() throws {
        let manifest = try XCTUnwrap(try payload(of: DevVectors.manifestJSON).objectValue)
        guard case .array(let versions)? = manifest["versions"], case .object(let first)? = versions.first else {
            return XCTFail("versions absent")
        }
        XCTAssertEqual(first["sha256"]?.stringValue, try vectorString("2026.12.1", "canonicalSha256"))
    }

    func testSHA256OfDomainMatchesServerVector() throws {
        let powSection = try XCTUnwrap(try vectors()["pow"]?.objectValue)
        let domain = try XCTUnwrap(powSection["domain"]?.stringValue)
        XCTAssertEqual(domain, "evil-colis.fr")
        XCTAssertEqual(Hashing.sha256Hex(domain), powSection["sha256Hex_of_domain"]?.stringValue)
    }

    // MARK: - 2. Règles de canonicalisation (hors vecteurs serveur)

    private func canonical(_ json: String) throws -> String {
        String(decoding: try CanonicalJSON.canonicalize(Data(json.utf8)), as: UTF8.self)
    }

    func testKeysAreSortedRecursivelyWithoutWhitespace() throws {
        XCTAssertEqual(try canonical(#"{ "b": 1, "a": { "z": [ 2, 1 ], "c": true }, "A": null }"#),
                       #"{"A":null,"a":{"c":true,"z":[2,1]},"b":1}"#)
    }

    func testSlashIsNotEscaped() throws {
        XCTAssertEqual(try canonical(#"{"url":"a\/b/c"}"#), #"{"url":"a/b/c"}"#)
    }

    func testControlCharactersAndQuotesAreEscapedLikeJSONStringify() throws {
        XCTAssertEqual(try canonical(#"{"s":"\u0001\u001f\n\t\"\\"}"#), #"{"s":"\u0001\u001f\n\t\"\\"}"#)
        XCTAssertEqual(try canonical(#"{"s":"\u007f"}"#), "{\"s\":\"\u{7F}\"}", "DEL n'est pas échappé")
    }

    func testNonASCIIStaysRawUTF8AndEscapesAreDecoded() throws {
        XCTAssertEqual(try canonical(#"{"s":"café 😀"}"#), "{\"s\":\"café 😀\"}")
    }

    func testKeysAreSortedByUTF16CodeUnitsLikeJavaScript() throws {
        // U+1F600 (paire D83D DE00) précède U+FF5E en ordre UTF-16, alors que l'ordre des scalaires serait inverse.
        let json = "{\"\u{FF5E}\":1,\"\u{1F600}\":2}"
        XCTAssertEqual(try canonical(json), "{\"\u{1F600}\":2,\"\u{FF5E}\":1}")
    }

    func testNegativeZeroAndIntegersAreWrittenPlainly() throws {
        XCTAssertEqual(try canonical(#"{"a":-0,"b":-12,"c":9007199254740991}"#), #"{"a":0,"b":-12,"c":9007199254740991}"#)
    }

    // MARK: - 3. Entrées refusées

    func testFloatsAndExponentsAreRejected() {
        for json in [#"{"a":1.5}"#, #"{"a":1.0}"#, #"{"a":1e3}"#, #"{"a":1E3}"#] {
            XCTAssertThrowsError(try CanonicalJSON.parse(Data(json.utf8)), json) {
                XCTAssertEqual($0 as? CanonicalJSONError, .unsupportedNumber)
            }
        }
    }

    func testIntegersBeyondSafeRangeAreRejected() {
        for json in [#"{"a":9007199254740992}"#, #"{"a":99999999999999999999}"#] {
            XCTAssertThrowsError(try CanonicalJSON.parse(Data(json.utf8)), json)
        }
    }

    func testDuplicateKeysAreRejected() {
        XCTAssertThrowsError(try CanonicalJSON.parse(Data(#"{"a":1,"a":2}"#.utf8))) {
            XCTAssertEqual($0 as? CanonicalJSONError, .duplicateKey)
        }
    }

    func testMalformedInputIsRejected() {
        for json in ["", "{", #"{"a":}"#, #"{"a":1,}"#, "[1,]", #"{"a":01}"#, #"{"a":"x"} trailing"#, "'a'", "{\"a\":\"line\nbreak\"}"] {
            XCTAssertThrowsError(try CanonicalJSON.parse(Data(json.utf8)), json)
        }
    }

    func testLoneSurrogatesAndInvalidUTF8AreRejected() {
        for json in [#"{"a":"\ud83d"}"#, #"{"a":"\ude00"}"#, #"{"a":"\ud83dx"}"#] {
            XCTAssertThrowsError(try CanonicalJSON.parse(Data(json.utf8)), json)
        }
        XCTAssertThrowsError(try CanonicalJSON.parse(Data([0x7B, 0xFF, 0x7D])))
    }

    func testExcessiveNestingIsRejected() {
        let json = String(repeating: "[", count: 200) + String(repeating: "]", count: 200)
        XCTAssertThrowsError(try CanonicalJSON.parse(Data(json.utf8))) {
            XCTAssertEqual($0 as? CanonicalJSONError, .tooDeep)
        }
    }

    // MARK: - 4. Clé publique

    func testPublicKeyDecoderRejectsGarbage() {
        for pem in ["", "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----", "pas une clé"] {
            XCTAssertThrowsError(try PublicKeyDecoder.ed25519Key(fromPEM: pem), pem) {
                XCTAssertEqual($0 as? SignatureError, .invalidPublicKey)
            }
        }
    }

    func testPublicKeyDecoderRejectsAWrongAlgorithmPrefix() {
        // 44 octets de la bonne taille mais avec un autre identifiant d'algorithme : doit être refusé.
        var der = Data([0x30, 0x2A, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x6E, 0x03, 0x21, 0x00])
        der.append(Data(repeating: 7, count: 32))
        let pem = "-----BEGIN PUBLIC KEY-----\n\(der.base64EncodedString())\n-----END PUBLIC KEY-----"
        XCTAssertThrowsError(try PublicKeyDecoder.ed25519Key(fromPEM: pem))
    }

    #if DEBUG
    func testEmbeddedDevKeyMatchesServerRawKey() throws {
        let embedded = try RulesPublicKey.load()
        XCTAssertEqual(embedded.rawRepresentation, try devKey().rawRepresentation)
        // Et le fichier PEM fourni par le serveur donne la même clé.
        XCTAssertEqual(try PublicKeyDecoder.ed25519Key(fromPEM: DevVectors.publicKeyPEM).rawRepresentation,
                       try devKey().rawRepresentation)
    }
    #endif

    // MARK: - 5. Signature Ed25519

    func testValidManifestSignatureIsAccepted() throws {
        let verified = try SignedDocumentVerifier.verify(Data(DevVectors.manifestJSON.utf8), publicKey: try devKey())
        XCTAssertEqual(verified.sha256Hex, try vectorString("manifest", "canonicalSha256"))
    }

    func testValidVersionIsAcceptedWithItsDeclaredDigest() throws {
        let digest = try vectorString("2026.12.1", "canonicalSha256")
        let verified = try SignedDocumentVerifier.verify(Data(DevVectors.versionJSON.utf8), publicKey: try devKey(), expectedSHA256Hex: digest)
        XCTAssertEqual(verified.sha256Hex, digest)
        XCTAssertEqual(verified.payload.objectValue?["version"]?.stringValue, "2026.12.1")
    }

    func testTamperedVersionIsRejected() throws {
        // Même signature que la version légitime, mais « evil.fr » a été ajouté aux domaines officiels.
        let tampered = try XCTUnwrap(try vectors()["tamperedVersion"]?.objectValue)
        XCTAssertEqual(tampered["expectedValid"], .bool(false))
        let document = JSONValue.object(["payload": try XCTUnwrap(tampered["payload"]),
                                         "signature": try XCTUnwrap(tampered["signature"])])
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(CanonicalJSON.canonicalData(document), publicKey: try devKey())) {
            XCTAssertEqual($0 as? SignatureError, .signatureInvalid)
        }
    }

    func testSignatureFromAnotherKeyIsRejected() throws {
        let stranger = Curve25519.Signing.PrivateKey().publicKey
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(Data(DevVectors.manifestJSON.utf8), publicKey: stranger)) {
            XCTAssertEqual($0 as? SignatureError, .signatureInvalid)
        }
    }

    func testCorruptedSignatureIsRejected() throws {
        var document = try XCTUnwrap(try CanonicalJSON.parse(Data(DevVectors.manifestJSON.utf8)).objectValue)
        var signature = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(document["signature"]?.stringValue)))
        signature[0] ^= 0x01
        document["signature"] = .string(signature.base64EncodedString())
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(CanonicalJSON.canonicalData(.object(document)), publicKey: try devKey())) {
            XCTAssertEqual($0 as? SignatureError, .signatureInvalid)
        }
    }

    func testSignatureOfWrongLengthOrEncodingIsRejected() throws {
        for bad in ["", "AAAA", "pas du base64 !!", Data(repeating: 1, count: 63).base64EncodedString()] {
            var document = try XCTUnwrap(try CanonicalJSON.parse(Data(DevVectors.manifestJSON.utf8)).objectValue)
            document["signature"] = .string(bad)
            XCTAssertThrowsError(try SignedDocumentVerifier.verify(CanonicalJSON.canonicalData(.object(document)), publicKey: try devKey()), bad) {
                XCTAssertEqual($0 as? SignatureError, .badSignatureEncoding)
            }
        }
    }

    func testWrongExpectedDigestIsRejectedEvenWithAValidSignature() throws {
        let wrong = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(Data(DevVectors.versionJSON.utf8), publicKey: try devKey(), expectedSHA256Hex: wrong)) {
            XCTAssertEqual($0 as? SignatureError, .digestMismatch)
        }
    }

    func testDocumentWithUnexpectedFieldsIsRejected() throws {
        var document = try XCTUnwrap(try CanonicalJSON.parse(Data(DevVectors.manifestJSON.utf8)).objectValue)
        document["extra"] = .string("x")
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(CanonicalJSON.canonicalData(.object(document)), publicKey: try devKey())) {
            XCTAssertEqual($0 as? SignatureError, .malformedDocument)
        }
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(Data("pas du json".utf8), publicKey: try devKey())) {
            XCTAssertEqual($0 as? SignatureError, .malformedDocument)
        }
        XCTAssertThrowsError(try SignedDocumentVerifier.verify(Data(#"{"payload":{}}"#.utf8), publicKey: try devKey()))
    }
}
