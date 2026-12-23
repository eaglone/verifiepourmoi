import Foundation

/// Stockage de la base locale. Protocole pour les tests.
nonisolated protocol PhoneReputationStorage: Sendable {
    func load() -> Data?
    func save(_ data: Data) throws
}

/// Fichier dans Application Support, exclu des sauvegardes, protégé par la protection des données d'iOS.
/// L'écriture est atomique : si elle échoue ou est interrompue, l'ancienne base reste intacte.
nonisolated struct FilePhoneReputationStorage: PhoneReputationStorage {
    let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "VerifiePourMoi/phone-reputation.json")) {
        self.url = url
    }

    func load() -> Data? { try? Data(contentsOf: url) }

    func save(_ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }
}

/// État de synchronisation (dates réelles, ETag). Aucune donnée personnelle.
nonisolated struct PhoneReputationSyncState: Sendable, Equatable {
    var lastSyncedAt: Date?     // dernière installation réussie d'une nouvelle base
    var lastCheckedAt: Date?    // dernière vérification réussie auprès du serveur
    var etag: String?
    /// Dernière tentative de synchronisation réellement faite auprès du serveur, et son résultat (code court).
    var lastAttemptAt: Date?
    var lastOutcome: String?
}

nonisolated protocol PhoneReputationStateStorage: Sendable {
    func load() -> PhoneReputationSyncState
    func save(_ state: PhoneReputationSyncState)
}

nonisolated struct UserDefaultsPhoneReputationState: PhoneReputationStateStorage, @unchecked Sendable {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> PhoneReputationSyncState {
        PhoneReputationSyncState(
            lastSyncedAt: defaults.object(forKey: "phoneRep.lastSyncedAt") as? Date,
            lastCheckedAt: defaults.object(forKey: "phoneRep.lastCheckedAt") as? Date,
            etag: defaults.string(forKey: "phoneRep.etag"),
            lastAttemptAt: defaults.object(forKey: "phoneRep.lastAttemptAt") as? Date,
            lastOutcome: defaults.string(forKey: "phoneRep.lastOutcome")
        )
    }

    func save(_ state: PhoneReputationSyncState) {
        defaults.set(state.lastSyncedAt, forKey: "phoneRep.lastSyncedAt")
        defaults.set(state.lastCheckedAt, forKey: "phoneRep.lastCheckedAt")
        defaults.set(state.etag, forKey: "phoneRep.etag")
        defaults.set(state.lastAttemptAt, forKey: "phoneRep.lastAttemptAt")
        defaults.set(state.lastOutcome, forKey: "phoneRep.lastOutcome")
    }
}

/// Base locale de réputation + état de synchronisation. Fonctionne hors ligne tant que la base n'est pas expirée.
actor PhoneReputationStore {
    private let storage: any PhoneReputationStorage
    private let stateStorage: any PhoneReputationStateStorage
    private(set) var database: PhoneReputationDatabase?
    private(set) var state: PhoneReputationSyncState
    /// Appelé avec les numéros des menaces vérifiées à chaque changement de base. L'app y branche le dossier
    /// partagé de l'extension d'appels ; les tests n'en branchent pas (ils n'écrivent pas dans ce dossier).
    private let publishVerifiedThreats: (@Sendable ([Int64]) -> Void)?

    init(
        storage: any PhoneReputationStorage = FilePhoneReputationStorage(),
        stateStorage: any PhoneReputationStateStorage = UserDefaultsPhoneReputationState(),
        publishVerifiedThreats: (@Sendable ([Int64]) -> Void)? = nil
    ) {
        self.storage = storage
        self.stateStorage = stateStorage
        self.state = stateStorage.load()
        self.publishVerifiedThreats = publishVerifiedThreats
    }

    /// Relit la base enregistrée. Un fichier illisible ou altéré est ignoré (l'app repart de zéro).
    func loadStored() {
        guard let data = storage.load() else { return }
        database = try? PhoneReputationDatabase(fileData: data)
        if let database { publishVerifiedThreats?(database.callDirectoryNumbers()) }
    }

    /// Installe une nouvelle base. L'ancienne reste en place si l'écriture échoue.
    func install(_ candidate: PhoneReputationDatabase, now: Date = Date()) throws {
        if let current = database, let old = RulesVersion(current.version), let new = RulesVersion(candidate.version), new < old {
            throw ReputationDocumentError.olderVersion
        }
        try storage.save(candidate.fileRepresentation())
        database = candidate
        publishVerifiedThreats?(candidate.callDirectoryNumbers())
        state.lastSyncedAt = now
        state.lastCheckedAt = now
        stateStorage.save(state)
    }

    func recordCheck(etag: String?, now: Date = Date()) {
        state.lastCheckedAt = now
        if let etag { state.etag = etag }
        stateStorage.save(state)
    }

    func recordAttempt(outcome: String, now: Date = Date()) {
        state.lastAttemptAt = now
        state.lastOutcome = outcome
        stateStorage.save(state)
    }

    func clearETag() {
        state.etag = nil
        stateStorage.save(state)
    }

    /// Recherche exacte dans la base locale. Un numéro absent est « inconnu », jamais « sûr ».
    /// Une base expirée reste consultée (une menace déjà connue ne doit pas disparaître), mais le résultat
    /// est marqué « ancien ». Sans aucune base, le résultat est « inconnu » et signalé incomplet.
    func lookup(_ e164: String, now: Date = Date()) -> PhoneReputationVerdict {
        guard let database else {
            return PhoneReputationVerdict(e164: e164, status: .unknown, confidence: nil, threatCategory: nil,
                                          numberCategory: nil, source: .noLocalBase)
        }
        let source = PhoneReputationVerdict.Source.localBase(version: database.version, expired: database.isExpired(now: now))
        guard let entry = database.lookup(e164) else {
            return PhoneReputationVerdict(e164: e164, status: .unknown, confidence: nil, threatCategory: nil,
                                          numberCategory: nil, source: source)
        }
        return PhoneReputationVerdict(e164: e164, status: entry.reputationStatus, confidence: entry.confidence,
                                      threatCategory: entry.threatCategory, numberCategory: entry.numberCategory,
                                      source: source)
    }

    func snapshot() -> (database: PhoneReputationDatabase?, state: PhoneReputationSyncState) { (database, state) }
}
