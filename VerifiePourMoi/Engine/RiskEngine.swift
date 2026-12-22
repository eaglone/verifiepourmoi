import Foundation

/// Chaîne de traitement unique :
/// validation → normalisation → liens → numéros → organismes (ContextBuilder) →
/// règles → fusion des doublons → score → explications → recommandations.
nonisolated struct RiskEngine: Sendable {
    let rules: [any RiskRule]

    init(rules: [any RiskRule] = RuleCatalog.all) {
        self.rules = rules
    }

    /// Synchrone et sans dépendance au MainActor. Lève `CancellationError` si la tâche appelante est annulée.
    func analyze(_ text: String, inputType: InputType, catalog: OrganizationCatalog = .embedded) throws -> AnalysisResult {
        // 1. Validation de l'entrée.
        guard !text.allSatisfy(\.isWhitespace) else {
            return AnalysisResult(inputType: inputType, text: text, score: 0, signals: [], actions: Self.baseActions(hasLink: false, score: 0))
        }
        try Task.checkCancellation()

        // 2 à 5. Contexte calculé une seule fois.
        let context = ContextBuilder.build(text: text, inputType: inputType, catalog: catalog)
        try Task.checkCancellation()

        // 6. Règles.
        var matched: [any RiskRule] = []
        try Perf.measure("regles") {
            for rule in rules {
                try Task.checkCancellation()
                if rule.evaluate(context) { matched.append(rule) }
            }
        }

        // 7. Fusion des doublons : un seul indice par nature, le plus lourd.
        let unique = Self.mergeDuplicates(matched)

        // 8. Score.
        let (score, bonus) = Self.score(for: unique)

        // 9. Explications (une par règle, avec sa contribution).
        var signals = unique.map {
            DetectionSignal(kind: $0.kind, title: $0.title, explanation: $0.explanation, points: $0.weight, ruleID: $0.id)
        }
        if bonus > 0 {
            signals.append(DetectionSignal(
                kind: .combined, title: "Plusieurs indices concordants",
                explanation: "Des indices de natures différentes apparaissent ensemble, ce qui renforce le doute.",
                points: bonus, ruleID: "synergy.combined"))
        }

        // 10. Recommandations.
        let actions = Self.actions(for: unique, hasLink: context.hasLink, score: score)
        return AnalysisResult(inputType: inputType, text: text, score: score, signals: signals, actions: actions)
    }

    // MARK: - Étapes pures (testables isolément)

    /// Garde, pour chaque nature d'indice, la règle de plus fort poids ; l'ordre d'apparition est conservé.
    static func mergeDuplicates(_ rules: [any RiskRule]) -> [any RiskRule] {
        var best: [SignalKind: any RiskRule] = [:]
        for rule in rules where (best[rule.kind]?.weight ?? Int.min) < rule.weight {
            best[rule.kind] = rule
        }
        return rules.filter { best[$0.kind]?.id == $0.id }
    }

    /// Retourne le score final (0…100) et la part due à la concordance d'indices.
    static func score(for rules: [any RiskRule]) -> (score: Int, bonus: Int) {
        guard !rules.isEmpty else { return (0, 0) }
        let base = rules.reduce(0) { $0 + $1.weight }

        // Des indices de natures différentes qui concordent augmentent fortement le doute.
        let categories = Set(rules.filter { $0.strength >= .moderate }.map(\.category))
        let bonus = categories.count >= 2 ? min(30, 12 * (categories.count - 1)) : 0

        var total = base + bonus
        let strongest = rules.map(\.strength).max() ?? .weak
        if strongest == .critical { total = max(total, 75) }   // jamais en dessous de « Risque élevé »
        if strongest == .weak { total = min(total, 39) }       // des indices faibles ne dépassent jamais « Prudence »
        total = max(20, min(100, total))                       // un indice détecté n'est jamais « aucun signal »
        return (total, bonus)
    }

    static func actions(for rules: [any RiskRule], hasLink: Bool, score: Int) -> [RecommendedAction] {
        var result = baseActions(hasLink: hasLink, score: score)
        for rule in rules {
            for action in rule.recommendations where !result.contains(action) {
                result.append(action)
            }
        }
        return result
    }

    private static func baseActions(hasLink: Bool, score: Int) -> [RecommendedAction] {
        var actions: [RecommendedAction] = [.contactOfficialNumber, .askRelative]
        if hasLink { actions.insert(.doNotClick, at: 0) }
        if score >= 20 { actions.append(contentsOf: [.blockSender, .report33700]) }
        return actions
    }
}
