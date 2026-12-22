import CryptoKit
import Foundation
import OSLog

/// Stockage des règles déjà vérifiées (document signé brut). Protocole pour les tests.
nonisolated protocol RulesStorage: Sendable {
    func load() -> Data?
    func save(_ data: Data)
}

/// Fichier dans Application Support, exclu des sauvegardes iCloud. Son contenu n'est JAMAIS cru :
/// la signature est revérifiée à chaque lecture (un fichier modifié sur disque est ignoré).
nonisolated struct FileRulesStorage: RulesStorage {
    let url: URL

    init(url: URL = FileRulesStorage.defaultURL) { self.url = url }

    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "VerifiePourMoi/rules.json")
    }

    func load() -> Data? { try? Data(contentsOf: url) }

    func save(_ data: Data) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
    }
}

nonisolated enum RulesUpdateOutcome: Equatable, Sendable {
    /// Vérification en ligne désactivée : aucune requête n'a été envoyée.
    case disabled
    case upToDate
    case updated(version: String)
    /// Échec (réseau, signature, format…) : les règles actuelles sont conservées. Aucun détail sensible n'est conservé.
    case failed(Failure)

    enum Failure: Equatable, Sendable {
        case noServerOrKey
        case server(ServerError)
        case invalidSignature
        case invalidContent
    }
}

/// Met à jour les règles depuis le serveur. Jamais bloquant : en cas de souci, l'app garde ses règles locales.
/// Seul un document dont la signature Ed25519 ET l'empreinte du manifeste sont valides peut être appliqué.
actor RulesUpdater {
    private let client: (any ServerClient)?
    private let publicKey: Curve25519.Signing.PublicKey?
    private let storage: any RulesStorage
    private let catalogStore: OrganizationCatalogStore
    private let isEnabled: @Sendable () -> Bool
    private let logger = Logger(subsystem: "VerifiePourMoi", category: "rules")

    init(
        client: (any ServerClient)?,
        publicKey: Curve25519.Signing.PublicKey?,
        storage: any RulesStorage = FileRulesStorage(),
        catalogStore: OrganizationCatalogStore = .shared,
        isEnabled: @escaping @Sendable () -> Bool
    ) {
        self.client = client
        self.publicKey = publicKey
        self.storage = storage
        self.catalogStore = catalogStore
        self.isEnabled = isEnabled
    }

    /// Recharge les règles déjà vérifiées (hors ligne, sans réseau). La signature est revérifiée.
    /// Les règles stockées ne sont retenues que si elles sont plus récentes que celles en cours.
    @discardableResult
    func loadStoredRules() -> String? {
        guard let publicKey, let data = storage.load(),
              let payload = try? decodeVerified(data, publicKey: publicKey, expectedSHA256: nil),
              apply(payload)
        else { return nil }
        return payload.version.raw
    }

    /// Cherche une mise à jour. Aucune requête si la vérification en ligne est désactivée.
    func update() async -> RulesUpdateOutcome {
        guard isEnabled() else { return .disabled }
        guard let client, let publicKey else { return .failed(.noServerOrKey) }

        do {
            let manifestData = try await client.rulesManifest()
            let manifestDoc: VerifiedDocument
            do {
                manifestDoc = try SignedDocumentVerifier.verify(manifestData, publicKey: publicKey)
            } catch {
                return .failed(.invalidSignature)
            }
            let manifest = try RulesManifest.parse(manifestDoc.payload)

            guard let current = RulesVersion(catalogStore.current.version), manifest.latest > current else {
                return .upToDate
            }
            guard let entry = manifest.entry(for: manifest.latest) else { return .failed(.invalidContent) }

            let documentData = try await client.rulesDocument(version: manifest.latest.raw)
            let payload: RulesPayload
            do {
                payload = try decodeVerified(documentData, publicKey: publicKey, expectedSHA256: entry.sha256)
            } catch is SignatureError {
                return .failed(.invalidSignature)
            }
            guard payload.version == manifest.latest else { return .failed(.invalidContent) }

            guard apply(payload) else { return .upToDate }
            storage.save(documentData)
            logger.info("Règles mises à jour")
            return .updated(version: payload.version.raw)
        } catch let error as ServerError {
            return .failed(.server(error))
        } catch is RulesPayloadError {
            return .failed(.invalidContent)
        } catch {
            return .failed(.invalidContent)
        }
    }

    // MARK: - Interne

    private func decodeVerified(_ data: Data, publicKey: Curve25519.Signing.PublicKey, expectedSHA256: String?) throws -> RulesPayload {
        let verified = try SignedDocumentVerifier.verify(data, publicKey: publicKey, expectedSHA256Hex: expectedSHA256)
        return try RulesPayload.parse(verified.payload)
    }

    /// Applique les règles si elles sont strictement plus récentes que celles en cours.
    private func apply(_ payload: RulesPayload) -> Bool {
        let current = catalogStore.current
        guard let currentVersion = RulesVersion(current.version), payload.version > currentVersion else { return false }
        catalogStore.replace(with: current.merging(serverOrganizations: payload.organizations, version: payload.version.raw))
        return true
    }
}
