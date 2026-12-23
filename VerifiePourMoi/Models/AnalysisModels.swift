import Foundation

nonisolated enum RiskLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case noObviousSignal
    case caution
    case verySuspicious
    case highRisk

    var id: String { rawValue }

    init(score: Int) {
        switch score {
        case ..<20: self = .noObviousSignal
        case ..<45: self = .caution
        case ..<70: self = .verySuspicious
        default: self = .highRisk
        }
    }

    var title: String {
        switch self {
        case .noObviousSignal: "Aucun signal évident"
        case .caution: "Prudence"
        case .verySuspicious: "Très suspect"
        case .highRisk: "Risque élevé"
        }
    }

    var symbol: String {
        switch self {
        case .noObviousSignal: "checkmark.shield"
        case .caution: "exclamationmark.triangle"
        case .verySuspicious: "exclamationmark.shield"
        case .highRisk: "hand.raised.fill"
        }
    }
}

nonisolated enum InputType: String, Codable, Sendable {
    case message
    case screenshot
    case url
}

/// Nature d'un indice. Sert aussi de clé de fusion : un même type d'indice n'est compté qu'une fois.
nonisolated enum SignalKind: String, Codable, Sendable {
    case urgency, payment, bankDetails, secretCode, prepaidCard, fakeBanker
    case delivery, administrativeRefund, changedNumber, remoteAccess
    case shortURL, ipAddress, deceptiveDomain, domainMismatch
    case unusualWording, otherMessenger
    // Ajouts : les anciennes analyses enregistrées restent lisibles (cas supplémentaires uniquement).
    case threat, bankCode, urgentTransfer, tollOrFine
    case lookalikeDomain, randomDomain, hiddenCharacters, combined
    /// Domaine présent dans la liste de réputation en ligne (source facultative).
    case reportedDomain
    /// Adresse de l'expéditeur (ou de réponse) qui ne correspond pas à l'organisme annoncé.
    case senderMismatch, senderLookalike
    /// Petite somme demandée sur un prétexte de livraison ; vote/concours avec lien ; extension de site à bas coût.
    case smallFee, voteContest, cheapDomain
    /// Numéros de téléphone : démarchage, surtaxe, origine à risque, faux organisme depuis un numéro de démarchage.
    case telemarketingNumber, premiumNumber, internationalNumber, posingFromTelemarketing
    /// Numéro présent dans la liste de réputation en ligne (source facultative).
    case reportedNumber
}

nonisolated struct DetectionSignal: Identifiable, Codable, Equatable, Sendable {
    let kind: SignalKind
    let title: String
    let explanation: String
    /// Contribution de cette règle au score (avant plafonnement).
    let points: Int
    /// Identifiant stable de la règle à l'origine de l'indice (absent des anciennes analyses).
    let ruleID: String?

    var id: SignalKind { kind }

    init(kind: SignalKind, title: String, explanation: String, points: Int, ruleID: String? = nil) {
        self.kind = kind
        self.title = title
        self.explanation = explanation
        self.points = points
        self.ruleID = ruleID
    }
}

nonisolated enum RecommendedAction: String, Codable, Identifiable, Sendable {
    case doNotClick, keepCodesPrivate, contactOfficialNumber, blockSender
    case report33700, callBank, changePassword, askRelative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .doNotClick: "Ne pas cliquer sur le lien"
        case .keepCodesPrivate: "Ne communiquer aucun code"
        case .contactOfficialNumber: "Contacter l’organisme avec son numéro officiel"
        case .blockSender: "Bloquer l’expéditeur"
        case .report33700: "Signaler au 33700"
        case .callBank: "Contacter immédiatement sa banque"
        case .changePassword: "Changer le mot de passe concerné"
        case .askRelative: "Demander l’avis d’un proche"
        }
    }

    var symbol: String {
        switch self {
        case .doNotClick: "link.badge.plus"
        case .keepCodesPrivate: "lock.shield"
        case .contactOfficialNumber: "phone"
        case .blockSender: "hand.raised"
        case .report33700: "flag"
        case .callBank: "building.columns"
        case .changePassword: "key"
        case .askRelative: "person.2"
        }
    }
}

nonisolated struct AnalysisResult: Sendable {
    let inputType: InputType
    let text: String
    let score: Int
    let signals: [DetectionSignal]
    let actions: [RecommendedAction]
    /// Rapport du moteur V2 (risque, confiance, preuves, sources…). Nil avec le moteur actuel (v1).
    var v2: V2Report? = nil

    var level: RiskLevel { RiskLevel(score: score) }

    var explanation: String {
        if level == .noObviousSignal {
            return "Aucun indice évident n’a été détecté. Cela ne signifie pas que le contenu est authentique. Vérifiez l’expéditeur par un autre moyen."
        }
        return "Plusieurs éléments du message ressemblent à des méthodes utilisées dans les tentatives de fraude. Vérifiez la demande par un canal officiel avant d’agir."
    }
}
