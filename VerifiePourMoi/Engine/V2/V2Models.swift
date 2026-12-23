import Foundation

// Moteur antifraude V2 — modèles d'entrée et de sortie.
// Portage du moteur de référence (types.ts) : mêmes noms de champs, mêmes valeurs de chaînes, afin que les
// décisions Swift et serveur soient comparables champ à champ. Aucune E/S : ce code n'ouvre jamais d'URL.

nonisolated enum V2 {
    /// Version du moteur de référence dont ce code est le portage.
    static let engineVersion = "2.0.0-dev"
}

nonisolated enum V2SourceName: String, Codable, Sendable, CaseIterable {
    case urlIntel = "url_intel"
    case phoneReputation = "phone_reputation"
    case campaigns
    case semantic
}

nonisolated enum V2SourceStatus: String, Codable, Sendable {
    case available, unavailable, stale
    case notConfigured = "not_configured"
}

nonisolated struct V2DomainIntel: Codable, Sendable, Equatable {
    var category: String?
    var confidence: Double
    var lastSeenAt: String
    var expiresAt: String
    var source: String
    var verified: Bool
    var licenseOk: Bool
}

nonisolated struct V2PhoneIntel: Codable, Sendable, Equatable {
    /// unknown | reported | suspicious | verified_threat | disputed | expired
    var status: String
    var confidence: Double
    var category: String?
    var lastSeenAt: String?
    var expiresAt: String?
    var source: String
}

nonisolated struct V2CampaignHint: Codable, Sendable, Equatable {
    var campaignId: String
    var domains: [String]
    var phones: [String]
    var fingerprints: [String]
    var category: String?
    var firstSeenAt: String
    var lastSeenAt: String
    var reports: Int
}

nonisolated struct V2IntelSnapshot: Codable, Sendable, Equatable {
    var domains: [String: V2DomainIntel] = [:]
    var phones: [String: V2PhoneIntel] = [:]
    var campaigns: [V2CampaignHint] = []

    private enum CodingKeys: String, CodingKey { case domains, phones, campaigns }

    /// Chaque rubrique est facultative dans l'instantané reçu.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        domains = try container.decodeIfPresent([String: V2DomainIntel].self, forKey: .domains) ?? [:]
        phones = try container.decodeIfPresent([String: V2PhoneIntel].self, forKey: .phones) ?? [:]
        campaigns = try container.decodeIfPresent([V2CampaignHint].self, forKey: .campaigns) ?? []
    }

    init(domains: [String: V2DomainIntel] = [:], phones: [String: V2PhoneIntel] = [:], campaigns: [V2CampaignHint] = []) {
        self.domains = domains
        self.phones = phones
        self.campaigns = campaigns
    }
}

nonisolated struct V2Input: Sendable {
    /// Contenu NON FIABLE : traité exclusivement comme des données.
    var text: String = ""
    /// sms | call_transcript | email | messaging | qr | web | unknown
    var channel: String?
    /// E.164. Peut être usurpé.
    var senderNumber: String?
    var urls: [String] = []
    /// Contenu décodé de QR codes extraits par l'app.
    var qrPayloads: [String] = []
    var contactKnown: Bool?
    var unsolicited: Bool?
    var ocr: Bool?
    var repeatedAttempts: Int?
    var contactedUnderPressure: Bool?
    var intel = V2IntelSnapshot()
    /// Disponibilité des sources consultées. Une source absente est « not_configured ».
    var sources: [V2SourceName: V2SourceStatus] = [:]
    var now = Date()

    init(text: String = "", channel: String? = nil, senderNumber: String? = nil) {
        self.text = text
        self.channel = channel
        self.senderNumber = senderNumber
    }
}

nonisolated struct V2Evidence: Codable, Sendable, Equatable {
    var kind: String
    /// Identifiant de signal/règle ou indicateur technique (domaine, E.164). Jamais un extrait du message.
    var ref: String
    var note: String?
}

nonisolated struct V2Detector: Codable, Sendable, Equatable {
    var detectorId: String
    var layer: String
    var evidence: [V2Evidence]
    var riskContribution: Double
    var confidence: Double
    var source: String
    var validUntil: String?
    var evidenceGroup: String
    var category: String?
    var strong: Bool
    var correlationOnly: Bool?
}

nonisolated struct V2Decision: Codable, Sendable, Equatable {
    var warn: Bool
    var recommendVerification: Bool
    var identifyCall: Bool
    var autoBlockEligible: Bool
    /// none | warn | verify | identify_call | auto_block_eligible
    var recommended: String
    var reasons: [String]
}

nonisolated struct V2CategoryScore: Codable, Sendable, Equatable {
    var category: String
    var score: Int
}

nonisolated struct V2URLInfo: Codable, Sendable, Equatable {
    var registrableDomain: String?
    var host: String
    var flags: [String]
}

nonisolated struct V2Output: Sendable {
    var engineVersion: String
    var rulesVersion: String
    /// Score de risque 0–100. Ne mesure PAS la fiabilité des données.
    var riskScore: Int
    /// none_detected | low | medium | high | critical
    var riskLevel: String
    var confidence: Double
    var confidenceFactors: [String]
    var requestedSources: [V2SourceName]
    var sourceStatus: [V2SourceName: V2SourceStatus]
    var sourcesDegraded: Bool
    var decision: V2Decision
    var categories: [V2CategoryScore]
    var detectors: [V2Detector]
    var normalizationFlags: [String: Int]
    var urls: [V2URLInfo]
    var phones: [String]
    var truncated: Bool
    /// Toujours présents : l'absence de signal n'est jamais une garantie.
    var warnings: [String]
}
