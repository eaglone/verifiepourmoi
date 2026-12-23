import Foundation
import Testing
@testable import VerifiePourMoi

/// Parité Swift / serveur : les 294 cas communs et les 12 cas de comportement sont rejoués avec le moteur Swift,
/// puis comparés aux résultats du moteur de référence TypeScript (`golden.json`, généré avec `rules-v2.json`
/// et `now = 2026-12-23T12:00:00Z`).
struct V2ParityTests {
    private final class BundleToken {}

    static func testData(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"))
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    static func loadEngine() throws -> V2Engine {
        let url = try #require(Bundle.main.url(forResource: "rules-v2", withExtension: "json"))
        return V2Engine(rules: try V2RulesValidator.decode(Data(contentsOf: url)))
    }

    static let fixedNow = Date(timeIntervalSince1970: 1_798_027_200) // 2026-12-23T12:00:00Z

    static func input(from c: [String: Any]) -> V2Input {
        var input = V2Input(text: c["text"] as? String ?? "", channel: c["channel"] as? String, senderNumber: c["senderNumber"] as? String)
        input.qrPayloads = c["qrPayloads"] as? [String] ?? []
        input.urls = c["urls"] as? [String] ?? []
        if let context = c["context"] as? [String: Any] {
            input.contactKnown = context["contactKnown"] as? Bool
            input.unsolicited = context["unsolicited"] as? Bool
            input.ocr = context["ocr"] as? Bool
        }
        input.now = fixedNow
        return input
    }

    @Test func rulesDocumentIsValid() throws {
        let engine = try Self.loadEngine()
        #expect(engine.rules.rulesVersion == "2.0.0")
        #expect(engine.rules.signals.count == 51)
        #expect(engine.rules.scenarios.count == 22)
    }

    // MARK: Expéditeur d'un email (hors jeu de parité : logique propre à cette app)

    private static let primeVideoBody = """
    Objet: Votre formule — renouvellement
    À: ROMAIN BAUDU bauduromain@me.com
    prime video
    Votre abonnement est confirmé ! Merci ! Votre abonnement Prime Video est maintenant actif.
    Gérer mon abonnement
    Bonjour, votre formule annuelle est reconduite. 74,90 EUR
    """

    @Test func fakeSubscriptionEmailFromForeignSenderIsFlagged() throws {
        let engine = try Self.loadEngine()
        let out = engine.analyze(V2Input(text: "De: Accueil Membres welcome@creatorland.com\n" + Self.primeVideoBody, channel: "email"))
        #expect(out.decision.warn)
        #expect(out.detectors.contains { $0.detectorId == "rules.subscription_renewal_lure" })
    }

    /// Une capture lue par OCR sépare souvent les étiquettes (« De : ») de leurs valeurs.
    @Test func senderIsFoundWhenOcrSplitsHeaderLabelsFromValues() throws {
        let engine = try Self.loadEngine()
        let header = "De:\nObjet:\nDate:\nÀ:\nAccueil Membres welcome@creatorland.com\nVotre formule — renouvellement\n23 décembre 2026\nROMAIN BAUDU bauduromain@me.com\n"
        #expect(V2Engine.senderEmailDomains(in: header) == ["creatorland.com"])
        let out = engine.analyze(V2Input(text: header + Self.primeVideoBody, channel: "email"))
        #expect(out.riskScore >= Int(engine.rules.thresholds.verify))
    }

    @Test func subscriptionEmailFromOfficialSenderIsNotFlagged() throws {
        let engine = try Self.loadEngine()
        let out = engine.analyze(V2Input(text: "De: Prime Video no-reply@primevideo.com\n" + Self.primeVideoBody, channel: "email"))
        #expect(!out.detectors.contains { $0.detectorId == "rules.subscription_renewal_lure" })
    }

    @Test func recipientAddressAloneNeverTriggersSenderMismatch() throws {
        let engine = try Self.loadEngine()
        let out = engine.analyze(V2Input(text: "À: toto@gmail.com\n" + Self.primeVideoBody, channel: "email"))
        #expect(!out.detectors.contains { $0.detectorId == "rules.subscription_renewal_lure" })
    }

    @Test func commonCasesMatchTheReferenceEngine() throws {
        let engine = try Self.loadEngine()
        let cases = try #require(try Self.testData("test-cases")["cases"] as? [[String: Any]])
        let golden = try #require(try Self.testData("golden")["cases"] as? [String: [String: Any]])
        #expect(cases.count == 294)
        var mismatches: [String] = []
        for c in cases {
            let id = c["id"] as? String ?? "?"
            guard let expected = golden[id] else { mismatches.append("\(id): absent du golden"); continue }
            let out = engine.analyze(Self.input(from: c))
            var diffs: [String] = []
            func check<T: Equatable>(_ name: String, _ actual: T, _ reference: Any?) {
                if let reference = reference as? T, reference == actual { return }
                diffs.append("\(name)=\(actual) (réf. \(reference.map { "\($0)" } ?? "nil"))")
            }
            check("riskScore", out.riskScore, expected["riskScore"])
            check("riskLevel", out.riskLevel, expected["riskLevel"])
            check("recommended", out.decision.recommended, expected["recommended"])
            check("warn", out.decision.warn, expected["warn"])
            check("verify", out.decision.recommendVerification, expected["verify"])
            check("identifyCall", out.decision.identifyCall, expected["identifyCall"])
            check("autoBlock", out.decision.autoBlockEligible, expected["autoBlock"])
            check("confidence", out.confidence, expected["confidence"])
            check("detectors", out.detectors.map(\.detectorId).sorted(), expected["detectors"])
            check("warnings", out.warnings, expected["warnings"])
            check("phones", out.phones, expected["phones"])
            let refURLs = (expected["urls"] as? [[String: Any]] ?? []).map { item -> String in
                let domain = item["registrableDomain"] as? String ?? "nil"   // JSON null → « nil »
                return "\(item["host"] ?? "")|\(domain)"
            }
            check("urls", out.urls.map { "\($0.host)|\($0.registrableDomain ?? "nil")" }, refURLs)
            let refURLFlags = (expected["urls"] as? [[String: Any]] ?? []).map { Set($0["flags"] as? [String] ?? []).sorted() }
            check("urlFlags", out.urls.map { Set($0.flags).sorted() }, refURLFlags)
            let refFlags = (expected["flags"] as? [String: Int]) ?? [:]
            check("normalizationFlags", out.normalizationFlags, refFlags)
            if !diffs.isEmpty { mismatches.append("\(id): " + diffs.joined(separator: "; ")) }
        }
        let report = "\(mismatches.count)/294 différences\n" + mismatches.prefix(40).joined(separator: "\n")
        #expect(mismatches.isEmpty, Comment(rawValue: report))
    }

    @Test func behaviorCasesMatchTheReferenceEngine() throws {
        let engine = try Self.loadEngine()
        let cases = try #require(try Self.testData("test-cases")["engineBehaviorCases"] as? [[String: Any]])
        let golden = try #require(try Self.testData("golden")["behavior"] as? [String: [String: Any]])
        var mismatches: [String] = []
        for c in cases {
            let id = c["id"] as? String ?? "?"
            guard let raw = c["input"] as? [String: Any], let expected = golden[id] else { mismatches.append("\(id): données absentes"); continue }
            var input = Self.input(from: raw)
            if let now = raw["now"] as? String { input.now = Date(timeIntervalSince1970: V2Math.parseISO(now) / 1000) }
            if let behavior = raw["behavior"] as? [String: Any] {
                input.repeatedAttempts = behavior["repeatedAttempts"] as? Int
                input.contactedUnderPressure = behavior["contactedUnderPressure"] as? Bool
            }
            if let sources = raw["sources"] as? [String: String] {
                for (key, value) in sources { if let n = V2SourceName(rawValue: key), let s = V2SourceStatus(rawValue: value) { input.sources[n] = s } }
            }
            if let intel = raw["intel"] as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: intel),
               let decoded = try? JSONDecoder().decode(V2IntelSnapshot.self, from: data) { input.intel = decoded }
            let out = engine.analyze(input)
            var diffs: [String] = []
            if out.riskScore != expected["riskScore"] as? Int { diffs.append("riskScore \(out.riskScore) vs \(expected["riskScore"] ?? "nil")") }
            if out.decision.autoBlockEligible != expected["autoBlock"] as? Bool { diffs.append("autoBlock") }
            if out.decision.recommended != expected["recommended"] as? String { diffs.append("recommended \(out.decision.recommended)") }
            if out.sourcesDegraded != expected["degraded"] as? Bool { diffs.append("degraded") }
            if out.confidence != expected["confidence"] as? Double { diffs.append("confidence \(out.confidence) vs \(expected["confidence"] ?? "nil")") }
            if out.decision.reasons != expected["reasons"] as? [String] { diffs.append("reasons \(out.decision.reasons)") }
            // Attentes déclarées par le corpus lui-même.
            if let exp = expected["expected"] as? [String: Any] {
                if let v = exp["autoBlockEligible"] as? Bool, out.decision.autoBlockEligible != v { diffs.append("attendu autoBlockEligible=\(v)") }
                if let v = exp["riskMin"] as? Int, out.riskScore < v { diffs.append("attendu riskMin=\(v)") }
                if let v = exp["sourcesDegraded"] as? Bool, out.sourcesDegraded != v { diffs.append("attendu sourcesDegraded=\(v)") }
            }
            if !diffs.isEmpty { mismatches.append("\(id): " + diffs.joined(separator: "; ")) }
        }
        #expect(mismatches.isEmpty, Comment(rawValue: mismatches.joined(separator: "\n")))
    }
}
