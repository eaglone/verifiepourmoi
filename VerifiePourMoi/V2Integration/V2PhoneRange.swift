import Foundation

/// Plage de numéros publiée par le serveur (document signé « phone-ranges »).
/// Une plage est une information de CONTEXTE (attribution d'un bloc, usage possible) : ce n'est JAMAIS un signalement.
/// Les plages VoIP sont étiquetées « usage légitime possible » par le serveur.
/// Type isolé dans son fichier pour être partagé avec l'extension de partage sans embarquer la synchronisation signée.
nonisolated struct V2PhoneRange: Sendable, Equatable {
    /// `telemarketing_block` (décision ARCEP), `telemarketing_allocation` (attribution dans un bloc) ou `voip_range` (liste tierce).
    let kind: String
    let basis: String
    let label: String
    let prefix: String
    let operatorName: String?
}
