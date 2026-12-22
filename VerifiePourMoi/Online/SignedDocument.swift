import CryptoKit
import Foundation

nonisolated enum Hashing {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }
}

nonisolated enum SignatureError: Error, Equatable {
    case malformedDocument
    case badSignatureEncoding
    case signatureInvalid
    case digestMismatch
    case invalidPublicKey
}

/// Document dont la signature ET (si demandée) l'empreinte ont été vérifiées.
/// C'est le seul type dont le contenu peut être utilisé : jamais le JSON brut.
nonisolated struct VerifiedDocument: Sendable {
    let payload: JSONValue
    let canonicalPayload: Data
    let sha256Hex: String
}

nonisolated enum SignedDocumentVerifier {
    /// Vérifie un document `{"payload": …, "signature": "<Ed25519 base64>"}`.
    /// La signature porte sur le JSON canonique de `payload`.
    /// - Parameter expectedSHA256Hex: si fourni, l'empreinte SHA-256 du JSON canonique doit correspondre.
    static func verify(
        _ documentData: Data,
        publicKey: Curve25519.Signing.PublicKey,
        expectedSHA256Hex: String? = nil
    ) throws -> VerifiedDocument {
        let document: JSONValue
        do {
            document = try CanonicalJSON.parse(documentData)
        } catch {
            throw SignatureError.malformedDocument
        }
        // Exactement deux champs : tout champ supplémentaire est refusé.
        guard let members = document.objectValue, Set(members.keys) == ["payload", "signature"],
              let payload = members["payload"], let encoded = members["signature"]?.stringValue
        else { throw SignatureError.malformedDocument }

        guard let signature = Data(base64Encoded: encoded), signature.count == 64 else {
            throw SignatureError.badSignatureEncoding
        }

        let canonical = CanonicalJSON.canonicalData(payload)
        guard publicKey.isValidSignature(signature, for: canonical) else { throw SignatureError.signatureInvalid }

        let digest = Hashing.sha256Hex(canonical)
        if let expectedSHA256Hex, expectedSHA256Hex.lowercased() != digest { throw SignatureError.digestMismatch }
        return VerifiedDocument(payload: payload, canonicalPayload: canonical, sha256Hex: digest)
    }
}

nonisolated enum PublicKeyDecoder {
    /// Préfixe DER SPKI d'une clé Ed25519 (RFC 8410) : SEQUENCE { SEQUENCE { OID 1.3.101.112 }, BIT STRING (32 octets) }.
    private static let spkiPrefix: [UInt8] = [0x30, 0x2A, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x70, 0x03, 0x21, 0x00]

    /// Décode une clé publique PEM SPKI Ed25519. Vérifie le préfixe DER (et pas seulement la longueur)
    /// avant d'extraire les 32 derniers octets.
    static func ed25519Key(fromPEM pem: String) throws -> Curve25519.Signing.PublicKey {
        let base64 = pem
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("-----") }
            .joined()
        guard let der = Data(base64Encoded: base64), der.count == spkiPrefix.count + 32,
              Array(der.prefix(spkiPrefix.count)) == spkiPrefix
        else { throw SignatureError.invalidPublicKey }
        do {
            return try Curve25519.Signing.PublicKey(rawRepresentation: der.suffix(32))
        } catch {
            throw SignatureError.invalidPublicKey
        }
    }
}
