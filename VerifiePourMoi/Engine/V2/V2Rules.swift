import Foundation

/// Document de règles V2 (payload de `rules-v2.json`). Les expressions régulières sont des DONNÉES vérifiées :
/// elles ne sont compilées qu'après validation stricte (schéma, longueurs, références, compilation, durée).
nonisolated struct V2Rules: Codable, Sendable, Equatable {
    struct Thresholds: Codable, Sendable, Equatable {
        var warn: Int, verify: Int, identifyCall: Int, autoBlock: Int
        var autoBlockMinConfidencePct: Int, autoBlockMinStrongContribution: Int
    }
    struct Fusion: Codable, Sendable, Equatable {
        var weakCap: Int, legitimacyDampingPct: Int, semanticMaxContribution: Int
        var campaignMaxContribution: Int, obfuscationCap: Int, structuralUrlCap: Int
    }
    struct Limits: Codable, Sendable, Equatable {
        var maxTextLength: Int, maxUrls: Int
    }
    struct Brand: Codable, Sendable, Equatable {
        var id: String, label: String, pattern: String
        var labels: [String], officialDomains: [String]
        var officialSuffixes: [String]?
    }
    struct Signal: Codable, Sendable, Equatable {
        var id: String, family: String
        var patterns: [String]
        var unless: [String]?
        var langs: [String]?
    }
    struct Booster: Codable, Sendable, Equatable {
        var signals: [String]
        var weight: Int
        var family: String
    }
    struct Scenario: Codable, Sendable, Equatable {
        var id: String, category: String
        var requiresAll: [[String]]
        var base: Int
        var boosters: [Booster]
        var cap: Int?
    }
    struct ContextWhen: Codable, Sendable, Equatable {
        var categoriesAny: [String]?
        var channelAny: [String]?
        var senderKindAny: [String]?
        var senderCountryNot: String?
        var contactKnown: Bool?
        var qrPresent: Bool?
        var brandUrlMismatch: Bool?
        var premiumCallback: Bool?
    }
    struct ContextRule: Codable, Sendable, Equatable {
        var id: String
        var when: ContextWhen
        var add: Int
        var note: String
    }

    var schemaVersion: String
    var rulesVersion: String
    var generatedAt: String
    var description: String
    var thresholds: Thresholds
    var fusion: Fusion
    var limits: Limits
    var categoryMapping: [String: String]
    var shorteners: [String]
    var suspiciousTlds: [String]
    var hostingPlatforms: [String]
    var brands: [Brand]
    var signals: [Signal]
    var scenarios: [Scenario]
    var contextRules: [ContextRule]
}

nonisolated enum V2RulesError: Error, Equatable, CustomStringConvertible {
    case malformed(String)
    case invalid(String)

    var description: String {
        switch self {
        case .malformed(let detail): "malformed: \(detail)"
        case .invalid(let detail): "invalid_rules: \(detail)"
        }
    }
}

nonisolated enum V2RulesValidator {
    static let pseudoSignals: Set<String> = ["@url", "@phone_in_text", "@qr", "@shortener_url", "@brand_url_mismatch", "@premium_callback"]
    static let categories: Set<String> = [
        "bank_impersonation", "parcel_delivery", "toll_unpaid", "fine_payment", "refund_lure", "government_impersonation",
        "family_new_number", "tech_support", "investment", "bank_details_change", "romance", "job_offer", "marketplace_p2p",
        "otp_request", "remote_access", "unusual_payment", "pressure_tactics", "manipulation_attempt",
    ]
    /// Bornes du schéma `rules.schema.json` : un document hors bornes n'est jamais chargé.
    static let maxRegexLength = 6000
    static let maxSignals = 400, maxScenarios = 200, maxBrands = 400, maxListItems = 2000

    /// Décodage strict d'un payload JSON : refuse tout champ inconnu (le serveur parle alors un format que
    /// cette version de l'app ne comprend pas).
    static func decode(_ data: Data) throws -> V2Rules {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw V2RulesError.malformed("not an object")
        }
        try checkKeys(object, allowed: ["schemaVersion", "rulesVersion", "generatedAt", "description", "thresholds", "fusion", "limits",
                                         "categoryMapping", "shorteners", "suspiciousTlds", "hostingPlatforms", "brands", "signals",
                                         "scenarios", "contextRules"], at: "root")
        try checkKeys(object["thresholds"] as? [String: Any], allowed: ["warn", "verify", "identifyCall", "autoBlock",
                                                                          "autoBlockMinConfidencePct", "autoBlockMinStrongContribution"], at: "thresholds")
        try checkKeys(object["fusion"] as? [String: Any], allowed: ["weakCap", "legitimacyDampingPct", "semanticMaxContribution",
                                                                      "campaignMaxContribution", "obfuscationCap", "structuralUrlCap"], at: "fusion")
        try checkKeys(object["limits"] as? [String: Any], allowed: ["maxTextLength", "maxUrls"], at: "limits")
        for item in object["brands"] as? [[String: Any]] ?? [] {
            try checkKeys(item, allowed: ["id", "label", "pattern", "labels", "officialDomains", "officialSuffixes"], at: "brand")
        }
        for item in object["signals"] as? [[String: Any]] ?? [] {
            try checkKeys(item, allowed: ["id", "family", "patterns", "unless", "langs"], at: "signal")
        }
        for item in object["scenarios"] as? [[String: Any]] ?? [] {
            try checkKeys(item, allowed: ["id", "category", "requiresAll", "base", "boosters", "cap"], at: "scenario")
        }
        for item in object["contextRules"] as? [[String: Any]] ?? [] {
            try checkKeys(item, allowed: ["id", "when", "add", "note"], at: "contextRule")
            try checkKeys(item["when"] as? [String: Any], allowed: ["categoriesAny", "channelAny", "senderKindAny", "senderCountryNot",
                                                                     "contactKnown", "qrPresent", "brandUrlMismatch", "premiumCallback"], at: "contextRule.when")
        }
        let rules: V2Rules
        do { rules = try JSONDecoder().decode(V2Rules.self, from: data) } catch { throw V2RulesError.malformed("\(error)") }
        try validate(rules)
        return rules
    }

    private static func checkKeys(_ object: [String: Any]?, allowed: Set<String>, at path: String) throws {
        guard let object else { throw V2RulesError.malformed("\(path) missing") }
        for key in object.keys where !allowed.contains(key) { throw V2RulesError.invalid("unknown field \(path).\(key)") }
    }

    private static func isID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x5F }
    }

    private static func inScore(_ value: Int) -> Bool { (0...100).contains(value) }

    /// Validation structurelle + contrôle des références. Une règle invalide ne se charge jamais à moitié.
    static func validate(_ r: V2Rules) throws {
        func fail(_ message: String) -> V2RulesError { .invalid(message) }
        guard r.schemaVersion == "2" else { throw fail("schemaVersion must be \"2\"") }
        guard isSemver(r.rulesVersion) else { throw fail("rulesVersion") }
        let t = r.thresholds
        for (name, value) in [("warn", t.warn), ("verify", t.verify), ("identifyCall", t.identifyCall), ("autoBlock", t.autoBlock),
                              ("autoBlockMinConfidencePct", t.autoBlockMinConfidencePct), ("autoBlockMinStrongContribution", t.autoBlockMinStrongContribution)] where !inScore(value) {
            throw fail("thresholds.\(name)")
        }
        guard t.warn < t.verify, t.verify < t.identifyCall, t.identifyCall < t.autoBlock else { throw fail("thresholds must be strictly increasing") }
        let f = r.fusion
        for (name, value) in [("weakCap", f.weakCap), ("legitimacyDampingPct", f.legitimacyDampingPct), ("semanticMaxContribution", f.semanticMaxContribution),
                              ("campaignMaxContribution", f.campaignMaxContribution), ("obfuscationCap", f.obfuscationCap), ("structuralUrlCap", f.structuralUrlCap)] where !inScore(value) {
            throw fail("fusion.\(name)")
        }
        guard (100...100_000).contains(r.limits.maxTextLength), (1...100).contains(r.limits.maxUrls) else { throw fail("limits") }
        guard r.description.utf8.count <= 500 else { throw fail("description too long") }
        guard r.signals.count <= maxSignals, r.scenarios.count <= maxScenarios, r.brands.count <= maxBrands,
              r.shorteners.count <= maxListItems, r.suspiciousTlds.count <= maxListItems, r.hostingPlatforms.count <= maxListItems,
              r.contextRules.count <= 100 else { throw fail("document too large") }

        var signalIDs = Set<String>()
        for s in r.signals {
            guard isID(s.id), isID(s.family), signalIDs.insert(s.id).inserted else { throw fail("signal id \(s.id)") }
            guard !s.patterns.isEmpty else { throw fail("signal \(s.id) patterns") }
            for pattern in s.patterns + (s.unless ?? []) {
                guard !pattern.isEmpty, pattern.utf8.count <= maxRegexLength, V2Regex.compile(pattern) != nil else { throw fail("signal \(s.id) bad regex") }
            }
        }
        var scenarioIDs = Set<String>()
        for sc in r.scenarios {
            guard isID(sc.id), scenarioIDs.insert(sc.id).inserted else { throw fail("duplicate scenario \(sc.id)") }
            guard categories.contains(sc.category) else { throw fail("scenario \(sc.id) category") }
            guard inScore(sc.base), sc.cap.map(inScore) ?? true, !sc.requiresAll.isEmpty, sc.requiresAll.allSatisfy({ !$0.isEmpty }) else { throw fail("scenario \(sc.id) values") }
            for ref in sc.requiresAll.flatMap({ $0 }) + sc.boosters.flatMap(\.signals) where !signalIDs.contains(ref) && !pseudoSignals.contains(ref) {
                throw fail("scenario \(sc.id) references unknown signal \(ref)")
            }
            for b in sc.boosters where !isID(b.family) || !(0...100).contains(b.weight) { throw fail("scenario \(sc.id) booster") }
        }
        for rule in r.contextRules {
            guard isID(rule.id), inScore(rule.add) else { throw fail("context rule \(rule.id)") }
            for category in rule.when.categoriesAny ?? [] where !categories.contains(category) { throw fail("context rule \(rule.id) category") }
        }
        var brandIDs = Set<String>()
        for b in r.brands {
            guard isID(b.id), brandIDs.insert(b.id).inserted, !b.labels.isEmpty, !b.officialDomains.isEmpty else { throw fail("brand \(b.id)") }
            guard !b.pattern.isEmpty, b.pattern.utf8.count <= maxRegexLength, V2Regex.compile(b.pattern) != nil else { throw fail("brand \(b.id) bad regex") }
            for domain in b.officialDomains where !domain.utf8.allSatisfy({ ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2E || $0 == 0x2D }) {
                throw fail("brand \(b.id) official domain")
            }
        }
    }

    private static func isSemver(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.utf8.count <= 6 && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }
    }
}

/// Compilation des expressions des règles (syntaxe ICU, proche de JavaScript avec les drapeaux « iu »).
nonisolated enum V2Regex {
    static func compile(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
}
