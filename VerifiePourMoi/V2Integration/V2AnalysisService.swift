import Foundation
import OSLog

/// Données de réputation locales fournies au moteur : numéros (base signée) et liens (liste signée).
nonisolated struct V2IntelContext: Sendable {
    var intel = V2IntelSnapshot()
    var sources: [V2SourceName: V2SourceStatus] = [:]
    var phoneBaseVersion: String?
    var phoneBaseExpiry: Date?
    var threatListVersion: String?
    var threatListExpiry: Date?
    /// Plages de numéros (contexte seulement : jamais un signalement) par numéro E.164.
    var phoneRanges: [String: [V2PhoneRange]] = [:]
    var phoneRangesVersion: String?
}

nonisolated protocol V2IntelProviding: Sendable {
    func intel(phones: [String], urls: [V2URLInfo], now: Date) async -> V2IntelContext
}

/// Fournisseur de production : bases signées déjà vérifiées et stockées sur l'appareil. Aucune requête réseau.
nonisolated struct AppV2IntelProvider: V2IntelProviding {
    let phoneStore: PhoneReputationStore
    let threatCache: ThreatCacheService
    var ranges = V2PhoneRangesStore()

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func percent(_ confidence: PhoneConfidence?) -> Double {
        switch confidence {
        case .percent(let value)?: Double(value)
        case .label(let raw)?: ["high": 90, "medium": 60, "low": 30][raw.lowercased()] ?? 40
        case nil: 40
        }
    }

    func intel(phones: [String], urls: [V2URLInfo], now: Date) async -> V2IntelContext {
        var context = V2IntelContext()

        // Numéros : base signée locale. Absent = inconnu (jamais « sûr »). Base expirée = source périmée, entrées ignorées par le moteur.
        let phoneState = await phoneStore.snapshot()
        if let database = phoneState.database {
            context.phoneBaseVersion = database.version
            context.phoneBaseExpiry = database.expiresAt
            context.sources[.phoneReputation] = database.isExpired(now: now) ? .stale : .available
            for phone in phones {
                let verdict = await phoneStore.lookup(phone, now: now)
                let status: String
                switch verdict.status {
                case .verifiedThreat: status = "verified_threat"
                case .suspicious: status = "suspicious"
                case .disputed: status = "disputed"
                default: continue
                }
                context.intel.phones[phone] = V2PhoneIntel(status: status, confidence: Self.percent(verdict.confidence), category: verdict.threatCategory,
                                                           lastSeenAt: nil, expiresAt: Self.iso(database.expiresAt), source: "phone-base")
            }
        } else if !phones.isEmpty {
            context.sources[.phoneReputation] = .notConfigured
        }

        // Plages de numéros : information de contexte (bloc de démarchage, plage VoIP), sans effet sur le score.
        if let document = ranges.current(now: now) {
            context.phoneRangesVersion = document.version
            for phone in phones {
                let found = document.matches(for: phone)
                if !found.isEmpty { context.phoneRanges[phone] = found }
            }
        }

        // Liens : liste signée locale des sites frauduleux.
        let version = await threatCache.currentVersion()
        let expiry = await threatCache.currentExpiry()
        if let version, let expiry {
            context.threatListVersion = version
            context.threatListExpiry = expiry
            context.sources[.urlIntel] = expiry > now ? .available : .stale
            for url in urls {
                let key = url.registrableDomain ?? url.host
                guard context.intel.domains[key] == nil, let entry = await threatCache.lookup(host: url.host) else { continue }
                context.intel.domains[key] = V2DomainIntel(
                    category: entry.threatType, confidence: Double(entry.confidence), lastSeenAt: entry.lastSeenAt, expiresAt: Self.iso(expiry),
                    source: "threat-list",
                    // Liste signée par le serveur de l'app ; la licence de chaque flux amont reste à valider juridiquement (voir rapport).
                    verified: entry.confidence >= 90, licenseOk: true)
            }
        } else if !urls.isEmpty {
            context.sources[.urlIntel] = .notConfigured
        }
        return context
    }
}

/// Fournit le moteur V2 prêt à l'emploi. La compilation des expressions coûte une centaine de millisecondes :
/// elle n'est faite qu'une fois (jusqu'à une mise à jour de règles).
nonisolated final class V2EngineProvider: @unchecked Sendable {
    struct Loaded: Sendable { var engine: V2Engine; var fromUpdate: Bool }

    private let store: V2RulesStore
    private let lock = NSLock()
    private var cached: Loaded?

    init(store: V2RulesStore = V2RulesStore()) { self.store = store }

    func load() -> Loaded? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        guard let current = store.current() else { return nil }
        let loaded = Loaded(engine: V2Engine(rules: current.rules), fromUpdate: current.fromUpdate)
        cached = loaded
        return loaded
    }

    /// À appeler après l'installation d'une mise à jour de règles.
    func invalidate() {
        lock.lock(); defer { lock.unlock() }
        cached = nil
    }
}

/// Analyse V2 : moteur local d'abord (sans connexion), puis consultation facultative du serveur.
/// Le moteur actuel (v1) reste le repli si les règles V2 sont indisponibles.
nonisolated struct V2AnalysisService: RiskAnalysisService {
    private let v1: any RiskAnalysisService
    private let provider: V2EngineProvider
    private let intelProvider: any V2IntelProviding
    private let remote: any V2RemoteAnalyzing
    private let semantic: @Sendable () -> (any V2SemanticClassifier)?
    private let mode: @Sendable () -> V2Preferences.Mode
    private let clock: @Sendable () -> Date
    private let logger = Logger(subsystem: "VerifiePourMoi", category: "v2")

    init(v1: any RiskAnalysisService, provider: V2EngineProvider, intelProvider: any V2IntelProviding, remote: any V2RemoteAnalyzing,
         semantic: @escaping @Sendable () -> (any V2SemanticClassifier)? = { nil },
         mode: @escaping @Sendable () -> V2Preferences.Mode = { V2Preferences.mode() },
         clock: @escaping @Sendable () -> Date = { Date() }) {
        self.v1 = v1
        self.provider = provider
        self.intelProvider = intelProvider
        self.remote = remote
        self.semantic = semantic
        self.mode = mode
        self.clock = clock
    }

    private static func channel(for type: InputType) -> String {
        switch type {
        case .url: "web"
        case .message, .screenshot: "unknown"
        }
    }

    @concurrent func analyze(_ text: String, inputType: InputType) async throws -> AnalysisResult {
        let mode = mode()
        if mode == .v1 { return try await v1.analyze(text, inputType: inputType) }
        guard let loaded = provider.load() else { return try await v1.analyze(text, inputType: inputType) }
        try Task.checkCancellation()

        let now = clock()
        var input = V2Input(text: text, channel: Self.channel(for: inputType))
        if inputType == .screenshot { input.ocr = true }
        input.now = now

        // Première passe : extraction des numéros et des liens pour interroger les bases locales.
        let probe = loaded.engine.analyze(input)
        let context = await intelProvider.intel(phones: probe.phones, urls: probe.urls, now: now)
        input.intel = context.intel
        input.sources = context.sources
        try Task.checkCancellation()

        var local: V2Output
        if V2Preferences.semanticEnabled(), let classifier = semantic() {
            local = await loaded.engine.analyze(input, semantic: classifier)
        } else {
            local = loaded.engine.analyze(input)
        }
        try Task.checkCancellation()

        // Mode comparaison : le résultat du moteur actuel est affiché ; l'écart est journalisé sans aucun contenu.
        if mode == .shadow {
            let current = try await v1.analyze(text, inputType: inputType)
            Self.recordShadow(v1: current, v2: local, logger: logger)
            return current
        }

        var state: V2Report.RemoteState = .notRequested
        switch await remote.analyze(input) {
        case .notRequested: break
        case .response(let server):
            local = V2Merge.merge(local: local, remote: server)
            state = .merged
        case .notDeployed:
            local = V2Merge.markRemoteUnavailable(local)
            state = .notDeployed
        case .unavailable:
            local = V2Merge.markRemoteUnavailable(local)
            state = .unavailable
        }
        try Task.checkCancellation()

        let rules = loaded.engine.rules
        let freshness = V2Freshness(
            rulesVersion: rules.rulesVersion, rulesDate: rules.generatedAt, rulesInstalledFromUpdate: loaded.fromUpdate,
            phoneBaseVersion: context.phoneBaseVersion, phoneBaseExpiry: context.phoneBaseExpiry,
            threatListVersion: context.threatListVersion, threatListExpiry: context.threatListExpiry,
            publicSuffixListDate: PublicSuffixList.embeddedListDate)
        var report = V2Presenter.report(from: local, remote: state, freshness: freshness, now: now, ocr: inputType == .screenshot)
        V2Presenter.addRangeContext(context.phoneRanges, version: context.phoneRangesVersion, to: &report)
        return V2Presenter.analysisResult(output: local, report: report, text: text, inputType: inputType)
    }

    private static func recordShadow(v1: AnalysisResult, v2: V2Output, logger: Logger) {
        let defaults = UserDefaults.standard
        let v1Warns = v1.score >= 45
        let disagree = v1Warns != v2.decision.warn
        defaults.set(defaults.integer(forKey: "v2ShadowCount") + 1, forKey: "v2ShadowCount")
        if disagree { defaults.set(defaults.integer(forKey: "v2ShadowDisagreements") + 1, forKey: "v2ShadowDisagreements") }
        logger.info("shadow v1=\(v1.score, privacy: .public) v2=\(v2.riskScore, privacy: .public) v2decision=\(v2.decision.recommended, privacy: .public) disagree=\(disagree, privacy: .public)")
    }
}
