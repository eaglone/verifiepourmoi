import Foundation

/// Résultat du moteur V2 prêt à afficher : risque, confiance, preuves réellement détectées, sources,
/// fraîcheur des données, limites et conseils. Données pures (aucune dépendance au moteur).
/// Un « risque faible » n'est jamais présenté comme une garantie.
nonisolated struct V2Report: Sendable, Equatable {
    struct Evidence: Sendable, Equatable, Identifiable {
        var id: String
        var title: String
        var detail: String?
        /// Origine lisible : « Texte », « Lien », « Numéro », « Contexte », « Serveur »…
        var origin: String
        /// Preuve forte : source vérifiée, récente, licenciée.
        var isStrong: Bool
    }

    struct SourceLine: Sendable, Equatable, Identifiable {
        var id: String
        var name: String
        var status: String
        var detail: String?
    }

    /// Issue de la consultation facultative du serveur.
    enum RemoteState: Sendable, Equatable {
        /// Non demandée (réglage désactivé) : l'analyse est entièrement locale.
        case notRequested
        /// Réponse reçue et fusionnée avec le résultat local.
        case merged
        /// Serveur injoignable ou en erreur : le résultat local est conservé.
        case unavailable
        /// Service d'analyse distante non déployé côté serveur.
        case notDeployed
    }

    var riskScore: Int
    /// none_detected | low | medium | high | critical
    var riskLevelKey: String
    var riskTitle: String
    var confidencePercent: Int
    var confidenceTitle: String
    var confidenceNotes: [String]
    var evidence: [Evidence]
    var sources: [SourceLine]
    /// Version et date des données utilisées (règles, bases signées, liste des suffixes).
    var freshness: [String]
    var limitations: [String]
    var decisionTitle: String
    var remote: RemoteState
    var rulesVersion: String
}
