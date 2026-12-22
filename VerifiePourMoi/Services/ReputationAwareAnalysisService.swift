import Foundation

/// Ajoute la réputation en ligne COMME SOURCE SUPPLÉMENTAIRE du score local. Jamais une condition :
/// le résultat local existe toujours, et la réputation ne peut que l'augmenter (jamais rassurer ni le diminuer).
nonisolated enum ReputationScoring {
    static let maxDomainsPerAnalysis = 5

    /// Points ajoutés selon la confiance (1 à 3) de l'entrée.
    static func points(forConfidence confidence: Int) -> Int {
        switch confidence {
        case ...1: 15
        case 2: 30
        default: 45
        }
    }

    /// Hôtes à interroger : liens non officiels, hors IP et raccourcisseurs, un seul par domaine enregistrable.
    static func hostsToLookUp(in text: String, catalog: OrganizationCatalog) -> [String] {
        let limited = String(text.prefix(ContextBuilder.maxCharacters))
        let range = NSRange(location: 0, length: (limited as NSString).length)
        var seen = Set<String>()
        var hosts: [String] = []
        for link in LinkAnalyzer.extract(from: limited, range: range, catalog: catalog) {
            guard !link.isKnownOfficial, !link.isIPAddress, !link.isShortener,
                  let registrable = DomainHash.registrableDomain(forHost: link.host),
                  seen.insert(registrable).inserted
            else { continue }
            hosts.append(link.host)
            if hosts.count == maxDomainsPerAnalysis { break }
        }
        return hosts
    }

    /// Combine le résultat local et les entrées trouvées. Sans entrée : le résultat local, inchangé.
    static func apply(_ entries: [ReputationEntry], to result: AnalysisResult) -> AnalysisResult {
        guard let best = entries.max(by: { $0.confidence < $1.confidence }) else { return result }
        let points = points(forConfidence: best.confidence)
        let signal = DetectionSignal(
            kind: .reportedDomain,
            title: "Site déjà signalé",
            explanation: "Un lien de ce message pointe vers un site déjà signalé comme frauduleux. Cette liste peut être incomplète ou dépassée : son absence ne prouve rien.",
            points: points, ruleID: "online.reportedDomain"
        )
        var actions = result.actions
        for action in [RecommendedAction.doNotClick, .blockSender, .report33700] where !actions.contains(action) {
            actions.append(action)
        }
        return AnalysisResult(
            inputType: result.inputType, text: result.text,
            score: min(100, max(20, result.score) + points),
            signals: result.signals + [signal],
            actions: actions
        )
    }
}

nonisolated extension ReputationScoring {
    /// Numéros du texte à rechercher dans la liste signée (bornés, sans doublon).
    static let maxPhonesPerAnalysis = 5

    static func phonesToLookUp(in text: String) -> [String] {
        let limited = String(text.prefix(ContextBuilder.maxCharacters))
        let range = NSRange(location: 0, length: (limited as NSString).length)
        return Array(PhoneNumberAnalyzer.extract(from: limited, range: range).prefix(maxPhonesPerAnalysis).map(\.e164))
    }

    /// Un numéro présent dans la liste vérifiée ne peut qu'augmenter le score. Un numéro affiché peut être usurpé.
    static func applyReportedNumbers(_ entries: [ThreatPhoneEntry], to result: AnalysisResult) -> AnalysisResult {
        guard !entries.isEmpty else { return result }
        let signal = DetectionSignal(
            kind: .reportedNumber,
            title: "Numéro déjà signalé",
            explanation: "Ce numéro figure dans une liste de numéros signalés comme frauduleux. Cette liste peut être incomplète ou dépassée, et un numéro affiché peut être usurpé : son absence ne prouve rien.",
            points: 45, ruleID: "online.reportedNumber"
        )
        var actions = result.actions
        for action in [RecommendedAction.blockSender, .report33700, .contactOfficialNumber] where !actions.contains(action) {
            actions.append(action)
        }
        return AnalysisResult(
            inputType: result.inputType, text: result.text,
            score: min(100, max(20, result.score) + 45),
            signals: result.signals + [signal],
            actions: actions
        )
    }
}

nonisolated struct ReputationAwareAnalysisService: RiskAnalysisService {
    private let base: any RiskAnalysisService
    private let reputation: any RemoteRiskAnalysisService
    private let threatCache: ThreatCacheService?
    private let catalogProvider: @Sendable () -> OrganizationCatalog

    init(
        base: any RiskAnalysisService, reputation: any RemoteRiskAnalysisService,
        threatCache: ThreatCacheService? = nil,
        catalogProvider: @escaping @Sendable () -> OrganizationCatalog
    ) {
        self.base = base
        self.reputation = reputation
        self.threatCache = threatCache
        self.catalogProvider = catalogProvider
    }

    @concurrent func analyze(_ text: String, inputType: InputType) async throws -> AnalysisResult {
        let local = try await base.analyze(text, inputType: inputType)
        try Task.checkCancellation()
        let withDomains = try await applyingDomainReputation(to: local)
        try Task.checkCancellation()
        return await applyingPhoneReputation(to: withDomains)
    }

    /// Numéros signalés : uniquement dans la liste déjà vérifiée en local. Aucun numéro n'est envoyé au serveur.
    private func applyingPhoneReputation(to result: AnalysisResult) async -> AnalysisResult {
        guard let threatCache else { return result }
        var found: [ThreatPhoneEntry] = []
        for phone in ReputationScoring.phonesToLookUp(in: result.text) {
            if let entry = await threatCache.lookup(phoneNumber: phone) { found.append(entry) }
        }
        return ReputationScoring.applyReportedNumbers(found, to: result)
    }

    private func applyingDomainReputation(to local: AnalysisResult) async throws -> AnalysisResult {
        // Réglage désactivé (le service de réputation ne répond alors rien, sans requête) ou aucun lien : résultat local tel quel.
        let hosts = ReputationScoring.hostsToLookUp(in: local.text, catalog: catalogProvider())
        guard !hosts.isEmpty else { return local }

        if let threatCache {
            var cached: [ReputationEntry] = []
            for host in hosts {
                if let entry = await threatCache.lookup(host: host) {
                    cached.append(ReputationEntry(
                        hash: entry.hash, category: ReputationCategory(rawValue: entry.threatType) ?? .other,
                        confidence: entry.confidence >= 90 ? 3 : 2, date: String(entry.lastSeenAt.prefix(10))
                    ))
                }
            }
            if !cached.isEmpty { return ReputationScoring.apply(cached, to: local) }
        }

        let reputation = reputation
        let entries = await withTaskGroup(of: ReputationEntry?.self) { group in
            for host in hosts { group.addTask { await reputation.reputation(forHost: host) } }
            var found: [ReputationEntry] = []
            for await entry in group { if let entry { found.append(entry) } }
            return found
        }
        try Task.checkCancellation()
        return ReputationScoring.apply(entries, to: local)
    }
}
