import Foundation

/// Réponse de `POST /api/v2/analyze` (contrat `EngineResponse`). Contenu du serveur = donnée NON FIABLE :
/// décodage borné, valeurs hors limites rejetées, aucun champ inconnu exploité.
nonisolated struct V2RemoteResponse: Decodable, Sendable {
    struct Confidence: Decodable, Sendable { var value: Double; var factors: [String] }
    struct SourceAvailability: Decodable, Sendable { var requested: [String]; var status: [String: String]; var degraded: Bool }

    var engineVersion: String
    var rulesVersion: String
    var riskScore: Int
    var riskLevel: String
    var confidence: Confidence
    var sourceAvailability: SourceAvailability
    var decision: V2Decision
    var categories: [V2CategoryScore]
    var detectors: [V2Detector]
    var warnings: [String]

    private static let levels: Set<String> = ["none_detected", "low", "medium", "high", "critical"]
    private static let recommendations: Set<String> = ["none", "warn", "verify", "identify_call", "auto_block_eligible"]

    /// Convertit en sortie de moteur, ou nil si la réponse est incohérente.
    func validatedOutput() -> V2Output? {
        guard (0...100).contains(riskScore), Self.levels.contains(riskLevel), confidence.value.isFinite, (0...1).contains(confidence.value),
              Self.recommendations.contains(decision.recommended),
              confidence.factors.count <= 40, categories.count <= 40, detectors.count <= 100, warnings.count <= 40,
              detectors.allSatisfy({ $0.riskContribution.isFinite && (0...100).contains($0.riskContribution) && $0.confidence.isFinite && $0.evidence.count <= 40 })
        else { return nil }
        var status: [V2SourceName: V2SourceStatus] = [:]
        for (key, value) in sourceAvailability.status {
            if let name = V2SourceName(rawValue: key), let s = V2SourceStatus(rawValue: value) { status[name] = s }
        }
        let requested = sourceAvailability.requested.compactMap(V2SourceName.init(rawValue:))
        return V2Output(
            engineVersion: String(engineVersion.prefix(40)), rulesVersion: String(rulesVersion.prefix(40)), riskScore: riskScore, riskLevel: riskLevel,
            confidence: confidence.value, confidenceFactors: confidence.factors.map { String($0.prefix(80)) }, requestedSources: requested,
            sourceStatus: status, sourcesDegraded: sourceAvailability.degraded, decision: decision, categories: categories,
            detectors: detectors.map { var d = $0; d.source = "server/" + String(d.source.prefix(60)); return d },
            normalizationFlags: [:], urls: [], phones: [], truncated: false, warnings: warnings.map { String($0.prefix(80)) })
    }
}

/// Fusion du résultat local et du résultat serveur.
/// Règle absolue : un résultat distant « inconnu » ou rassurant ne remplace JAMAIS un résultat local préoccupant.
/// Le risque final est le plus élevé des deux ; seule la confiance dépend de l'accord entre les deux analyses.
nonisolated enum V2Merge {
    private static let levelOrder = ["none_detected", "low", "medium", "high", "critical"]
    private static let decisionOrder = ["none", "warn", "verify", "identify_call", "auto_block_eligible"]

    static func merge(local: V2Output, remote: V2Output) -> V2Output {
        var merged = local
        merged.riskScore = max(local.riskScore, remote.riskScore)
        let localLevel = levelOrder.firstIndex(of: local.riskLevel) ?? 0
        let remoteLevel = levelOrder.firstIndex(of: remote.riskLevel) ?? 0
        merged.riskLevel = levelOrder[max(localLevel, remoteLevel)]

        let d1 = local.decision, d2 = remote.decision
        let recommended = decisionOrder[max(decisionOrder.firstIndex(of: d1.recommended) ?? 0, decisionOrder.firstIndex(of: d2.recommended) ?? 0)]
        var reasons = d1.reasons
        for reason in d2.reasons where !reasons.contains(reason) { reasons.append(reason) }
        merged.decision = V2Decision(
            warn: d1.warn || d2.warn, recommendVerification: d1.recommendVerification || d2.recommendVerification,
            identifyCall: d1.identifyCall || d2.identifyCall,
            // Le blocage n'est envisageable que si l'une des deux analyses l'a établi avec sa propre preuve forte vérifiée.
            autoBlockEligible: d1.autoBlockEligible || d2.autoBlockEligible, recommended: recommended, reasons: reasons)

        // Catégories : meilleur score par catégorie.
        var best: [String: Int] = [:]
        var order: [String] = []
        for c in local.categories + remote.categories {
            if best[c.category] == nil { order.append(c.category) }
            best[c.category] = max(best[c.category] ?? 0, c.score)
        }
        merged.categories = order.map { V2CategoryScore(category: $0, score: best[$0] ?? 0) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.category < $1.category }

        // Détecteurs : ceux du serveur s'ajoutent, sans doublon d'identifiant et de groupe.
        let known = Set(local.detectors.map { "\($0.detectorId)|\($0.evidenceGroup)" })
        merged.detectors = local.detectors + remote.detectors.filter { !known.contains("\($0.detectorId)|\($0.evidenceGroup)") }

        // Sources : « disponible » dès qu'une des deux analyses a pu consulter la source.
        var status = local.sourceStatus
        for (name, state) in remote.sourceStatus where status[name] != .available { status[name] = state }
        merged.sourceStatus = status
        var requested = local.requestedSources
        for name in remote.requestedSources where !requested.contains(name) { requested.append(name) }
        merged.requestedSources = requested
        merged.sourcesDegraded = requested.contains { $0 != .semantic && status[$0] != .available }

        // Confiance : confirmée par un accord, réduite en cas de désaccord ; jamais relevée par un avis « rien à signaler ».
        var factors = local.confidenceFactors
        let localWarns = d1.warn, remoteWarns = d2.warn
        if localWarns && remoteWarns {
            merged.confidence = max(local.confidence, remote.confidence)
            factors.append("remote_agrees")
        } else if localWarns != remoteWarns {
            merged.confidence = min(local.confidence, remote.confidence)
            factors.append("local_remote_disagree")
        }
        merged.confidenceFactors = factors

        var warnings = local.warnings
        for w in remote.warnings where !warnings.contains(w) { warnings.append(w) }
        merged.warnings = warnings.sorted()
        return merged
    }

    /// Le serveur n'a pas pu être consulté : le résultat local est conservé et la confiance est signalée comme limitée.
    static func markRemoteUnavailable(_ local: V2Output) -> V2Output {
        var output = local
        output.confidenceFactors.append("remote_unavailable")
        return output
    }
}
