import XCTest
@testable import VerifiePourMoi

// MARK: - Punycode

final class IDNATests: XCTestCase {
    func testKnownPunycodeVectors() {
        XCTAssertEqual(IDNA.toASCII("café.fr"), "xn--caf-dma.fr")
        XCTAssertEqual(IDNA.toASCII("bücher.de"), "xn--bcher-kva.de")
        XCTAssertEqual(IDNA.toASCII("münchen.de"), "xn--mnchen-3ya.de")
        XCTAssertEqual(IDNA.toASCII("日本語.jp"), "xn--wgv71a119e.jp")
    }

    func testCaseAndNormalizationAreUnified() {
        XCTAssertEqual(IDNA.toASCII("CAFÉ.FR"), "xn--caf-dma.fr")
        // « é » décomposé (e + accent combinant) donne le même résultat que « é » précomposé.
        XCTAssertEqual(IDNA.toASCII("cafe\u{0301}.fr"), "xn--caf-dma.fr")
        XCTAssertEqual(IDNA.toASCII("Example.COM."), "example.com")
    }

    func testInvalidHostsAreRejected() {
        XCTAssertNil(IDNA.toASCII(""))
        XCTAssertNil(IDNA.toASCII("a..fr"))
        XCTAssertNil(IDNA.toASCII(String(repeating: "é", count: 200) + ".fr"))
    }
}

// MARK: - Public Suffix List

final class PublicSuffixListTests: XCTestCase {
    private func list() throws -> PublicSuffixList { try XCTUnwrap(PublicSuffixList.shared, "liste absente du bundle") }

    func testEmbeddedListIsLoaded() throws {
        XCTAssertGreaterThan(try list().ruleCount, 5_000)
    }

    func testRegistrableDomains() throws {
        let list = try list()
        let cases: [(String, String?)] = [
            ("example.com", "example.com"),
            ("a.b.example.com", "example.com"),
            ("www.example.co.uk", "example.co.uk"),
            ("impots.gouv.fr", "impots.gouv.fr"),
            ("evil.impots.gouv.fr.exemple.net", "exemple.net"),
            ("hni8u5p.com", "hni8u5p.com"),
            ("xn--caf-dma.fr", "xn--caf-dma.fr"),
            ("shop.xn--caf-dma.fr", "xn--caf-dma.fr"),
            // Section privée : chaque sous-domaine appartient à un propriétaire différent.
            ("alice.github.io", "alice.github.io"),
            ("www.alice.github.io", "alice.github.io"),
            ("projet.vercel.app", "projet.vercel.app"),
            // Suffixes publics seuls et hôtes sans suffixe.
            ("co.uk", nil), ("github.io", nil), ("com", nil), ("localhost", nil),
            // Joker et exception de la liste (*.ck, !www.ck).
            ("a.b.ck", "a.b.ck"), ("b.ck", nil), ("www.ck", "www.ck"), ("x.www.ck", "www.ck")
        ]
        for (host, expected) in cases {
            XCTAssertEqual(list.registrableDomain(of: host), expected, host)
        }
    }

    func testMiniListAlgorithm() {
        let mini = PublicSuffixList(text: "#VERSION test\ncom\nco.uk\n*.sch.uk\n!city.sch.uk\n")
        XCTAssertEqual(mini.registrableDomain(of: "a.b.co.uk"), "b.co.uk")
        XCTAssertEqual(mini.registrableDomain(of: "x.foo.sch.uk"), "x.foo.sch.uk")
        XCTAssertNil(mini.registrableDomain(of: "foo.sch.uk"))
        XCTAssertEqual(mini.registrableDomain(of: "www.city.sch.uk"), "city.sch.uk")
        XCTAssertEqual(mini.registrableDomain(of: "a.unknown"), "a.unknown", "règle par défaut : le dernier libellé est le suffixe")
    }

    func testLocalAnalyzerUsesTheFullList() {
        XCTAssertEqual(LinkAnalyzer.registrableDomain(of: "login.alice.github.io"), "alice.github.io")
        XCTAssertEqual(LinkAnalyzer.registrableDomain(of: "x.example.com.br"), "example.com.br")
    }
}

// MARK: - Hachage, préfixe, analyse de la réponse

final class DomainHashTests: XCTestCase {
    /// SHA-256("evil-colis.fr") généré par le serveur.
    private let evilHash = "3ef4d309742a30d27eb42a7dc64de3c2265585ce4579b0090440c6889e8b1cf7"

    func testHashAndPrefixMatchServerVector() {
        XCTAssertEqual(DomainHash.hash(of: "evil-colis.fr"), evilHash)
        XCTAssertEqual(DomainHash.prefix(ofHash: evilHash), "3ef4")
        XCTAssertEqual(DomainHash.prefix(ofHash: evilHash).count, 4)
    }

    func testRegistrableDomainIsReducedBeforeHashing() {
        XCTAssertEqual(DomainHash.registrableDomain(forHost: "Paiement.EVIL-colis.fr"), "evil-colis.fr")
        XCTAssertEqual(DomainHash.registrableDomain(forHost: "café.fr"), "xn--caf-dma.fr")
    }

    func testNothingIsLookedUpForIPsOrPublicSuffixes() {
        XCTAssertNil(DomainHash.registrableDomain(forHost: "192.168.1.10"))
        XCTAssertNil(DomainHash.registrableDomain(forHost: "co.uk"))
        XCTAssertNil(DomainHash.registrableDomain(forHost: "localhost"))
        XCTAssertNil(DomainHash.registrableDomain(forHost: ""))
    }

    func testPrefixValidation() {
        XCTAssertTrue(DomainHash.isValidPrefix("3ef4"))
        for bad in ["3EF4", "3ef", "3ef4a", "", "zzzz", evilHash, "3ef4&x"] {
            XCTAssertFalse(DomainHash.isValidPrefix(bad), bad)
        }
    }

    func testParserKeepsValidEntriesAndDropsBadOnes() throws {
        let other = "3ef4" + String(repeating: "0", count: 60)
        let json = """
        {"prefix":"3ef4","entries":[
          {"hash":"\(evilHash)","category":"fake_parcel","confidence":3,"date":"2026-12-01"},
          {"hash":"\(other)","category":"mystery","confidence":1,"date":"2026-12-02"},
          {"hash":"\(evilHash)","category":"phishing","confidence":4,"date":"2026-12-03"},
          {"hash":"abcd\(String(repeating: "0", count: 60))","category":"phishing","confidence":2,"date":"2026-12-03"},
          {"hash":"zz","category":"phishing","confidence":2,"date":"2026-12-03"}
        ]}
        """
        let entries = try XCTUnwrap(ReputationParser.parse(Data(json.utf8), expectedPrefix: "3ef4"))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].category, .fakeParcel)
        XCTAssertEqual(entries[1].category, .other, "catégorie inconnue → other")
    }

    func testParserRejectsWrongPrefixOrGarbage() {
        XCTAssertNil(ReputationParser.parse(Data(#"{"prefix":"abcd","entries":[]}"#.utf8), expectedPrefix: "3ef4"))
        XCTAssertNil(ReputationParser.parse(Data("pas du json".utf8), expectedPrefix: "3ef4"))
        XCTAssertNil(ReputationParser.parse(Data(#"{"prefix":"3ef4"}"#.utf8), expectedPrefix: "3ef4"))
        XCTAssertNil(ReputationParser.parse(Data(#"{"prefix":"3ef4","entries":[{"confidence":1.5}]}"#.utf8), expectedPrefix: "3ef4"))
    }
}

// MARK: - Client : seul le préfixe est envoyé

final class LookupRequestTests: XCTestCase {
    override func setUp() {
        MockURLProtocol.handler.value = nil
        MockURLProtocol.requests.value = []
    }

    private func makeClient() throws -> URLSessionServerClient {
        let configuration = ServerConfig.makeSessionConfiguration()
        configuration.protocolClasses = [MockURLProtocol.self]
        return try XCTUnwrap(URLSessionServerClient(baseURL: URL(string: "https://example.test")!, configuration: configuration))
    }

    func testRequestContainsOnlyThePrefix() async throws {
        MockURLProtocol.handler.value = { _ in (200, [:], Data(#"{"prefix":"3ef4","entries":[]}"#.utf8)) }
        _ = try await makeClient().domainLookup(prefix: "3ef4")
        let request = try XCTUnwrap(MockURLProtocol.requests.value.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/v1/domains/lookup")
        XCTAssertEqual(request.url?.query, "prefix=3ef4")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "VerifiePourMoi")
    }

    func testFullHashOrMalformedPrefixIsNeverSent() async throws {
        let client = try makeClient()
        let full = DomainHash.hash(of: "evil-colis.fr")
        for bad in [full, "3ef4a", "3EF", "", "3ef4&domain=evil-colis.fr"] {
            do { _ = try await client.domainLookup(prefix: bad); XCTFail(bad) } catch {
                XCTAssertEqual(error as? ServerError, .invalidResponse)
            }
        }
        XCTAssertTrue(MockURLProtocol.requests.value.isEmpty, "aucune requête ne doit partir")
    }
}

// MARK: - Service de réputation

private final class LookupClient: ServerClient, @unchecked Sendable {
    let prefixes = Box<[String]>([])
    let response = Box<@Sendable (String) -> Result<Data, ServerError>>({ _ in .failure(.transport) })
    var delay: Duration = .zero

    func rulesManifest() async throws -> Data { throw ServerError.transport }
    func rulesDocument(version: String) async throws -> Data { throw ServerError.transport }

    func domainLookup(prefix: String) async throws -> Data {
        prefixes.value.append(prefix)
        if delay > .zero { try await Task.sleep(for: delay) }
        return try response.value(prefix).get()
    }

    static func entriesJSON(prefix: String, _ entries: [(hash: String, confidence: Int)]) -> Data {
        let items = entries.map { #"{"hash":"\#($0.hash)","category":"fake_parcel","confidence":\#($0.confidence),"date":"2026-12-01"}"# }
        return Data(#"{"prefix":"\#(prefix)","entries":[\#(items.joined(separator: ","))]}"#.utf8)
    }
}

final class DomainReputationServiceTests: XCTestCase {
    private let evilHash = DomainHash.hash(of: "evil-colis.fr")

    private func makeService(_ client: LookupClient, enabled: Bool = true, clock: Box<Date>? = nil) -> DomainReputationService {
        let clock = clock ?? Box(Date(timeIntervalSince1970: 10_000))
        return DomainReputationService(client: client, isEnabled: { enabled }, now: { clock.value })
    }

    private func respondWithEvil(_ client: LookupClient) {
        let hash = evilHash
        client.response.value = { prefix in
            // Même préfixe, autre hachage : doit être ignoré. Le serveur renvoie tous les hachages du préfixe.
            let decoy = prefix + String(repeating: "f", count: 60)
            return .success(LookupClient.entriesJSON(prefix: prefix, [(decoy, 3), (hash, 2)]))
        }
    }

    func testOnlyFourCharactersAreSentAndFullHashIsComparedLocally() async {
        let client = LookupClient()
        respondWithEvil(client)
        let entry = await makeService(client).reputation(forHost: "paiement.evil-colis.fr")
        XCTAssertEqual(client.prefixes.value, ["3ef4"])
        XCTAssertEqual(entry?.hash, evilHash)
        XCTAssertEqual(entry?.confidence, 2, "l'entrée au hachage voisin (confiance 3) ne doit pas être retenue")
    }

    func testUnknownDomainWithSamePrefixGivesNoResult() async {
        let client = LookupClient()
        respondWithEvil(client)
        // Aucun domaine « innocent » n'a ce préfixe ici : on simule en demandant un domaine dont le hachage diffère.
        client.response.value = { prefix in .success(LookupClient.entriesJSON(prefix: prefix, [(prefix + String(repeating: "f", count: 60), 3)])) }
        let entry = await makeService(client).reputation(forHost: "evil-colis.fr")
        XCTAssertNil(entry)
    }

    func testDisabledSendsNothing() async {
        let client = LookupClient()
        respondWithEvil(client)
        let entry = await makeService(client, enabled: false).reputation(forHost: "evil-colis.fr")
        XCTAssertNil(entry)
        XCTAssertTrue(client.prefixes.value.isEmpty)
    }

    func testIPsAndPublicSuffixesAreNeverSent() async {
        let client = LookupClient()
        respondWithEvil(client)
        let service = makeService(client)
        _ = await service.reputation(forHost: "203.0.113.7")
        _ = await service.reputation(forHost: "co.uk")
        XCTAssertTrue(client.prefixes.value.isEmpty)
    }

    func testPrefixAnswerIsCachedThenExpires() async {
        let client = LookupClient()
        respondWithEvil(client)
        let clock = Box(Date(timeIntervalSince1970: 10_000))
        let service = makeService(client, clock: clock)

        _ = await service.reputation(forHost: "evil-colis.fr")
        _ = await service.reputation(forHost: "www.evil-colis.fr")
        XCTAssertEqual(client.prefixes.value.count, 1, "la deuxième recherche est servie par le cache")

        clock.value = clock.value.addingTimeInterval(DomainReputationService.cacheLifetime + 1)
        _ = await service.reputation(forHost: "evil-colis.fr")
        XCTAssertEqual(client.prefixes.value.count, 2, "après expiration, on réinterroge")
    }

    func testClearCacheForcesANewRequest() async {
        let client = LookupClient()
        respondWithEvil(client)
        let service = makeService(client)
        _ = await service.reputation(forHost: "evil-colis.fr")
        await service.clearCache()
        _ = await service.reputation(forHost: "evil-colis.fr")
        XCTAssertEqual(client.prefixes.value.count, 2)
    }

    func testFailureFallsBackWithoutRetryThenPausesBriefly() async {
        let client = LookupClient()
        client.response.value = { _ in .failure(.rateLimited(retryAfter: 30)) }
        let clock = Box(Date(timeIntervalSince1970: 10_000))
        let service = makeService(client, clock: clock)

        let first = await service.reputation(forHost: "evil-colis.fr")
        XCTAssertNil(first)
        XCTAssertEqual(client.prefixes.value.count, 1, "pas de nouvelle tentative")

        _ = await service.reputation(forHost: "evil-colis.fr")
        _ = await service.reputation(forHost: "autre-site.fr")
        XCTAssertEqual(client.prefixes.value.count, 1, "pause après un échec")

        clock.value = clock.value.addingTimeInterval(DomainReputationService.failureCooldown + 1)
        _ = await service.reputation(forHost: "evil-colis.fr")
        XCTAssertEqual(client.prefixes.value.count, 2)
    }

    func testMalformedResponseIsTreatedAsNoResult() async {
        let client = LookupClient()
        client.response.value = { _ in .success(Data("<html>".utf8)) }
        let entry = await makeService(client).reputation(forHost: "evil-colis.fr")
        XCTAssertNil(entry)
    }

    func testConcurrentLookupsOfTheSamePrefixShareOneRequest() async {
        let client = LookupClient()
        client.delay = .milliseconds(80)
        respondWithEvil(client)
        let service = makeService(client)
        async let a = service.reputation(forHost: "evil-colis.fr")
        async let b = service.reputation(forHost: "www.evil-colis.fr")
        let results = await [a, b]
        XCTAssertEqual(results.compactMap { $0 }.count, 2)
        XCTAssertEqual(client.prefixes.value.count, 1)
    }
}

// MARK: - Score : source supplémentaire, jamais une condition

final class ReputationScoringTests: XCTestCase {
    private func localResult(_ text: String) throws -> AnalysisResult {
        try RiskEngine().analyze(text, inputType: .message)
    }

    private func entry(confidence: Int) -> ReputationEntry {
        ReputationEntry(hash: DomainHash.hash(of: "evil-colis.fr"), category: .fakeParcel, confidence: confidence, date: "2026-12-01")
    }

    func testNoEntryLeavesLocalResultUnchanged() throws {
        let local = try localResult("Bonjour https://evil-colis.fr/x")
        let result = ReputationScoring.apply([], to: local)
        XCTAssertEqual(result.score, local.score)
        XCTAssertEqual(result.signals, local.signals)
    }

    func testReputationOnlyRaisesTheScore() throws {
        let local = try localResult("Bonjour, voici le lien https://evil-colis.fr/x")
        for confidence in 1...3 {
            let result = ReputationScoring.apply([entry(confidence: confidence)], to: local)
            XCTAssertGreaterThan(result.score, local.score)
            XCTAssertLessThanOrEqual(result.score, 100)
            XCTAssertTrue(result.signals.contains { $0.kind == .reportedDomain })
            XCTAssertTrue(result.actions.contains(.doNotClick))
        }
        XCTAssertGreaterThan(ReputationScoring.apply([entry(confidence: 3)], to: local).score,
                             ReputationScoring.apply([entry(confidence: 1)], to: local).score)
    }

    func testScoreIsCappedAt100AndNeverSaysSafe() throws {
        let critical = try localResult("Votre conseiller bancaire : communiquez le code reçu par SMS, virement urgent https://evil-colis.fr")
        let result = ReputationScoring.apply([entry(confidence: 3)], to: critical)
        XCTAssertEqual(result.score, 100)
        XCTAssertEqual(result.level, .highRisk)
    }

    func testHostsToLookUpSkipsOfficialIPsAndShortenersAndDedupes() {
        let text = """
        https://www.laposte.fr/suivi https://203.0.113.7/a https://bit.ly/abc
        https://evil-colis.fr/a https://paiement.evil-colis.fr/b https://autre-arnaque.com/c
        """
        let hosts = ReputationScoring.hostsToLookUp(in: text, catalog: .embedded)
        XCTAssertEqual(hosts, ["evil-colis.fr", "autre-arnaque.com"])
    }

    func testHostsToLookUpIsBounded() {
        let text = (0..<20).map { "https://site\($0)-test.com/x" }.joined(separator: " ")
        XCTAssertEqual(ReputationScoring.hostsToLookUp(in: text, catalog: .embedded).count, ReputationScoring.maxDomainsPerAnalysis)
    }

    func testEndToEndServiceRaisesScoreOnlyWhenReported() async throws {
        let client = LookupClient()
        let hash = DomainHash.hash(of: "evil-colis.fr")
        client.response.value = { prefix in .success(LookupClient.entriesJSON(prefix: prefix, [(hash, 3)])) }
        let reputation = DomainReputationService(client: client, isEnabled: { true })
        let service = ReputationAwareAnalysisService(base: LocalRiskAnalysisService(), reputation: reputation, catalogProvider: { .embedded })

        let text = "Bonjour, voici le lien https://evil-colis.fr/x"
        let local = try await LocalRiskAnalysisService().analyze(text, inputType: .message)
        let reported = try await service.analyze(text, inputType: .message)
        XCTAssertGreaterThan(reported.score, local.score)
        XCTAssertEqual(client.prefixes.value, ["3ef4"])

        // Message sans lien : aucune requête.
        client.prefixes.value = []
        _ = try await service.analyze("Bonjour, à ce soir", inputType: .message)
        XCTAssertTrue(client.prefixes.value.isEmpty)
    }

    func testServerFailureLeavesLocalResultIdentical() async throws {
        let client = LookupClient() // échec par défaut
        let reputation = DomainReputationService(client: client, isEnabled: { true })
        let service = ReputationAwareAnalysisService(base: LocalRiskAnalysisService(), reputation: reputation, catalogProvider: { .embedded })
        let text = "Colis en attente https://evil-colis.fr/x"
        let local = try await LocalRiskAnalysisService().analyze(text, inputType: .message)
        let result = try await service.analyze(text, inputType: .message)
        XCTAssertEqual(result.score, local.score)
        XCTAssertEqual(result.signals, local.signals)
    }
}
