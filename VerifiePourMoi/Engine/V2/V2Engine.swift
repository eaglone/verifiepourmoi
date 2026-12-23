import CryptoKit
import Foundation

// Moteur hybride V2 — portage de engine.ts / campaigns.ts.
// Pur : aucune E/S, aucun réseau, aucune ouverture d'URL. Le texte analysé est une donnée non fiable, jamais une instruction.
// L'IA locale (facultative) ne peut qu'AJOUTER du risque.

nonisolated struct V2SemanticLabel: Sendable, Equatable {
    var category: String
    var probability: Double
}

/// Classifieur sémantique facultatif. Reçoit le texte comme DONNÉE et ne retourne que des probabilités par catégorie.
nonisolated protocol V2SemanticClassifier: Sendable {
    var id: String { get }
    var version: String { get }
    func classify(_ untrustedText: String) async throws -> [V2SemanticLabel]
}

nonisolated enum V2Math {
    /// `Math.round` de JavaScript (arrondi vers +∞ pour les demi-valeurs).
    static func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }
    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { max(low, min(high, value)) }
    static func noisyOr(_ values: [Double]) -> Double {
        100 * (1 - values.reduce(1.0) { $0 * (1 - clamp($1, 0, 100) / 100) })
    }
    /// `Date.parse` : millisecondes depuis 1970, ou NaN si la chaîne n'est pas une date ISO valide.
    static func parseISO(_ value: String?) -> Double {
        guard let value else { return .nan }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: value) { return date.timeIntervalSince1970 * 1000 }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: value) { return date.timeIntervalSince1970 * 1000 }
        return .nan
    }
}

// MARK: - Corrélation de campagnes (indices, jamais preuves)

nonisolated enum V2Campaigns {
    private static let urlRun = V2Rx.make("https?:\\/\\/\\S+|www\\.\\S+")
    private static let digits = V2Rx.make("\\d+")
    private static let sketchSize = 16

    private static func tokens(_ deobf: String) -> [String] {
        var text = V2Rx.replace(urlRun, in: deobf, with: " ")
        text = V2Rx.replace(digits, in: text, with: "0")
        let cleaned = String(text.unicodeScalars.map { ($0.value >= 0x61 && $0.value <= 0x7A) || $0 == "0" ? Character($0) : " " })
        return cleaned.split(separator: " ").map(String.init).filter { $0.utf16.count > 2 }
    }

    /// Empreinte « bottom-k » de séquences de 4 mots : stable face aux variations mineures, sans contenu lisible.
    static func textSketch(_ deobf: String) -> [String] {
        let words = tokens(deobf)
        guard words.count >= 4 else { return [] }
        var hashes = Set<String>()
        for i in 0...(words.count - 4) {
            let digest = SHA256.hash(data: Data(words[i..<(i + 4)].joined(separator: " ").utf8))
            hashes.insert(String(digest.map { String(format: "%02x", $0) }.joined().prefix(12)))
        }
        return Array(hashes.sorted().prefix(sketchSize))
    }

    static func sketchSimilarity(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let sb = Set(b)
        let shared = a.filter { sb.contains($0) }.count
        return Double(shared) / Double(a.count + b.count - shared)
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a.utf16), y = Array(b.utf16)
        let m = x.count, n = y.count
        var previous = Array(0...n)
        for i in 1...max(m, 1) where m > 0 {
            var current = [Int](repeating: 0, count: n + 1)
            current[0] = i
            for j in 1...max(n, 1) where n > 0 {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[n]
    }
}

// MARK: - Moteur

nonisolated struct V2Engine: Sendable {
    let rules: V2Rules

    private struct CompiledSignal: @unchecked Sendable {
        let def: V2Rules.Signal
        let patterns: [NSRegularExpression]
        let unless: [NSRegularExpression]
    }
    private let signals: [CompiledSignal]
    private let brandRegex: [(brand: V2Rules.Brand, regex: NSRegularExpression)]
    private let officialByRegistrable: [String: V2Rules.Brand]
    private let signalFamilies: [String: String]

    private static let signalWindow = 48
    private static let maxMatchesPerSignal = 25

    /// Les règles doivent déjà avoir été validées (`V2RulesValidator`) : une expression non compilable est ignorée.
    init(rules: V2Rules) {
        self.rules = rules
        self.signals = rules.signals.map { def in
            CompiledSignal(def: def, patterns: def.patterns.compactMap(V2Regex.compile), unless: (def.unless ?? []).compactMap(V2Regex.compile))
        }
        self.signalFamilies = Dictionary(rules.signals.map { ($0.id, $0.family) }, uniquingKeysWith: { _, last in last })
        self.brandRegex = rules.brands.compactMap { brand in V2Regex.compile(brand.pattern).map { (brand, $0) } }
        var official: [String: V2Rules.Brand] = [:]
        for brand in rules.brands { for domain in brand.officialDomains { official[domain] = brand } }
        self.officialByRegistrable = official
    }

    // MARK: Signaux

    private func matchSignals(_ norm: V2NormalizedInput) -> [String: Int] {
        var hits: [String: Int] = [:]
        var texts: [String] = []
        for raw in [norm.deobf, norm.folded, norm.deobfAlt] {
            let text = V2Normalizer.capDigitRuns(raw)
            if !text.isEmpty && !texts.contains(text) { texts.append(text) }
        }
        for compiled in signals {
            var count = 0
            for text in texts {
                let ns = text as NSString
                let full = NSRange(location: 0, length: ns.length)
                for regex in compiled.patterns {
                    var seen = 0
                    regex.enumerateMatches(in: text, range: full) { match, _, stop in
                        guard let match else { return }
                        if seen >= Self.maxMatchesPerSignal { stop.pointee = true; return }
                        seen += 1
                        if match.range.length == 0 { return }
                        if !compiled.unless.isEmpty {
                            let start = max(0, match.range.location - Self.signalWindow)
                            let before = ns.substring(with: NSRange(location: start, length: match.range.location - start))
                            if compiled.unless.contains(where: { V2Rx.test($0, in: before) }) { return }
                        }
                        count += 1
                    }
                }
                if count > 0 { break }
            }
            if count > 0 { hits[compiled.def.id] = count }
        }
        return hits
    }

    // MARK: Marques et URL

    private func official(_ url: V2ExtractedURL) -> V2Rules.Brand? {
        guard let registrable = url.registrableDomain else { return nil }
        if let direct = officialByRegistrable[registrable] { return direct }
        for brand in rules.brands {
            if brand.officialSuffixes?.contains(where: { url.host == $0 || url.host.hasSuffix(".\($0)") }) == true { return brand }
        }
        return nil
    }

    private func brandFlags(_ url: V2ExtractedURL) -> [String] {
        guard let registrable = url.registrableDomain, official(url) == nil else { return [] }
        var flags: [String] = []
        func add(_ flag: String) { if !flags.contains(flag) { flags.append(flag) } }
        let suffixLength = (url.publicSuffix?.utf16.count ?? 0) + 1
        let registrableUnits = Array(registrable.utf16)
        let label = String(decoding: registrableUnits.prefix(max(0, registrableUnits.count - suffixLength)), as: UTF16.self)
        let clean = label.replacingOccurrences(of: "-", with: "")
        let deleet = clean.replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l")
            .replacingOccurrences(of: "3", with: "e").replacingOccurrences(of: "5", with: "s")
        let tokens = label.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        let subClean = url.subdomain.replacingOccurrences(of: "-", with: "")
        let subTokens = url.subdomain.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "." || $0 == "-" }).map(String.init)
        for brand in rules.brands {
            for bl in brand.labels {
                let blLength = bl.utf16.count
                if blLength >= 5 {
                    if clean.contains(bl) || deleet.contains(bl) {
                        add("brand_in_domain_unofficial")
                    } else if abs(deleet.utf16.count - blLength) <= 2 && V2Campaigns.editDistance(deleet, bl) <= (blLength >= 9 ? 2 : 1) {
                        add("brand_lookalike")
                    } else if tokens.contains(where: { $0.utf16.count >= 5 && abs($0.utf16.count - blLength) <= 1 && V2Campaigns.editDistance($0, bl) <= 1 }) {
                        add("brand_lookalike")
                    }
                    if subClean.contains(bl) { add("brand_in_subdomain") }
                } else if tokens.contains(bl) || subTokens.contains(bl) {
                    add("brand_in_domain_unofficial")
                }
            }
            for od in brand.officialDomains where url.subdomain == od || url.subdomain.hasSuffix(".\(od)") || url.subdomain.contains("\(od).") {
                add("brand_in_subdomain")
            }
        }
        return flags
    }

    private static let senderLabel = V2Rx.make(
        "(?:^|\\n)[ \\t>]*(?:de|from|expediteur|expéditeur|sender|reply-to|répondre à|repondre a)[ \\t]*:",
        caseInsensitive: true)
    /// Ligne de destinataire (« À : », « To : »…) : son adresse n'est jamais celle de l'expéditeur.
    private static let recipientLine = V2Rx.make("^[ \\t>]*(?:à|a|to|cc|cci|bcc|pour|destinataires?)[ \\t]*:", caseInsensitive: true)
    private static let emailAddress = V2Rx.make(
        "[\\p{L}\\p{N}._%+\\-]{1,64}@((?:[\\p{L}\\p{N}](?:[\\p{L}\\p{N}\\-]{0,61}[\\p{L}\\p{N}])?\\.)+[\\p{L}]{2,24})",
        caseInsensitive: true)

    /// Domaine enregistrable de l'expéditeur : première adresse qui suit une étiquette « De : » / « From : ».
    /// L'adresse peut être sur la même ligne ou sur une ligne suivante (une capture lue par OCR sépare souvent
    /// l'étiquette de sa valeur). Les adresses de lignes « À : » / « To : » sont ignorées.
    static func senderEmailDomains(in text: String) -> [String] {
        let source = text as NSString
        guard let label = senderLabel.firstMatch(in: text, range: V2Rx.fullRange(source)) else { return [] }
        let start = label.range.location + label.range.length
        let tail = source.substring(with: NSRange(location: start, length: min(source.length - start, 600))) as NSString
        for match in emailAddress.matches(in: tail as String, range: V2Rx.fullRange(tail)) where match.numberOfRanges > 1 {
            let line = tail.substring(with: tail.lineRange(for: match.range))
            if V2Rx.test(recipientLine, in: line) { continue }
            let host = tail.substring(with: match.range(at: 1)).lowercased()
            return [PublicSuffixList.shared?.registrableDomain(of: host) ?? host]
        }
        return []
    }

    private static let urlWeights: [String: Double] = [
        "userinfo_trick": 30, "mixed_script_host": 40, "whole_script_confusable": 35, "punycode": 8, "ip_host": 25, "numeric_host": 25,
        "shortener": 12, "free_hosting": 10, "suspicious_tld": 10, "brand_in_subdomain": 35, "brand_lookalike": 35, "brand_in_domain_unofficial": 30,
        "many_hyphens": 6, "digit_run": 5, "very_long_host": 5, "deep_subdomains": 8, "multiple_encoding": 12, "unusual_port": 8,
        "plain_http": 4, "unknown_suffix": 5,
    ]

    // MARK: Analyse

    /// Analyse locale complète (sans IA), synchrone et sans dépendance au MainActor.
    func analyze(_ input: V2Input) -> V2Output {
        let norm = V2Normalizer.normalize(input.text, extraURLs: input.urls, qrPayloads: input.qrPayloads,
                                          maxLength: rules.limits.maxTextLength, maxUrls: rules.limits.maxUrls)
        return run(input, norm: norm, semantic: nil)
    }

    /// Analyse locale + couche sémantique facultative. Une panne du classifieur est ignorée (avertissement).
    func analyze(_ input: V2Input, semantic classifier: any V2SemanticClassifier) async -> V2Output {
        let norm = V2Normalizer.normalize(input.text, extraURLs: input.urls, qrPayloads: input.qrPayloads,
                                          maxLength: rules.limits.maxTextLength, maxUrls: rules.limits.maxUrls)
        guard !input.text.isEmpty else { return run(input, norm: norm, semantic: nil) }
        var stage = SemanticStage(id: classifier.id, version: classifier.version, outcome: .skipped)
        if input.sources[.semantic] != .unavailable {
            do {
                let labels = try await classifier.classify(String(String(decoding: Array(norm.deobf.utf16.prefix(4000)), as: UTF16.self)))
                // Sortie validée strictement : seules des probabilités bornées sont retenues.
                let top = labels.filter { $0.probability.isFinite }
                    .map { V2SemanticLabel(category: String($0.category.prefix(40)), probability: V2Math.clamp($0.probability, 0, 1)) }
                    .sorted { $0.probability > $1.probability }.first
                stage.outcome = top.map { .label($0) } ?? .none
            } catch {
                stage.outcome = .failed
            }
        }
        return run(input, norm: norm, semantic: stage)
    }

    private struct SemanticStage {
        enum Outcome { case skipped, failed, none, label(V2SemanticLabel) }
        var id: String
        var version: String
        var outcome: Outcome
    }

    private struct MatchedScenario {
        var scenario: V2Rules.Scenario
        var risk: Double
        var families: [String]
        var signals: [String]
    }

    private func run(_ input: V2Input, norm: V2NormalizedInput, semantic: SemanticStage?) -> V2Output {
        let rules = self.rules
        let nowMs = input.now.timeIntervalSince1970 * 1000
        let hits = matchSignals(norm)
        var results: [V2Detector] = []
        var warnings: [String] = ["absence_of_signal_is_not_safety", "urls_not_opened"]
        func warn(_ value: String) { if !warnings.contains(value) { warnings.append(value) } }
        if norm.truncated { warn("input_truncated") }

        // Marques mentionnées et URL
        var brandTexts: [String] = []
        for text in [norm.deobf, norm.folded, norm.deobfAlt] where !text.isEmpty { brandTexts.append(text) }
        let mentioned = brandRegex.filter { entry in brandTexts.contains { V2Rx.test(entry.regex, in: $0) } }.map(\.brand)
        var urlFlags: [[String]] = []
        for u in norm.urls {
            var f = u.flags + brandFlags(u)
            if rules.shorteners.contains(u.registrableDomain ?? u.host) { f.append("shortener") }
            if u.registrableDomain != nil && rules.hostingPlatforms.contains(where: { u.host == $0 || u.host.hasSuffix(".\($0)") }) { f.append("free_hosting") }
            if let suffix = u.publicSuffix, rules.suspiciousTlds.contains(suffix) { f.append("suspicious_tld") }
            urlFlags.append(f)
        }
        let officialMentioned = norm.urls.filter { u in
            guard let b = official(u) else { return false }
            return mentioned.contains { $0.id == b.id }
        }
        let urlMismatch = !mentioned.isEmpty && !norm.urls.isEmpty && officialMentioned.isEmpty
        // Adresse expéditeur d'un email (« De : … »). Seuls les en-têtes d'expéditeur comptent : l'adresse du
        // destinataire (« À : ») ne doit jamais déclencher une alerte.
        let senderDomains = Self.senderEmailDomains(in: input.text)
        let senderMismatch = !mentioned.isEmpty && !senderDomains.isEmpty && !senderDomains.contains { domain in
            guard let brand = officialByRegistrable[domain] else { return false }
            return mentioned.contains { $0.id == brand.id }
        }
        let mismatch = urlMismatch || senderMismatch
        let allOfficial = !norm.urls.isEmpty && norm.urls.allSatisfy {
            official($0) != nil && !$0.flags.contains("userinfo_trick") && !$0.flags.contains("mixed_script_host")
        }

        var pseudo = Set<String>()
        if !norm.urls.isEmpty { pseudo.insert("@url") }
        if !norm.phones.isEmpty { pseudo.insert("@phone_in_text") }
        if norm.urls.contains(where: \.fromQr) { pseudo.insert("@qr") }
        if urlFlags.contains(where: { $0.contains("shortener") }) { pseudo.insert("@shortener_url") }
        if mismatch { pseudo.insert("@brand_url_mismatch") }
        let premiumCallback = norm.phones.contains { V2Normalizer.classifyNumber($0) == "fr_premium" }
        if premiumCallback { pseudo.insert("@premium_callback") }
        func has(_ id: String) -> Bool { hits[id] != nil || pseudo.contains(id) }

        // Couche règles déterministes (scénarios)
        var matchedScenarios: [MatchedScenario] = []
        for sc in rules.scenarios {
            guard sc.requiresAll.allSatisfy({ group in group.contains(where: has) }) else { continue }
            var families: [String] = []
            var used: [String] = []
            func addFamily(_ f: String) { if !families.contains(f) { families.append(f) } }
            for group in sc.requiresAll { for id in group where has(id) { used.append(id); if let f = signalFamilies[id] { addFamily(f) } } }
            var byFamily: [String: Int] = [:]
            for b in sc.boosters {
                let hit = b.signals.filter(has)
                if hit.isEmpty { continue }
                used.append(contentsOf: hit)
                byFamily[b.family] = max(byFamily[b.family] ?? 0, b.weight)
                addFamily(b.family)
            }
            let total = Double(sc.base + byFamily.values.reduce(0, +))
            var uniqueUsed: [String] = []
            for id in used where !uniqueUsed.contains(id) { uniqueUsed.append(id) }
            matchedScenarios.append(MatchedScenario(scenario: sc, risk: V2Math.clamp(total, 0, Double(sc.cap ?? 95)), families: families, signals: uniqueUsed))
        }
        for m in matchedScenarios {
            results.append(V2Detector(
                detectorId: "rules.\(m.scenario.id)", layer: "rules",
                evidence: m.signals.map { V2Evidence(kind: "signal", ref: $0, note: nil) },
                riskContribution: m.risk,
                confidence: V2Math.jsRound(V2Math.clamp(0.45 + 0.07 * Double(m.families.count), 0.45, 0.8) * (0.7 + 0.3 * norm.quality) * 100) / 100,
                source: "rules-v\(rules.rulesVersion)", validUntil: nil,
                evidenceGroup: "text:\(m.scenario.category)", category: m.scenario.category, strong: false, correlationOnly: nil))
        }
        let matchedCategories = Set(matchedScenarios.map(\.scenario.category))
        let textMatched = !matchedScenarios.isEmpty

        // Obfuscation
        do {
            var evidence: [V2Evidence] = []
            var c = 0.0
            if (norm.flags["invisibleCharsInWords"] ?? 0) > 0 { c += 12; evidence.append(V2Evidence(kind: "obfuscation", ref: "invisible_chars_in_words", note: nil)) }
            if (norm.flags["mixedScriptWords"] ?? 0) > 0 { c += 18; evidence.append(V2Evidence(kind: "obfuscation", ref: "mixed_script_words", note: nil)) }
            if (norm.flags["leetWords"] ?? 0) + (norm.flags["separatedLetterRuns"] ?? 0) >= 2 { c += 8; evidence.append(V2Evidence(kind: "obfuscation", ref: "character_substitution", note: nil)) }
            if c > 0 {
                results.append(V2Detector(detectorId: "normalization.obfuscation", layer: "obfuscation", evidence: evidence,
                                          riskContribution: min(c, Double(rules.fusion.obfuscationCap)), confidence: 0.55, source: "normalization",
                                          validUntil: nil, evidenceGroup: "obfuscation", category: "obfuscation", strong: false, correlationOnly: nil))
            }
        }

        // Réputation des domaines et URL
        var requested: [V2SourceName] = []
        func request(_ s: V2SourceName) { if !requested.contains(s) { requested.append(s) } }
        for (index, u) in norm.urls.enumerated() {
            if u.registrableDomain != nil || u.isIp { request(.urlIntel) }
            let flags = urlFlags[index]
            let group = "url:\(u.registrableDomain ?? u.host)"
            let isOfficial = official(u) != nil
            var ev: [V2Evidence] = []
            var keep = 1.0
            var seenFlags = Set<String>()
            for f in flags where seenFlags.insert(f).inserted {
                guard let weight = Self.urlWeights[f] else { continue }
                if isOfficial && f != "userinfo_trick" && f != "mixed_script_host" { continue }
                ev.append(V2Evidence(kind: "url_structure", ref: f, note: u.registrableDomain ?? u.host))
                keep *= 1 - weight / 100
            }
            let structural = V2Math.jsRound((1 - keep) * 100)
            if structural > 0 {
                results.append(V2Detector(detectorId: "url.structure", layer: "url_reputation", evidence: ev,
                                          riskContribution: min(structural, Double(rules.fusion.structuralUrlCap)), confidence: 0.65, source: "structure",
                                          validUntil: nil, evidenceGroup: group, category: "malicious_url", strong: false, correlationOnly: nil))
            }
            let intel = u.registrableDomain.flatMap { input.intel.domains[$0] } ?? input.intel.domains[u.host]
            if let intel {
                let valid = intel.licenseOk && V2Math.parseISO(intel.expiresAt) > nowMs && input.sources[.urlIntel] != .unavailable
                if !valid {
                    results.append(V2Detector(detectorId: "url.intel", layer: "url_reputation",
                                              evidence: [V2Evidence(kind: "intel_ignored", ref: intel.licenseOk ? "expired_or_source_unavailable" : "license_not_validated", note: u.registrableDomain ?? u.host)],
                                              riskContribution: 0, confidence: 0, source: intel.source, validUntil: intel.expiresAt, evidenceGroup: group,
                                              category: "malicious_url", strong: false, correlationOnly: nil))
                } else {
                    let verified = intel.verified
                    results.append(V2Detector(detectorId: "url.intel", layer: "url_reputation",
                                              evidence: [V2Evidence(kind: "threat_intel", ref: u.registrableDomain ?? u.host, note: verified ? "verified" : "unverified")],
                                              riskContribution: verified ? V2Math.clamp(intel.confidence, 0, 98) : min(intel.confidence * 0.4, 30),
                                              confidence: verified ? 0.95 : 0.4, source: intel.source, validUntil: intel.expiresAt, evidenceGroup: group,
                                              category: "malicious_url", strong: verified, correlationOnly: nil))
                }
            }
        }

        // Réputation des numéros
        var phoneTargets: [String] = []
        for p in norm.phones where !phoneTargets.contains(p) { phoneTargets.append(p) }
        if let sender = input.senderNumber, V2Normalizer.isE164(sender), !phoneTargets.contains(sender) { phoneTargets.append(sender) }
        if !phoneTargets.isEmpty { request(.phoneReputation) }
        var anyPhoneUnknown = false
        var disputed = false
        for phone in phoneTargets {
            let group = "phone:\(phone)"
            guard let intel = input.intel.phones[phone], intel.status != "unknown" else { anyPhoneUnknown = true; continue }
            func ignored(_ kind: String) {
                results.append(V2Detector(detectorId: "phone.reputation", layer: "phone_reputation", evidence: [V2Evidence(kind: kind, ref: phone, note: nil)],
                                          riskContribution: 0, confidence: 0, source: intel.source, validUntil: intel.expiresAt, evidenceGroup: group,
                                          category: "reported_number", strong: false, correlationOnly: nil))
            }
            if intel.status == "disputed" { disputed = true; ignored("phone_disputed"); continue }
            if intel.status == "expired" || (intel.expiresAt != nil && V2Math.parseISO(intel.expiresAt) <= nowMs) { ignored("phone_expired"); continue }
            if input.sources[.phoneReputation] == .unavailable { ignored("phone_source_unavailable"); continue }
            let row: (c: Double, conf: Double, strong: Bool)
            switch intel.status {
            case "verified_threat": row = (0, 0.95, true)
            case "suspicious": row = (35, 0.5, false)
            case "reported": row = (12, 0.35, false)
            default: continue
            }
            results.append(V2Detector(detectorId: "phone.reputation", layer: "phone_reputation",
                                      evidence: [V2Evidence(kind: "phone_reputation", ref: phone, note: intel.status)],
                                      riskContribution: intel.status == "verified_threat" ? V2Math.clamp(intel.confidence, 60, 98) : row.c,
                                      confidence: row.conf, source: intel.source, validUntil: intel.expiresAt, evidenceGroup: group,
                                      category: "reported_number", strong: row.strong, correlationOnly: nil))
        }
        if anyPhoneUnknown { warn("unknown_phone_is_not_safe") }
        if input.senderNumber != nil { warn("caller_id_can_be_spoofed") }

        // Analyse contextuelle
        let senderKind = V2Normalizer.classifyNumber(input.senderNumber)
        for rule in rules.contextRules {
            let w = rule.when
            guard let categories = w.categoriesAny, categories.contains(where: matchedCategories.contains) else { continue }
            if let channels = w.channelAny, !(input.channel.map(channels.contains) ?? false) { continue }
            if let kinds = w.senderKindAny, !kinds.contains(senderKind) { continue }
            if let notCountry = w.senderCountryNot, input.senderNumber == nil || input.senderNumber!.hasPrefix(notCountry) { continue }
            if let known = w.contactKnown, input.contactKnown != known { continue }
            if w.qrPresent == true, !pseudo.contains("@qr") { continue }
            if w.brandUrlMismatch == true, !mismatch { continue }
            if w.premiumCallback == true, !premiumCallback { continue }
            results.append(V2Detector(detectorId: "context.\(rule.id)", layer: "context", evidence: [V2Evidence(kind: "context", ref: rule.id, note: rule.note)],
                                      riskContribution: Double(rule.add), confidence: 0.6, source: "context", validUntil: nil, evidenceGroup: "ctx:\(rule.id)",
                                      category: nil, strong: false, correlationOnly: nil))
        }

        // Analyse comportementale
        if textMatched, input.repeatedAttempts != nil || input.contactedUnderPressure != nil {
            var c = 0.0
            var ev: [V2Evidence] = []
            if (input.repeatedAttempts ?? 0) >= 3 { c += 10; ev.append(V2Evidence(kind: "behavior", ref: "repeated_attempts", note: nil)) }
            if input.contactedUnderPressure == true { c += 5; ev.append(V2Evidence(kind: "behavior", ref: "contacted_under_pressure", note: nil)) }
            if c > 0 {
                results.append(V2Detector(detectorId: "behavior.interaction", layer: "behavior", evidence: ev, riskContribution: c, confidence: 0.5, source: "behavior",
                                          validUntil: nil, evidenceGroup: "behavior", category: nil, strong: false, correlationOnly: nil))
            }
        }

        // Corrélation de campagnes (indice, jamais preuve)
        if !input.intel.campaigns.isEmpty {
            request(.campaigns)
            let sketch = V2Campaigns.textSketch(norm.deobf)
            let domains = Set(norm.urls.compactMap(\.registrableDomain))
            for c in input.intel.campaigns {
                var reasons: [String] = []
                if c.domains.contains(where: domains.contains) { reasons.append("shared_domain") }
                if c.phones.contains(where: phoneTargets.contains) { reasons.append("shared_phone") }
                if !c.fingerprints.isEmpty && V2Campaigns.sketchSimilarity(sketch, c.fingerprints) >= 0.4 { reasons.append("similar_wording") }
                if reasons.isEmpty || input.sources[.campaigns] == .unavailable { continue }
                results.append(V2Detector(detectorId: "campaign.correlation", layer: "campaign",
                                          evidence: reasons.map { V2Evidence(kind: "campaign_hint", ref: $0, note: c.campaignId) },
                                          riskContribution: min(Double(rules.fusion.campaignMaxContribution), Double(4 + 4 * reasons.count)), confidence: 0.4,
                                          source: "campaign-index", validUntil: nil, evidenceGroup: "campaign:\(c.campaignId)", category: "campaign_correlation",
                                          strong: false, correlationOnly: true))
            }
        }

        // Analyse sémantique optionnelle : ne peut qu'ajouter du risque.
        if let semantic {
            request(.semantic)
            switch semantic.outcome {
            case .failed: warn("semantic_layer_failed")
            case .label(let top) where top.probability > 0.5:
                let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
                let ref = String(top.category.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
                let maxContribution = Double(rules.fusion.semanticMaxContribution)
                results.append(V2Detector(detectorId: "semantic.\(semantic.id)", layer: "semantic", evidence: [V2Evidence(kind: "semantic_label", ref: ref, note: nil)],
                                          riskContribution: V2Math.clamp(V2Math.jsRound(top.probability * maxContribution), 0, maxContribution), confidence: 0.4,
                                          source: "\(semantic.id)@\(semantic.version)", validUntil: nil, evidenceGroup: "semantic", category: "semantic",
                                          strong: false, correlationOnly: nil))
            default: break
            }
        }
        if matchedCategories.contains("manipulation_attempt") { warn("manipulation_attempt_detected") }

        // Indices de légitimité (amortissement des seuls indices circonstanciels)
        var legit = 0.0
        var legitEv: [V2Evidence] = []
        if allOfficial { legit += 0.5; legitEv.append(V2Evidence(kind: "legitimacy_hint", ref: "official_domain_only", note: nil)) }
        if input.contactKnown == true { legit += 0.5; legitEv.append(V2Evidence(kind: "legitimacy_hint", ref: "known_contact", note: nil)) }
        if has("safety_notice") { legit += 0.3; legitEv.append(V2Evidence(kind: "legitimacy_hint", ref: "safety_notice", note: nil)) }
        legit = min(1, legit)
        if !legitEv.isEmpty {
            results.append(V2Detector(detectorId: "legitimacy.hints", layer: "context", evidence: legitEv, riskContribution: 0, confidence: 0.3, source: "context",
                                      validUntil: nil, evidenceGroup: "legitimacy", category: nil, strong: false, correlationOnly: nil))
        }

        // Fusion
        var sourceStatus: [V2SourceName: V2SourceStatus] = [:]
        for s in requested { sourceStatus[s] = input.sources[s] ?? .notConfigured }
        let degradedSources = requested.filter { $0 != .semantic && sourceStatus[$0] != .available }
        func eff(_ r: V2Detector) -> Double { r.riskContribution * (0.5 + 0.5 * r.confidence) }
        var bestOrder: [String] = []
        var best: [String: V2Detector] = [:]
        for r in results where r.riskContribution > 0 {
            if let cur = best[r.evidenceGroup] {
                if (r.strong && !cur.strong) || (r.strong == cur.strong && eff(r) > eff(cur)) { best[r.evidenceGroup] = r }
            } else {
                best[r.evidenceGroup] = r
                bestOrder.append(r.evidenceGroup)
            }
        }
        let bestValues = bestOrder.compactMap { best[$0] }
        var strongVals: [Double] = [], textVals: [Double] = [], circVals: [Double] = []
        for r in bestValues {
            let v = eff(r)
            if r.strong { strongVals.append(v) }
            else if r.layer == "rules" { textVals.append(v) }
            else { circVals.append(v * (1 - (Double(rules.fusion.legitimacyDampingPct) / 100) * legit)) }
        }
        // Les indices circonstanciels cumulés sont plafonnés : de multiples signaux faibles ne valent pas une preuve.
        let circ = min(Double(rules.fusion.weakCap), V2Math.noisyOr(circVals))
        let riskScore = Int(V2Math.jsRound(V2Math.noisyOr(strongVals + textVals + [circ])))

        let strongResults = bestValues.filter { $0.strong && $0.correlationOnly != true }
        let strongTop = strongResults.reduce(0.0) { max($0, $1.riskContribution) }
        var evidenceSources: [V2SourceName] = []
        for r in strongResults {
            let s: V2SourceName = r.layer == "phone_reputation" ? .phoneReputation : .urlIntel
            if !evidenceSources.contains(s) { evidenceSources.append(s) }
        }
        let strongSourcesOk = !strongResults.isEmpty && evidenceSources.allSatisfy { sourceStatus[$0] == .available }

        // Confiance dans les données (distincte du risque)
        var factors: [String] = []
        var confidence = 0.35
        var families = Set<String>()
        for m in matchedScenarios { families.formUnion(m.families) }
        if !strongResults.isEmpty { confidence += 0.3; factors.append("strong_verified_evidence") }
        if !families.isEmpty { confidence += 0.05 * Double(min(4, families.count)); factors.append("text_signal_families:\(families.count)") }
        let layersAgreeing = Set(bestValues.filter { $0.riskContribution >= 15 }.map(\.layer))
        if layersAgreeing.count >= 2 { confidence += 0.1; factors.append("independent_layers_agree") }
        confidence *= 0.6 + 0.4 * norm.quality
        if norm.quality < 0.8 { factors.append("noisy_input") }
        if input.ocr == true { confidence -= 0.05; factors.append("ocr_input") }
        for s in degradedSources {
            confidence -= sourceStatus[s] == .stale ? 0.05 : 0.12
            factors.append("source_\(sourceStatus[s]?.rawValue ?? "not_configured"):\(s.rawValue)")
        }
        if norm.truncated { confidence -= 0.1; factors.append("input_truncated") }
        if riskScore == 0 && strongResults.isEmpty { confidence = min(confidence, 0.45); factors.append("no_signal_is_not_verification") }
        confidence = V2Math.jsRound(V2Math.clamp(confidence, 0.05, 0.99) * 100) / 100
        if !degradedSources.isEmpty { warn("sources_degraded") }

        // Décision (seuils distincts)
        let t = rules.thresholds
        var reasons: [String] = []
        let identifyCall = riskScore >= t.identifyCall && !phoneTargets.isEmpty
        let autoBlockEligible = riskScore >= t.autoBlock && confidence * 100 >= Double(t.autoBlockMinConfidencePct)
            && strongTop >= Double(t.autoBlockMinStrongContribution) && strongSourcesOk && !disputed
        if riskScore >= t.autoBlock && !autoBlockEligible {
            reasons.append(strongResults.isEmpty ? "auto_block_requires_strong_verified_evidence"
                           : disputed ? "auto_block_blocked_by_dispute"
                           : !strongSourcesOk ? "auto_block_source_unavailable" : "auto_block_confidence_too_low")
        }
        if riskScore >= t.identifyCall && !identifyCall { reasons.append("identify_call_requires_phone_number") }
        if !degradedSources.isEmpty { reasons.append("decision_made_with_degraded_sources") }
        let recommended = autoBlockEligible ? "auto_block_eligible" : identifyCall ? "identify_call"
            : riskScore >= t.verify ? "verify" : riskScore >= t.warn ? "warn" : "none"
        let decision = V2Decision(warn: riskScore >= t.warn, recommendVerification: riskScore >= t.verify, identifyCall: identifyCall,
                                  autoBlockEligible: autoBlockEligible, recommended: recommended, reasons: reasons)

        var catOrder: [String] = []
        var catScores: [String: Int] = [:]
        for r in bestValues {
            guard let category = r.category, category != "obfuscation" else { continue }
            if catScores[category] == nil { catOrder.append(category) }
            catScores[category] = max(catScores[category] ?? 0, Int(V2Math.jsRound(eff(r))))
        }
        let categories = catOrder.map { V2CategoryScore(category: $0, score: catScores[$0] ?? 0) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.category < $1.category }

        let riskLevel = riskScore < 10 ? "none_detected" : riskScore < t.warn ? "low" : riskScore < t.identifyCall ? "medium" : riskScore < t.autoBlock ? "high" : "critical"
        let urlInfos = norm.urls.enumerated().map { index, u -> V2URLInfo in
            var unique: [String] = []
            for f in urlFlags[index] where !unique.contains(f) { unique.append(f) }
            return V2URLInfo(registrableDomain: u.registrableDomain, host: u.host, flags: unique)
        }
        return V2Output(engineVersion: V2.engineVersion, rulesVersion: rules.rulesVersion, riskScore: riskScore, riskLevel: riskLevel,
                        confidence: confidence, confidenceFactors: factors, requestedSources: requested, sourceStatus: sourceStatus,
                        sourcesDegraded: !degradedSources.isEmpty, decision: decision, categories: categories, detectors: results,
                        normalizationFlags: norm.flags, urls: urlInfos, phones: norm.phones, truncated: norm.truncated, warnings: warnings.sorted())
    }
}
