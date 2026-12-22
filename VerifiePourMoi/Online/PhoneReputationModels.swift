import CryptoKit
import Foundation

// Réputation de numéros de téléphone : modèles partagés par la synchronisation, la base locale et les écrans.
//
// Contrat du serveur de production :
//  - entrée de la base : {phoneNumber, status ("verified_threat"|"suspicious"), category, confidence (entier 0–100),
//    lastSeenAt (ISO 8601)} ; liste dans `payload.phones` ;
//  - delta : kind, version, baseVersion, added, updated, removed, resultCount, resultPhonesChecksum ;
//  - réponse de POST /api/v1/check/phone : reputationStatus, threatCategory, numberCategory, confidence, warning.

/// Clé publique Ed25519 (forme brute 32 octets, base64) qui authentifie la base de réputation.
/// Elle ne permet que de VÉRIFIER : la clé privée n'est jamais dans l'app.
nonisolated enum PhoneReputationPublicKey {
    static let rawBase64 = "HWlco8FvPYIJ8ch6NbPzJGvka2hgJw4SJy3VXslauSU="

    static func load() throws -> Curve25519.Signing.PublicKey {
        guard let raw = Data(base64Encoded: rawBase64), raw.count == 32 else { throw SignatureError.invalidPublicKey }
        do {
            return try Curve25519.Signing.PublicKey(rawRepresentation: raw)
        } catch {
            throw SignatureError.invalidPublicKey
        }
    }
}

nonisolated enum PhoneReputationPayloadKeys {
    /// Premier nom présent parmi ces clés = liste des entrées d'un document complet.
    static let entries = ["phones"]
}

// MARK: - Statuts

/// Statut de réputation renvoyé par le serveur. Toute valeur inconnue devient `.unknown`
/// (jamais « sûr »), et seul `.verifiedThreat` déclenche un avertissement fort.
nonisolated enum ReputationStatus: String, Sendable, Equatable {
    case unknown
    case suspicious
    case verifiedThreat = "verified_threat"
    case disputed

    init(serverValue: String?) {
        self = serverValue.flatMap(ReputationStatus.init(rawValue:)) ?? .unknown
    }
}

nonisolated enum NumberCategory: Sendable, Equatable {
    case geographic, mobile, nonGeographic, specialService
    case other(String)

    init(serverValue: String) {
        switch serverValue {
        case "geographic": self = .geographic
        case "mobile": self = .mobile
        case "non_geographic": self = .nonGeographic
        case "special_service": self = .specialService
        default: self = .other(serverValue)
        }
    }

    var label: String {
        switch self {
        case .geographic: "Numéro fixe"
        case .mobile: "Numéro mobile"
        case .nonGeographic: "Numéro non géographique"
        case .specialService: "Service spécial"
        case .other: "Autre type de numéro"
        }
    }
}

// MARK: - Entrée de la base locale

/// Une entrée de la base signée. L'objet JSON complet est conservé tel quel : la somme de contrôle
/// d'une liste porte sur ces objets, y compris les champs que l'app ne connaît pas encore.
nonisolated struct PhoneReputationEntry: Sendable, Equatable {
    let phoneNumber: String
    let fields: [String: JSONValue]

    init?(json: JSONValue) {
        guard let object = json.objectValue,
              let phone = object["phoneNumber"]?.stringValue,
              PhoneReputationEntry.isE164(phone)
        else { return nil }
        self.phoneNumber = phone
        self.fields = object
    }

    static func isE164(_ text: String) -> Bool {
        text.range(of: #"^\+[1-9][0-9]{7,14}$"#, options: .regularExpression) != nil
    }

    var json: JSONValue { .object(fields) }

    /// Une entrée de la base sans statut lisible reste « à vérifier » : elle est signée, donc connue du serveur.
    var reputationStatus: ReputationStatus {
        guard let raw = fields["status"]?.stringValue else { return .suspicious }
        let status = ReputationStatus(serverValue: raw)
        return status == .unknown ? .suspicious : status
    }

    var confidence: PhoneConfidence? { PhoneConfidence(json: fields["confidence"]) }
    var threatCategory: String? { fields["category"]?.stringValue }
    var numberCategory: NumberCategory? { nil }
}

/// Niveau de confiance dans les données (distinct du risque). Entier 0–100 ou libellé selon le serveur.
nonisolated enum PhoneConfidence: Sendable, Equatable {
    case percent(Int)
    case label(String)

    init?(json: JSONValue?) {
        switch json {
        case .integer(let value)?: self = .percent(Int(max(0, min(100, value))))
        case .string(let text)?: self = .label(text)
        default: return nil
        }
    }

    var text: String {
        switch self {
        case .percent(let value): "\(value) %"
        case .label(let raw):
            switch raw.lowercased() {
            case "low": "faible"
            case "medium": "moyen"
            case "high": "élevé"
            default: raw
            }
        }
    }
}

// MARK: - Réponse de POST /api/v1/check/phone

nonisolated struct PhoneCheckResponse: Sendable, Equatable {
    /// `malicious` uniquement si la menace est vérifiée, sinon `unknown`.
    let status: String
    let reputationStatus: ReputationStatus
    let confidence: PhoneConfidence?
    let threatCategory: String?
    let numberCategory: NumberCategory?
    /// `caller_id_can_be_spoofed` : le numéro affiché peut être usurpé.
    let warning: String?

    /// Lecture tolérante d'une réponse non signée : un champ absent ou inattendu ne casse pas la lecture.
    init?(data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.status = object["status"] as? String ?? "unknown"
        self.reputationStatus = ReputationStatus(serverValue: object["reputationStatus"] as? String)
        if let number = object["confidence"] as? Int { self.confidence = .percent(max(0, min(100, number))) }
        else if let text = object["confidence"] as? String { self.confidence = .label(text) }
        else { self.confidence = nil }
        self.threatCategory = object["threatCategory"] as? String
        self.numberCategory = (object["numberCategory"] as? String).map(NumberCategory.init(serverValue:))
        self.warning = object["warning"] as? String
    }
}

// MARK: - Résultat affiché

/// Ce que l'utilisateur voit pour un numéro. Construit par `PhoneReputationPresenter`.
nonisolated struct PhoneReputationVerdict: Sendable, Equatable {
    enum Source: Sendable, Equatable {
        /// Base locale signée (version) ; `expired` si sa date de validité est dépassée.
        case localBase(version: String, expired: Bool)
        /// Aucune base locale utilisable (jamais téléchargée ou expirée), numéro non trouvé.
        case noLocalBase
        /// Réponse du serveur à une demande explicite de l'utilisateur.
        case server
    }

    let e164: String
    let status: ReputationStatus
    let confidence: PhoneConfidence?
    let threatCategory: String?
    let numberCategory: NumberCategory?
    let source: Source
}
