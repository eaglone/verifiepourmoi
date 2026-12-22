import Foundation

/// Transforme un verdict en texte affichable. Règles de produit impératives :
/// - un numéro absent est « Inconnu », jamais « sûr » ;
/// - seul `verified_threat` déclenche un avertissement fort ; `suspicious` et `disputed` restent « à vérifier » ;
/// - le numéro affiché peut toujours être usurpé ;
/// - le niveau de confiance dans les données est distinct du risque.
nonisolated struct PhoneReputationPresentation: Sendable, Equatable {
    enum Tone: Sendable, Equatable { case strongWarning, toVerify, neutral }

    let tone: Tone
    let title: String
    let summary: String
    let symbol: String
    /// Lignes de détail (catégorie, type de numéro, confiance, base utilisée).
    let details: [String]
    /// Toujours présent : le numéro affiché peut être usurpé.
    let spoofingNotice: String
    /// Note sur la fraîcheur des données ; nil si la base est à jour.
    let dataNotice: String?
}

nonisolated enum PhoneReputationPresenter {
    static let spoofingNotice = "Le numéro affiché peut être usurpé : un vrai organisme peut apparaître à l’écran alors que l’appel vient d’ailleurs, et inversement."

    static func present(_ verdict: PhoneReputationVerdict) -> PhoneReputationPresentation {
        var details: [String] = []
        if let category = verdict.threatCategory, !category.isEmpty { details.append("Type de signalement : \(category.replacingOccurrences(of: "_", with: " "))") }
        if let numberCategory = verdict.numberCategory { details.append(numberCategory.label) }
        if let confidence = verdict.confidence { details.append("Confiance dans les données : \(confidence.text)") }

        switch verdict.source {
        case .localBase(let version, _): details.append("Base locale, version \(version)")
        case .noLocalBase: break
        case .server: details.append("Réponse du serveur")
        }

        let dataNotice: String? = switch verdict.source {
        case .noLocalBase: "Aucune base de réputation à jour n’est disponible sur cet iPhone : ce résultat est incomplet."
        case .localBase(_, let expired) where expired: "La base de réputation est ancienne : ce résultat peut être dépassé."
        default: nil
        }

        switch verdict.status {
        case .verifiedThreat:
            return PhoneReputationPresentation(
                tone: .strongWarning, title: "Numéro signalé et vérifié",
                summary: "Ce numéro figure parmi les menaces confirmées. Ne communiquez aucune information, ne rappelez pas ce numéro et raccrochez. Si vous devez joindre l’organisme annoncé, utilisez son numéro officiel.",
                symbol: "exclamationmark.octagon.fill", details: details, spoofingNotice: spoofingNotice, dataNotice: dataNotice)
        case .suspicious:
            return PhoneReputationPresentation(
                tone: .toVerify, title: "À vérifier",
                summary: "Des signalements existent pour ce numéro, mais ils ne suffisent pas à confirmer une fraude. Un signalement isolé n’est pas une preuve. Restez prudent et ne communiquez aucune information sensible.",
                symbol: "questionmark.circle.fill", details: details, spoofingNotice: spoofingNotice, dataNotice: dataNotice)
        case .disputed:
            return PhoneReputationPresentation(
                tone: .toVerify, title: "À vérifier : réputation contestée",
                summary: "Les informations sur ce numéro sont contestées ou contradictoires. Aucune conclusion ne peut en être tirée : restez prudent.",
                symbol: "questionmark.circle.fill", details: details, spoofingNotice: spoofingNotice, dataNotice: dataNotice)
        case .unknown:
            return PhoneReputationPresentation(
                tone: .neutral, title: "Numéro inconnu",
                summary: "Ce numéro n’apparaît pas dans notre base. Cela ne veut pas dire qu’il est fiable : un numéro peut être récent, ou usurpé. Au moindre doute, raccrochez et rappelez l’organisme par son numéro officiel.",
                symbol: "questionmark.circle", details: details, spoofingNotice: spoofingNotice, dataNotice: dataNotice)
        }
    }
}
