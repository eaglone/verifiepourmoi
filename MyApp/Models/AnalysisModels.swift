import Foundation

enum RiskLevel: String, Codable, CaseIterable, Identifiable {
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

enum InputType: String, Codable {
    case message
    case screenshot
    case url
}

enum SignalKind: String, Codable {
    case urgency, payment, bankDetails, secretCode, prepaidCard, fakeBanker
    case delivery, administrativeRefund, changedNumber, remoteAccess
    case shortURL, ipAddress, deceptiveDomain, domainMismatch
    case unusualWording, otherMessenger
}

struct DetectionSignal: Identifiable, Codable, Equatable {
    let kind: SignalKind
    let title: String
    let explanation: String
    let points: Int

    var id: SignalKind { kind }
}

enum RecommendedAction: String, Codable, Identifiable {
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

struct AnalysisResult {
    let inputType: InputType
    let text: String
    let score: Int
    let signals: [DetectionSignal]
    let actions: [RecommendedAction]

    var level: RiskLevel { RiskLevel(score: score) }

    var explanation: String {
        if level == .noObviousSignal {
            return "Aucun signal évident n’a été détecté. Cela ne garantit pas que le message soit authentique. Vérifiez l’expéditeur par un autre moyen."
        }
        return "Plusieurs éléments du message ressemblent à des méthodes utilisées dans les tentatives de fraude. Vérifiez la demande par un canal officiel avant d’agir."
    }
}
