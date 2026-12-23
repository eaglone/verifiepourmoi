import CryptoKit
import Foundation

/// Plage de numéros publiée par le serveur (document signé « phone-ranges »).
/// Une plage est une information de CONTEXTE (attribution d'un bloc, usage possible) : ce n'est JAMAIS un signalement.
/// Les plages VoIP sont étiquetées « usage légitime possible » par le serveur.
nonisolated struct V2PhoneRange: Sendable, Equatable {
    /// `telemarketing_block` (décision ARCEP), `telemarketing_allocation` (attribution dans un bloc) ou `voip_range` (liste tierce).
    let kind: String
    let basis: String
    let label: String
    let prefix: String
    let operatorName: String?
}

nonisolated struct V2PhoneRangesDocument: Sendable {
    let version: String
    let expiresAt: Date
    let ranges: [V2PhoneRange]

    static let allowedKinds: Set<String> = ["telemarketing_block", "telemarketing_allocation", "voip_range"]
    static let maxRanges = 5_000

    static func parse(_ value: JSONValue, now: Date) throws -> V2PhoneRangesDocument {
        guard let object = value.objectValue,
              Set(object.keys) == ["kind", "type", "ranges", "version", "expiresAt", "generatedAt"],
              object["kind"]?.stringValue == "full", object["type"]?.stringValue == "phone-ranges",
              let version = object["version"]?.stringValue, RulesVersion(version) != nil,
              case .integer(let generated)? = object["generatedAt"],
              case .integer(let expiry)? = object["expiresAt"],
              generated <= Int64(now.timeIntervalSince1970) + 300,
              expiry > Int64(now.timeIntervalSince1970),
              expiry <= generated + 90 * 86_400,
              case .array(let items)? = object["ranges"], items.count <= maxRanges
        else { throw RulesPayloadError.malformed }

        var ranges: [V2PhoneRange] = []
        for item in items {
            guard let entry = item.objectValue,
                  Set(entry.keys).isSubset(of: ["kind", "basis", "label", "prefix", "operator"]),
                  let kind = entry["kind"]?.stringValue, allowedKinds.contains(kind),
                  let basis = entry["basis"]?.stringValue, !basis.isEmpty, basis.utf8.count <= 40,
                  let label = entry["label"]?.stringValue, !label.isEmpty, label.utf16.count <= 200,
                  let prefix = entry["prefix"]?.stringValue,
                  prefix.range(of: #"^\+[1-9][0-9]{1,14}$"#, options: .regularExpression) != nil
            else { throw RulesPayloadError.malformed }
            var operatorName: String?
            if let raw = entry["operator"] {
                if case .null = raw { operatorName = nil }
                else if let text = raw.stringValue, text.utf16.count <= 80 { operatorName = text }
                else { throw RulesPayloadError.malformed }
            }
            ranges.append(V2PhoneRange(kind: kind, basis: basis, label: label, prefix: prefix, operatorName: operatorName))
        }
        return V2PhoneRangesDocument(version: version, expiresAt: Date(timeIntervalSince1970: TimeInterval(expiry)), ranges: ranges)
    }

    /// Plages qui contiennent le numéro E.164, de la plus précise à la plus large.
    func matches(for e164: String) -> [V2PhoneRange] {
        ranges.filter { e164.hasPrefix($0.prefix) }.sorted { $0.prefix.utf8.count > $1.prefix.utf8.count }
    }
}

nonisolated enum V2PhoneRangesDecoder {
    /// Réponse du serveur : `{apiVersion, version, checksum, signature, payload, publishedAt}`.
    /// Signature Ed25519 et empreinte SHA-256 du JSON canonique du `payload` vérifiées avant toute utilisation.
    static func decode(_ data: Data, publicKey: Curve25519.Signing.PublicKey, now: Date = Date()) throws -> V2PhoneRangesDocument {
        guard data.count <= 512 * 1024,
              let response = try CanonicalJSON.parse(data).objectValue,
              Set(response.keys) == ["apiVersion", "version", "checksum", "signature", "payload", "publishedAt"],
              response["apiVersion"]?.stringValue == "1",
              let version = response["version"]?.stringValue,
              let checksum = response["checksum"]?.stringValue,
              let signature = response["signature"]?.stringValue,
              let payload = response["payload"]
        else { throw RulesPayloadError.malformed }
        let envelope = CanonicalJSON.canonicalData(.object(["payload": payload, "signature": .string(signature)]))
        let verified = try SignedDocumentVerifier.verify(envelope, publicKey: publicKey, expectedSHA256Hex: checksum)
        let document = try V2PhoneRangesDocument.parse(verified.payload, now: now)
        guard document.version == version else { throw RulesPayloadError.malformed }
        return document
    }
}

/// Plages de numéros installées sur l'appareil. Le fichier n'est jamais cru : signature revérifiée à chaque lecture.
/// Une version identique ou plus ancienne ne remplace jamais celle installée ; une plage expirée n'est plus utilisée.
nonisolated struct V2PhoneRangesStore: Sendable {
    let storage: any RulesStorage
    let publicKey: Curve25519.Signing.PublicKey?

    init(storage: any RulesStorage = FileRulesStorage(url: URL.applicationSupportDirectory.appending(path: "VerifiePourMoi/phone-ranges.signed.json")),
         publicKey: Curve25519.Signing.PublicKey? = try? RulesPublicKey.load()) {
        self.storage = storage
        self.publicKey = publicKey
    }

    func current(now: Date = Date()) -> V2PhoneRangesDocument? {
        guard let publicKey, let data = storage.load() else { return nil }
        return try? V2PhoneRangesDecoder.decode(data, publicKey: publicKey, now: now)
    }

    /// Empreinte déclarée par le document installé (déjà vérifié), utilisée comme validateur `If-None-Match`.
    func installedChecksum(now: Date = Date()) -> String? {
        guard current(now: now) != nil, let data = storage.load(),
              let object = try? CanonicalJSON.parse(data).objectValue else { return nil }
        return object["checksum"]?.stringValue
    }

    @discardableResult
    func install(_ data: Data, now: Date = Date()) throws -> String {
        guard let publicKey else { throw SignatureError.invalidPublicKey }
        let candidate = try V2PhoneRangesDecoder.decode(data, publicKey: publicKey, now: now)
        if let installed = current(now: now),
           let installedVersion = RulesVersion(installed.version), let candidateVersion = RulesVersion(candidate.version),
           candidateVersion <= installedVersion {
            throw RulesPayloadError.invalidValue("version")
        }
        storage.save(data)
        return candidate.version
    }
}

/// Téléchargement facultatif (réglage « vérification en ligne »). Un échec laisse la version installée en place.
nonisolated struct V2PhoneRangesSync: Sendable {
    let store: V2PhoneRangesStore
    let isEnabled: @Sendable () -> Bool

    init(store: V2PhoneRangesStore = V2PhoneRangesStore(), isEnabled: @escaping @Sendable () -> Bool = { OnlinePreferences.isEnabled() }) {
        self.store = store
        self.isEnabled = isEnabled
    }

    /// Retourne la version installée après la tentative, ou nil sans document valide.
    @discardableResult
    func refresh() async -> String? {
        guard isEnabled(), let base = ServerConfig.baseURL else { return store.current()?.version }
        var configuration = ServerConfig.makeSessionConfiguration()
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: base.appending(path: "api/v1/phone-ranges/download"), cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = "GET"
        // Document inchangé : le serveur répond 304 sans renvoyer les 42 Ko. Les guillemets font partie du validateur.
        if let checksum = store.installedChecksum(), checksum.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil {
            request.setValue("\"\(checksum)\"", forHTTPHeaderField: "If-None-Match")
        }
        if let (data, response) = try? await session.data(for: request),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            _ = try? store.install(data)
        }
        return store.current()?.version
    }
}
