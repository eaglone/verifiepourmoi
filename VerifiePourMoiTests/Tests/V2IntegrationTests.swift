import CryptoKit
import Foundation
import Testing
@testable import VerifiePourMoi

// MARK: - Aides

private enum V2Fixtures {
    static func bundledRulesData() throws -> Data {
        let url = try #require(Bundle.main.url(forResource: "rules-v2", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    /// Document signé `{version, checksum, signature, payload}` avec la version demandée.
    static func signedDocument(version: String, key: Curve25519.Signing.PrivateKey, tamper: (inout [String: JSONValue]) -> Void = { _ in }) throws -> Data {
        var rules = try #require(try CanonicalJSON.parse(bundledRulesData()).objectValue)
        rules["rulesVersion"] = .string(version)
        tamper(&rules)
        let payload = JSONValue.object(rules)
        let canonical = CanonicalJSON.canonicalData(payload)
        let signature = try key.signature(for: canonical)
        let document = JSONValue.object([
            "version": .string(version), "checksum": .string(Hashing.sha256Hex(canonical)),
            "signature": .string(signature.base64EncodedString()), "payload": payload,
        ])
        return CanonicalJSON.canonicalData(document)
    }

    static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "v2-\(UUID().uuidString).json")
    }

    static func output(score: Int, level: String, warn: Bool, confidence: Double = 0.5, recommended: String = "none") -> V2Output {
        V2Output(engineVersion: "t", rulesVersion: "2.0.0", riskScore: score, riskLevel: level, confidence: confidence, confidenceFactors: [],
                 requestedSources: [], sourceStatus: [:], sourcesDegraded: false,
                 decision: V2Decision(warn: warn, recommendVerification: false, identifyCall: false, autoBlockEligible: false, recommended: recommended, reasons: []),
                 categories: [], detectors: [], normalizationFlags: [:], urls: [], phones: [], truncated: false, warnings: [])
    }
}

// MARK: - Fusion local / serveur

struct V2MergeTests {
    @Test func aReassuringRemoteResultNeverLowersAWorryingLocalOne() {
        let local = V2Fixtures.output(score: 82, level: "critical", warn: true, confidence: 0.7, recommended: "verify")
        let remote = V2Fixtures.output(score: 0, level: "none_detected", warn: false, confidence: 0.9)
        let merged = V2Merge.merge(local: local, remote: remote)
        #expect(merged.riskScore == 82)
        #expect(merged.riskLevel == "critical")
        #expect(merged.decision.warn)
        #expect(merged.decision.recommended == "verify")
    }

    @Test func disagreementLowersConfidenceAndAgreementConfirmsIt() {
        let warns = V2Fixtures.output(score: 70, level: "high", warn: true, confidence: 0.6)
        let quiet = V2Fixtures.output(score: 5, level: "none_detected", warn: false, confidence: 0.4)
        let disagree = V2Merge.merge(local: warns, remote: quiet)
        #expect(disagree.confidence == 0.4)
        #expect(disagree.confidenceFactors.contains("local_remote_disagree"))
        let agree = V2Merge.merge(local: warns, remote: V2Fixtures.output(score: 90, level: "critical", warn: true, confidence: 0.8))
        #expect(agree.confidence == 0.8)
        #expect(agree.riskScore == 90)
        #expect(agree.confidenceFactors.contains("remote_agrees"))
    }

    @Test func remoteUnavailableKeepsTheLocalResultAndSaysSo() {
        let local = V2Fixtures.output(score: 60, level: "high", warn: true)
        let result = V2Merge.markRemoteUnavailable(local)
        #expect(result.riskScore == 60)
        #expect(result.confidenceFactors.contains("remote_unavailable"))
    }

    @Test func hostileOrIncoherentServerResponsesAreRejected() throws {
        let valid = """
        {"engineVersion":"2.0.0-dev","rulesVersion":"2.0.0","riskScore":94,"riskLevel":"critical","confidence":{"value":0.55,"factors":[]},
         "sourceAvailability":{"requested":["phone_reputation"],"status":{"phone_reputation":"available"},"degraded":false},
         "decision":{"warn":true,"recommendVerification":true,"identifyCall":true,"autoBlockEligible":false,"recommended":"identify_call","reasons":[]},
         "categories":[],"detectors":[],"warnings":[]}
        """
        let ok = try JSONDecoder().decode(V2RemoteResponse.self, from: Data(valid.utf8))
        #expect(ok.validatedOutput()?.riskScore == 94)
        let outOfRange = valid.replacingOccurrences(of: "\"riskScore\":94", with: "\"riskScore\":940")
        #expect(try JSONDecoder().decode(V2RemoteResponse.self, from: Data(outOfRange.utf8)).validatedOutput() == nil)
        let badLevel = valid.replacingOccurrences(of: "\"critical\"", with: "\"safe\"")
        #expect(try JSONDecoder().decode(V2RemoteResponse.self, from: Data(badLevel.utf8)).validatedOutput() == nil)
        let badConfidence = valid.replacingOccurrences(of: "\"value\":0.55", with: "\"value\":7")
        #expect(try JSONDecoder().decode(V2RemoteResponse.self, from: Data(badConfidence.utf8)).validatedOutput() == nil)
    }
}

// MARK: - Requête distante

struct V2RemoteClientTests {
    @Test func requestContainsOnlyTheFieldsOfTheContract() throws {
        var input = V2Input(text: "Bonjour", channel: "sms", senderNumber: "+33612345678")
        input.urls = ["http://a.example"]
        input.qrPayloads = ["http://b.example"]
        input.contactKnown = false
        input.ocr = true
        let body = try #require(URLSessionV2RemoteClient.requestBody(for: input))
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(object.keys) == ["consent", "text", "channel", "senderNumber", "urls", "qrPayloads", "context"])
        #expect(object["consent"] as? Bool == true)
        #expect(Set((object["context"] as? [String: Any] ?? [:]).keys) == ["contactKnown", "ocr"])
    }

    @Test func invalidValuesAreNotSent() throws {
        var input = V2Input(text: String(repeating: "a", count: 20_000), channel: "nope", senderNumber: "0612345678")
        input.urls = (0..<30).map { "http://x\($0).example" } + [String(repeating: "u", count: 3000)]
        let body = try #require(URLSessionV2RemoteClient.requestBody(for: input))
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((object["text"] as? String)?.utf16.count == 10_000)
        #expect(object["channel"] == nil)
        #expect(object["senderNumber"] == nil)
        #expect((object["urls"] as? [String])?.count == 10)
    }

    @Test func withoutConsentNothingIsSent() async {
        let client = URLSessionV2RemoteClient(baseURL: URL(string: "https://example.invalid"), hasConsent: { false })
        guard case .notRequested = await client.analyze(V2Input(text: "x")) else {
            Issue.record("Sans consentement, aucune requête ne doit partir")
            return
        }
    }
}

// MARK: - Règles signées

struct V2RulesStoreTests {
    private func store(key: Curve25519.Signing.PrivateKey, url: URL = V2Fixtures.temporaryURL()) -> V2RulesStore {
        V2RulesStore(storageURL: url, publicKey: key.publicKey, bundledData: { try? V2Fixtures.bundledRulesData() })
    }

    @Test func aValidNewerDocumentIsInstalledAndUsed() throws {
        let key = Curve25519.Signing.PrivateKey()
        let store = store(key: key)
        #expect(store.current()?.fromUpdate == false)
        let installed = try store.install(documentData: V2Fixtures.signedDocument(version: "2.0.1", key: key))
        #expect(installed.rulesVersion == "2.0.1")
        #expect(store.current()?.rules.rulesVersion == "2.0.1")
        #expect(store.current()?.fromUpdate == true)
        store.removeInstalledUpdate()
        #expect(store.current()?.fromUpdate == false)
    }

    @Test func aWrongKeyIsRejectedAndTheLastValidVersionIsKept() throws {
        let key = Curve25519.Signing.PrivateKey()
        let store = store(key: key)
        try store.install(documentData: V2Fixtures.signedDocument(version: "2.0.1", key: key))
        let attacker = Curve25519.Signing.PrivateKey()
        #expect(throws: V2RulesInstallError.badSignature) {
            try store.install(documentData: V2Fixtures.signedDocument(version: "2.0.2", key: attacker))
        }
        #expect(store.current()?.rules.rulesVersion == "2.0.1")
        store.removeInstalledUpdate()
    }

    @Test func tamperedChecksumOrPayloadIsRejected() throws {
        let key = Curve25519.Signing.PrivateKey()
        let store = store(key: key)
        var document = try #require(try CanonicalJSON.parse(V2Fixtures.signedDocument(version: "2.0.3", key: key)).objectValue)
        document["checksum"] = .string(String(repeating: "0", count: 64))
        #expect(throws: V2RulesInstallError.checksumMismatch) { try store.install(documentData: CanonicalJSON.canonicalData(.object(document))) }

        var altered = try #require(try CanonicalJSON.parse(V2Fixtures.signedDocument(version: "2.0.3", key: key)).objectValue)
        var payload = try #require(altered["payload"]?.objectValue)
        payload["description"] = .string("modifié après signature")
        altered["payload"] = .object(payload)
        #expect(throws: V2RulesInstallError.self) { try store.install(documentData: CanonicalJSON.canonicalData(.object(altered))) }
    }

    @Test func olderOrEqualVersionsAreRefused() throws {
        let key = Curve25519.Signing.PrivateKey()
        let store = store(key: key)
        #expect(throws: V2RulesInstallError.notNewer) { try store.install(documentData: V2Fixtures.signedDocument(version: "2.0.0", key: key)) }
        #expect(throws: V2RulesInstallError.notNewer) { try store.install(documentData: V2Fixtures.signedDocument(version: "1.9.9", key: key)) }
    }

    @Test func unknownFieldsAndMismatchedVersionsAreRefused() throws {
        let key = Curve25519.Signing.PrivateKey()
        let store = store(key: key)
        let extra = try V2Fixtures.signedDocument(version: "2.0.4", key: key) { $0["injected"] = .string("x") }
        #expect(throws: V2RulesInstallError.self) { try store.install(documentData: extra) }
        var document = try #require(try CanonicalJSON.parse(V2Fixtures.signedDocument(version: "2.0.5", key: key)).objectValue)
        document["version"] = .string("2.0.6")
        #expect(throws: V2RulesInstallError.versionMismatch) { try store.install(documentData: CanonicalJSON.canonicalData(.object(document))) }
    }

    @Test func aCorruptedInstalledFileFallsBackToTheBundledRules() throws {
        let key = Curve25519.Signing.PrivateKey()
        let url = V2Fixtures.temporaryURL()
        let store = store(key: key, url: url)
        try store.install(documentData: V2Fixtures.signedDocument(version: "2.0.7", key: key))
        try Data("{ corrompu".utf8).write(to: url)
        #expect(store.current()?.rules.rulesVersion == "2.0.0")
        #expect(store.current()?.fromUpdate == false)
        store.removeInstalledUpdate()
    }

    @Test func dangerousPatternsAreDetectedAndBundledRulesAreSafe() throws {
        #expect(V2RulesStore.hasNestedUnboundedQuantifier("(a+)+"))
        #expect(V2RulesStore.hasNestedUnboundedQuantifier("(x*y*)*z"))
        #expect(V2RulesStore.hasNestedUnboundedQuantifier("(?:\\w+\\s?)+$"))
        #expect(!V2RulesStore.hasNestedUnboundedQuantifier("(\\d{2}[ .]?){4}"))
        #expect(!V2RulesStore.hasNestedUnboundedQuantifier("\\(a+\\)+"))
        #expect(!V2RulesStore.hasNestedUnboundedQuantifier("[(a+)+]"))
        let rules = try V2RulesValidator.decode(V2Fixtures.bundledRulesData())
        try V2RulesStore.checkPatterns(of: rules)
    }

    @Test func aDocumentWithADangerousPatternIsRefused() throws {
        let key = Curve25519.Signing.PrivateKey()
        let store = store(key: key)
        let document = try V2Fixtures.signedDocument(version: "2.0.8", key: key) { rules in
            guard case .array(var signals)? = rules["signals"], case .object(var first)? = signals.first else { return }
            first["patterns"] = .array([.string("(a+)+b")])
            signals[0] = .object(first)
            rules["signals"] = .array(signals)
        }
        #expect(throws: V2RulesInstallError.self) { try store.install(documentData: document) }
        #expect(store.current()?.rules.rulesVersion == "2.0.0")
    }
}

// MARK: - Service d'analyse

private struct FakeV1: RiskAnalysisService {
    @concurrent func analyze(_ text: String, inputType: InputType) async throws -> AnalysisResult {
        AnalysisResult(inputType: inputType, text: text, score: 30, signals: [], actions: [.askRelative])
    }
}

private struct FakeIntel: V2IntelProviding {
    var context = V2IntelContext()
    func intel(phones: [String], urls: [V2URLInfo], now: Date) async -> V2IntelContext { context }
}

private struct FakeRemote: V2RemoteAnalyzing {
    var outcome: V2RemoteOutcome
    func analyze(_ input: V2Input) async -> V2RemoteOutcome { outcome }
}

struct V2AnalysisServiceTests {
    private let scam = "Bonjour, ici le service fraude de votre banque. Opération suspecte, donnez-moi le code reçu par SMS. Ne le dites à personne."

    private func service(mode: V2Preferences.Mode, remote: V2RemoteOutcome = .notRequested, intel: V2IntelContext = V2IntelContext()) -> V2AnalysisService {
        let key = Curve25519.Signing.PrivateKey()
        let store = V2RulesStore(storageURL: V2Fixtures.temporaryURL(), publicKey: key.publicKey, bundledData: { try? V2Fixtures.bundledRulesData() })
        return V2AnalysisService(v1: FakeV1(), provider: V2EngineProvider(store: store), intelProvider: FakeIntel(context: intel),
                                 remote: FakeRemote(outcome: remote), mode: { mode })
    }

    @Test func v1ModeReturnsTheCurrentEngineResult() async throws {
        let result = try await service(mode: .v1).analyze(scam, inputType: .message)
        #expect(result.v2 == nil)
        #expect(result.score == 30)
    }

    @Test func shadowModeDisplaysV1WhileV2Runs() async throws {
        let result = try await service(mode: .shadow).analyze(scam, inputType: .message)
        #expect(result.v2 == nil)
        #expect(result.score == 30)
    }

    @Test func v2ModeProducesAFullReportWithoutAnyNetwork() async throws {
        let result = try await service(mode: .v2).analyze(scam, inputType: .message)
        let report = try #require(result.v2)
        #expect(report.riskScore >= 60)
        #expect(!report.evidence.isEmpty)
        #expect(report.evidence.allSatisfy { !$0.title.isEmpty })
        #expect(report.remote == .notRequested)
        #expect(report.sources.contains { $0.id == "local" })
        #expect(report.freshness.first?.contains("Règles V2 2.0.0") == true)
        #expect(report.limitations.last?.contains("ne garantit pas") == true)
        #expect(result.score == report.riskScore)
        #expect(!result.actions.isEmpty)
    }

    @Test func aFailedServerKeepsTheLocalResultAndSaysSo() async throws {
        let unavailable = try await service(mode: .v2, remote: .unavailable).analyze(scam, inputType: .message)
        let local = try await service(mode: .v2).analyze(scam, inputType: .message)
        #expect(unavailable.v2?.remote == .unavailable)
        #expect(unavailable.score == local.score)
        #expect(unavailable.v2?.limitations.contains { $0.contains("Vérification distante indisponible") } == true)
        let notDeployed = try await service(mode: .v2, remote: .notDeployed).analyze(scam, inputType: .message)
        #expect(notDeployed.v2?.remote == .notDeployed)
        #expect(notDeployed.score == local.score)
    }

    @Test func aMergedServerResultCanRaiseButNeverLowerTheRisk() async throws {
        let quiet = V2Fixtures.output(score: 0, level: "none_detected", warn: false)
        let local = try await service(mode: .v2).analyze(scam, inputType: .message)
        let merged = try await service(mode: .v2, remote: .response(quiet)).analyze(scam, inputType: .message)
        #expect(merged.v2?.remote == .merged)
        #expect(merged.score == local.score)
    }

    @Test func aVerifiedPhoneFromTheLocalBaseIsAStrongEvidence() async throws {
        let now = Date()
        var context = V2IntelContext()
        context.sources[.phoneReputation] = .available
        context.phoneBaseVersion = "2026.12.1"
        context.phoneBaseExpiry = now.addingTimeInterval(86_400 * 20)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        context.intel.phones["+33900000301"] = V2PhoneIntel(status: "verified_threat", confidence: 92, category: "fake_bank_advisor", lastSeenAt: nil,
                                                             expiresAt: iso.string(from: now.addingTimeInterval(86_400 * 20)), source: "phone-base")
        let text = scam + " Rappelez le 09 00 00 03 01."
        let result = try await service(mode: .v2, intel: context).analyze(text, inputType: .message)
        let report = try #require(result.v2)
        #expect(report.evidence.contains { $0.isStrong })
        #expect(report.sources.contains { $0.id == "phone_reputation" && $0.status == "Disponible" })
    }

    @Test func noReportWordingEverClaimsSafety() async throws {
        let calm = try await service(mode: .v2).analyze("Bonjour, on se retrouve demain à 18h au café ?", inputType: .message)
        let report = try #require(calm.v2)
        let allText = ([report.riskTitle, report.decisionTitle] + report.limitations + report.confidenceNotes + report.freshness).joined(separator: " ").lowercased()
        for claim in ["est sûr", "est fiable", "sans risque", "aucun risque", "authentique"] { #expect(!allText.contains(claim), "Formulation interdite : \(claim)") }
        #expect(report.limitations.contains { $0.contains("ne garantit pas") })
    }
}

/// La couche sémantique est facultative et ne peut qu'ajouter du risque.
struct V2SemanticLayerTests {
    private struct StubClassifier: V2SemanticClassifier {
        let id = "stub"
        let version = "1"
        var labels: [V2SemanticLabel] = []
        var fails = false
        func classify(_ untrustedText: String) async throws -> [V2SemanticLabel] {
            if fails { throw CancellationError() }
            return labels
        }
    }

    @Test func semanticLabelNeverLowersRisk() async throws {
        let engine = try V2ParityTests.loadEngine()
        var input = V2Input(text: "Bonjour, on se voit demain pour le déjeuner ?", channel: "sms")
        input.now = V2ParityTests.fixedNow
        let base = engine.analyze(input)
        let withLabel = await engine.analyze(input, semantic: StubClassifier(labels: [V2SemanticLabel(category: "investment", probability: 0.9)]))
        let failed = await engine.analyze(input, semantic: StubClassifier(fails: true))
        #expect(withLabel.riskScore >= base.riskScore)
        #expect(failed.riskScore == base.riskScore)
    }
}

/// Plages de numéros : document réel publié par le serveur (version 2026.12.1), vérifié avec la clé de production.
struct V2PhoneRangesTests {
    private final class BundleToken {}
    private static let productionPEM = """
    -----BEGIN PUBLIC KEY-----
    MCowBQYDK2VwAyEAHWlco8FvPYIJ8ch6NbPzJGvka2hgJw4SJy3VXslauSU=
    -----END PUBLIC KEY-----
    """
    private static let now = Date(timeIntervalSince1970: 1_798_027_200) // 2026-12-23T12:00:00Z

    private static func document() throws -> Data {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "phone-ranges", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private static func key() throws -> Curve25519.Signing.PublicKey { try PublicKeyDecoder.ed25519Key(fromPEM: productionPEM) }

    private final class MemoryStorage: RulesStorage, @unchecked Sendable {
        var data: Data?
        func load() -> Data? { data }
        func save(_ data: Data) { self.data = data }
    }

    @Test func realDocumentVerifiesAndMatchesTheServerExamples() throws {
        let doc = try V2PhoneRangesDecoder.decode(Self.document(), publicKey: Self.key(), now: Self.now)
        #expect(doc.version == "2026.12.1")
        #expect(doc.ranges.count == 268)
        let both = doc.matches(for: "+33162104555")
        #expect(both.map(\.kind) == ["voip_range", "telemarketing_block"]) // la plage la plus précise d'abord
        #expect(doc.matches(for: "+33159175000").map(\.kind) == ["voip_range"])
        #expect(doc.matches(for: "+33612345678").isEmpty)
        #expect(both.allSatisfy { !$0.label.localizedCaseInsensitiveContains("fraude") })
    }

    @Test func tamperedOrWrongKeyIsRejected() throws {
        var text = try #require(String(data: Self.document(), encoding: .utf8))
        text = text.replacingOccurrences(of: "OnOff", with: "OnOfx")
        #expect(throws: (any Error).self) { try V2PhoneRangesDecoder.decode(Data(text.utf8), publicKey: Self.key(), now: Self.now) }
        let other = Curve25519.Signing.PrivateKey().publicKey
        #expect(throws: (any Error).self) { try V2PhoneRangesDecoder.decode(Self.document(), publicKey: other, now: Self.now) }
    }

    @Test func expiredDocumentIsRejectedAndStoreKeepsTheValidOne() throws {
        let storage = MemoryStorage()
        let store = V2PhoneRangesStore(storage: storage, publicKey: try Self.key())
        #expect(try store.install(Self.document(), now: Self.now) == "2026.12.1")
        #expect(store.current(now: Self.now)?.ranges.count == 268)
        #expect(store.installedChecksum(now: Self.now) == "07e5702b6e3ad552d81739c018c9477a3e85a1455754cafcb94995ee58c12d42")
        // Même version : refusée, l'installée reste.
        #expect(throws: (any Error).self) { try store.install(Self.document(), now: Self.now) }
        // Après l'expiration (2027-01-22), plus aucune plage n'est utilisée.
        #expect(store.current(now: Date(timeIntervalSince1970: 1_800_700_000)) == nil)
        // Fichier corrompu sur disque : ignoré.
        storage.data = Data("{}".utf8)
        #expect(store.current(now: Self.now) == nil)
    }

    @Test func rangeContextIsNeverStrongAndDoesNotChangeTheScore() throws {
        let doc = try V2PhoneRangesDecoder.decode(Self.document(), publicKey: Self.key(), now: Self.now)
        var report = V2Report(riskScore: 10, riskLevelKey: "low", riskTitle: "t", confidencePercent: 50, confidenceTitle: "c", confidenceNotes: [],
                              evidence: [], sources: [], freshness: [], limitations: [], decisionTitle: "d", remote: .notRequested, rulesVersion: "2.0.0")
        V2Presenter.addRangeContext(["+33162104555": doc.matches(for: "+33162104555")], version: doc.version, to: &report)
        #expect(report.evidence.count == 2)
        #expect(report.evidence.allSatisfy { !$0.isStrong })
        #expect(report.riskScore == 10)
        #expect(report.freshness.contains { $0.contains("2026.12.1") })
    }

    /// Vecteur de test fourni par le serveur (clé de test jetable) : empreinte, signature, JSON canonique et recherches.
    @Test func serverTestVectorMatchesByteForByte() throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "phone-ranges-test-vector", withExtension: "json"))
        let vector = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let keyBase64 = try #require(vector["testPublicKeyRawBase64"] as? String)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: #require(Data(base64Encoded: keyBase64)))
        let download = try JSONSerialization.data(withJSONObject: try #require(vector["download"]))
        let document = try V2PhoneRangesDecoder.decode(download, publicKey: key, now: Self.now)

        // JSON canonique identique octet pour octet à celui signé par le serveur.
        let payload = try #require((try CanonicalJSON.parse(download).objectValue)?["payload"])
        let canonical = String(decoding: CanonicalJSON.canonicalData(payload), as: UTF8.self)
        #expect(canonical == (vector["canonicalPayload"] as? String))

        for lookup in try #require(vector["lookups"] as? [[String: Any]]) {
            let number = try #require(lookup["phoneNumber"] as? String)
            let expected = try #require(lookup["matchedPrefixes"] as? [String])
            #expect(document.matches(for: number).map(\.prefix) == expected, "numéro \(number)")
        }
        // La clé de production ne valide pas un document signé avec la clé de test.
        #expect(throws: (any Error).self) { try V2PhoneRangesDecoder.decode(download, publicKey: Self.key(), now: Self.now) }
    }
}
