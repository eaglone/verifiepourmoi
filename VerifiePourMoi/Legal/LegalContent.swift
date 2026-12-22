import Foundation

/// Un document juridique. Les mêmes fichiers (`legal-content.json`) sont publiés sur le site :
/// ils sont générés par `Legal/build-legal.mjs` à partir de `docs/legal`, ce qui garantit la cohérence app / site.
nonisolated struct LegalDocument: Codable, Identifiable, Hashable, Sendable {
    let slug: String
    let title: String
    let version: String
    /// Date au format `AAAA-MM-JJ`.
    let updated: String
    let order: Int
    let body: String

    var id: String { slug }

    /// « Version 0.1.0 · mis à jour le 21 décembre 2026 », lisible par VoiceOver.
    var versionDescription: String {
        "Version \(version), mis à jour le \(Self.longDate(updated))"
    }

    static func longDate(_ iso: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: iso) else { return iso }
        let display = DateFormatter()
        display.locale = Locale(identifier: "fr_FR")
        display.timeZone = parser.timeZone
        display.dateStyle = .long
        display.timeStyle = .none
        return display.string(from: date)
    }
}

nonisolated struct LegalContact: Codable, Hashable, Sendable {
    /// `nil` tant que l'éditeur n'a pas renseigné l'information (« À COMPLÉTER AVANT PUBLICATION »).
    let email: String?
    let siteBaseUrl: String?
}

nonisolated struct LegalContent: Codable, Sendable {
    let schemaVersion: Int
    let appName: String
    let contact: LegalContact
    /// Faux tant qu'il reste une information juridique à compléter ou à confirmer.
    let publishable: Bool
    let missingConfiguration: [String]
    let unconfirmedConfiguration: [String]
    let documents: [LegalDocument]

    func document(_ slug: String) -> LegalDocument? {
        documents.first { $0.slug == slug }
    }

    static func decode(_ data: Data) throws -> LegalContent {
        try JSONDecoder().decode(LegalContent.self, from: data)
    }

    /// Lecture hors connexion : le fichier est embarqué dans l'application.
    static func load(bundle: Bundle = .main) -> LegalContent? {
        let url = bundle.url(forResource: "legal-content", withExtension: "json")
            ?? bundle.url(forResource: "legal-content", withExtension: "json", subdirectory: "Legal")
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }

    static let shared: LegalContent? = load()
}

/// Acceptation des conditions d'utilisation : c'est l'acceptation d'un contrat, distincte de tout consentement
/// au sens du RGPD et de toute autorisation iOS. Seuls la version acceptée et la date sont conservées, sur l'iPhone.
nonisolated enum TermsAcceptance {
    static let versionKey = "acceptedTermsVersion"
    static let dateKey = "acceptedTermsDate"

    static func needsAcceptance(content: LegalContent?, acceptedVersion: String) -> Bool {
        guard let version = content?.document("cgu")?.version else { return false }
        return acceptedVersion != version
    }
}

/// Clés des réglages facultatifs. Chacun est indépendant et désactivé par défaut lorsqu'il déclenche un traitement
/// sortant ou une conservation. Les fonctions « partage communautaire », « statistiques », « notifications » et
/// « protection familiale » n'existent pas dans cette version : aucun réglage n'est affiché tant qu'elles n'existent pas.
nonisolated enum ConsentKeys {
    static let onlineVerification = OnlinePreferences.key
    static let automaticSave = "automaticSave"
    static let hideSensitiveHistory = "hideSensitiveHistory"

    /// Retire tous les consentements facultatifs en une action.
    static func withdrawAll(_ defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: onlineVerification)
        defaults.set(false, forKey: automaticSave)
    }
}
