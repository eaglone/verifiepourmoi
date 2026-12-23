import BackgroundTasks
import CryptoKit
import Foundation

/// Synchronisation de la base de réputation : GET /version (ETag) puis GET /updates?since=…
/// (sans `since` au premier lancement). Aucune requête tant que « Vérification en ligne » est désactivé.
actor PhoneReputationSync {
    enum Outcome: Equatable, Sendable {
        case disabled              // réglage « Vérification en ligne » désactivé
        case notConfigured         // aucune URL de serveur
        case skippedRecent         // vérifié il y a moins de 6 h
        case upToDate
        case installed(version: String)
        /// 503 : rien de publié côté serveur. Pas une erreur pour l'utilisateur.
        case nothingPublished
        case offline
        /// Document rejeté (signature, somme de contrôle, expiration…) : l'ancienne base est conservée.
        case rejected
        case failed

        /// Code court conservé pour l'écran « Base de réputation » ; nil si aucune requête n'a eu lieu.
        var attemptCode: String? {
            switch self {
            case .upToDate: "up_to_date"
            case .installed: "installed"
            case .nothingPublished: "nothing_published"
            case .offline: "offline"
            case .rejected: "rejected"
            case .failed: "failed"
            case .disabled, .notConfigured, .skippedRecent: nil
            }
        }

        var isSuccess: Bool {
            switch self {
            case .upToDate, .installed, .skippedRecent, .nothingPublished: true
            default: false
            }
        }
    }

    /// Fréquence maximale de vérification automatique.
    static let minimumInterval: TimeInterval = 6 * 3600

    private let client: (any PhoneReputationClient)?
    private let store: PhoneReputationStore
    private let publicKey: Curve25519.Signing.PublicKey?
    private let isEnabled: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private var running = false

    init(
        client: (any PhoneReputationClient)?,
        store: PhoneReputationStore,
        publicKey: Curve25519.Signing.PublicKey?,
        isEnabled: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.store = store
        self.publicKey = publicKey
        self.isEnabled = isEnabled
        self.now = now
    }

    /// `force` : demande de l'utilisateur, ignore le délai de 6 h.
    func sync(force: Bool = false) async -> Outcome {
        let outcome = await run(force: force)
        if let code = outcome.attemptCode { await store.recordAttempt(outcome: code, now: now()) }
        return outcome
    }

    private func run(force: Bool) async -> Outcome {
        guard isEnabled() else { return .disabled }
        guard let client, let publicKey else { return .notConfigured }
        guard !running else { return .skippedRecent }
        running = true
        defer { running = false }

        let snapshot = await store.snapshot()
        let current = snapshot.database
        // Base expirée : on la traite comme absente pour ne pas demander un delta sur une base invalide.
        let localVersion = (current?.isExpired(now: now()) == false) ? current?.version : nil
        if !force, let last = snapshot.state.lastCheckedAt, now().timeIntervalSince(last) < Self.minimumInterval,
           localVersion != nil {
            return .skippedRecent
        }

        do {
            // 1. Test léger : la version publiée a-t-elle changé ?
            if let localVersion {
                switch try await client.version(etag: snapshot.state.etag) {
                case .notModified:
                    await store.recordCheck(etag: nil, now: now())
                    return .upToDate
                case .current(let published, let etag):
                    if published == localVersion {
                        await store.recordCheck(etag: etag, now: now())
                        return .upToDate
                    }
                }
            }
            // 2. Mise à jour : delta depuis la version locale, ou document complet.
            switch try await client.updates(since: localVersion) {
            case .upToDate:
                await store.recordCheck(etag: nil, now: now())
                return .upToDate
            case .document(let data):
                return try await install(data, publicKey: publicKey, client: client, localVersion: localVersion, current: current)
            }
        } catch is CancellationError {
            return .failed
        } catch let error as PhoneReputationError {
            switch error {
            case .unavailable: return .nothingPublished
            case .transport: return .offline
            case .notConfigured: return .notConfigured
            default: return .failed
            }
        } catch is ReputationDocumentError {
            return .rejected
        } catch {
            return .failed
        }
    }

    private func install(
        _ data: Data, publicKey: Curve25519.Signing.PublicKey, client: any PhoneReputationClient,
        localVersion: String?, current: PhoneReputationDatabase?
    ) async throws -> Outcome {
        let document = try ReputationDocumentVerifier.verify(data, publicKey: publicKey, now: now())
        let candidate: PhoneReputationDatabase
        if document.mode == "delta", let current, localVersion != nil {
            do {
                candidate = try current.applying(delta: document)
            } catch ReputationDocumentError.baseVersionMismatch, ReputationDocumentError.resultMismatch {
                // Delta inapplicable : on repart d'un document complet (sans `since`).
                candidate = try await fullDatabase(publicKey: publicKey, client: client)
            }
        } else {
            candidate = try PhoneReputationDatabase.full(from: document)
        }
        try await store.install(candidate, now: now())
        return .installed(version: candidate.version)
    }

    private func fullDatabase(publicKey: Curve25519.Signing.PublicKey, client: any PhoneReputationClient) async throws -> PhoneReputationDatabase {
        guard case .document(let data) = try await client.updates(since: nil) else { throw ReputationDocumentError.malformed }
        let document = try ReputationDocumentVerifier.verify(data, publicKey: publicKey, now: now())
        return try PhoneReputationDatabase.full(from: document)
    }
}

// MARK: - Tâche d'arrière-plan

/// iOS décide seul quand une tâche d'actualisation s'exécute : rien ne garantit une exécution toutes les 6 h.
/// L'app synchronise donc aussi à l'ouverture et au retour au premier plan.
enum PhoneReputationBackground {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "app") + ".phoneReputationRefresh" }

    /// À appeler une seule fois, avant la fin du lancement de l'app.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let box = UncheckedTaskBox(task)
            schedule()
            let work = Task {
                let outcome = await OnlineServices.phoneSync.sync()
                // La nouvelle base est déjà déposée dans le dossier partagé : l'extension d'appels la relit tout de suite,
                // sans attendre la prochaine ouverture de l'app.
                await CallDirectoryController.reloadIfNeeded()
                box.task.setTaskCompleted(success: outcome.isSuccess)
            }
            box.task.expirationHandler = { work.cancel() }
        }
    }

    /// Demande une prochaine exécution au plus tôt dans 6 h (le système peut la retarder ou la refuser).
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: PhoneReputationSync.minimumInterval)
        try? BGTaskScheduler.shared.submit(request)
    }
}

private final class UncheckedTaskBox: @unchecked Sendable {
    let task: BGTask
    init(_ task: BGTask) { self.task = task }
}
