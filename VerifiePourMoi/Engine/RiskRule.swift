import Foundation

/// Famille d'un indice. Sert à détecter la concordance entre indices de natures différentes.
nonisolated enum RuleCategory: String, Sendable {
    case pressure, financial, credentials, impersonation, delivery, link, social
}

/// Poids qualitatif d'une règle, utilisé par le calcul du score :
/// - `weak` : contexte seul, ne peut jamais dépasser « Prudence » ;
/// - `critical` : impose au moins « Risque élevé ».
nonisolated enum RuleStrength: Int, Comparable, Sendable {
    case weak, moderate, strong, critical

    static func < (lhs: RuleStrength, rhs: RuleStrength) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Règle de détection indépendante et testable : elle ne dépend que du contexte qu'on lui fournit.
nonisolated protocol RiskRule: Sendable {
    /// Identifiant stable (ne change jamais : il est conservé dans l'historique).
    var id: String { get }
    var kind: SignalKind { get }
    var category: RuleCategory { get }
    var strength: RuleStrength { get }
    /// Points ajoutés au score lorsque la règle s'applique.
    var weight: Int { get }
    var title: String { get }
    /// Explication compréhensible, sans vocabulaire technique.
    var explanation: String { get }
    var recommendations: [RecommendedAction] { get }
    func evaluate(_ context: AnalysisContext) -> Bool
}

nonisolated struct ClosureRule: RiskRule {
    let id: String
    let kind: SignalKind
    let category: RuleCategory
    let strength: RuleStrength
    let weight: Int
    let title: String
    let explanation: String
    let recommendations: [RecommendedAction]
    private let predicate: @Sendable (AnalysisContext) -> Bool

    init(
        id: String, kind: SignalKind, category: RuleCategory, strength: RuleStrength, weight: Int,
        title: String, explanation: String, recommendations: [RecommendedAction] = [],
        when predicate: @escaping @Sendable (AnalysisContext) -> Bool
    ) {
        self.id = id
        self.kind = kind
        self.category = category
        self.strength = strength
        self.weight = weight
        self.title = title
        self.explanation = explanation
        self.recommendations = recommendations
        self.predicate = predicate
    }

    func evaluate(_ context: AnalysisContext) -> Bool { predicate(context) }
}
