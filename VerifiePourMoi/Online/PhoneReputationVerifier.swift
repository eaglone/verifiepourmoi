import CryptoKit
import Foundation

nonisolated enum ReputationDocumentError: Error, Equatable {
    case malformed
    case tooLarge
    case checksumMismatch
    case badSignature
    case expired
    /// Delta : `baseVersion` différente de la version locale.
    case baseVersionMismatch
    /// Delta ou document complet dont le résultat ne correspond pas à `resultCount` / `resultPhonesChecksum`.
    case resultMismatch
    case duplicateEntry
    /// Version plus ancienne que celle déjà installée.
    case olderVersion
}

/// Document signé dont checksum, signature et date de validité ont été vérifiés.
nonisolated struct VerifiedReputationDocument: Sendable {
    let version: String
    let checksum: String
    /// Champs de l'enveloppe en dehors de `payload` (ex. `mode`, `status`) : non signés.
    let envelope: [String: JSONValue]
    let payload: [String: JSONValue]
    let expiresAt: Date

    /// "full" ou "delta" : `kind` du payload signé, puis à défaut `mode` de l'enveloppe (non signé).
    var mode: String? { payload["kind"]?.stringValue ?? envelope["mode"]?.stringValue }
}

/// Vérifie `{ version, checksum, signature, payload }` :
/// 1. JSON canonique de `payload` (clés triées, sans espace) ; 2. sha256 == checksum ;
/// 3. signature Ed25519 sur les octets UTF-8 canoniques ; 4. `payload.expiresAt` (secondes Unix) non dépassé.
/// Toute étape en échec rejette le document entier.
nonisolated enum ReputationDocumentVerifier {
    static let maxBytes = 32 * 1024 * 1024

    static func verify(
        _ data: Data,
        publicKey: Curve25519.Signing.PublicKey,
        now: Date = Date()
    ) throws -> VerifiedReputationDocument {
        guard data.count <= maxBytes else { throw ReputationDocumentError.tooLarge }
        let envelope: [String: JSONValue]
        do {
            guard let object = try CanonicalJSON.parse(data).objectValue else { throw ReputationDocumentError.malformed }
            envelope = object
        } catch let error as ReputationDocumentError {
            throw error
        } catch {
            throw ReputationDocumentError.malformed
        }
        guard let version = envelope["version"]?.stringValue,
              let checksum = envelope["checksum"]?.stringValue,
              let signatureText = envelope["signature"]?.stringValue,
              let payloadValue = envelope["payload"], let payload = payloadValue.objectValue
        else { throw ReputationDocumentError.malformed }

        let canonical = CanonicalJSON.canonicalData(payloadValue)
        guard Hashing.sha256Hex(canonical) == checksum.lowercased() else { throw ReputationDocumentError.checksumMismatch }

        guard let signature = Data(base64Encoded: signatureText), signature.count == 64,
              publicKey.isValidSignature(signature, for: canonical)
        else { throw ReputationDocumentError.badSignature }

        guard case .integer(let expiry)? = payload["expiresAt"] else { throw ReputationDocumentError.malformed }
        guard Double(expiry) > now.timeIntervalSince1970 else { throw ReputationDocumentError.expired }

        var extras = envelope
        extras["payload"] = nil
        return VerifiedReputationDocument(
            version: version, checksum: checksum.lowercased(), envelope: extras,
            payload: payload, expiresAt: Date(timeIntervalSince1970: TimeInterval(expiry))
        )
    }
}
