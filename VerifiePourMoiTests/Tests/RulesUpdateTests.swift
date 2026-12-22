import CryptoKit
import XCTest
@testable import VerifiePourMoi

// MARK: - Aides communes

/// Verrou simple pour les doubles de test partagés entre threads.
final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Fabrique de documents signés avec une clé de test (indépendante de la clé DEV).
private struct TestSigner {
    let privateKey = Curve25519.Signing.PrivateKey()
    var publicKey: Curve25519.Signing.PublicKey { privateKey.publicKey }

    func document(payloadJSON: String) throws -> Data {
        let payload = try CanonicalJSON.parse(Data(payloadJSON.utf8))
        let canonical = CanonicalJSON.canonicalData(payload)
        let signature = try privateKey.signature(for: canonical).base64EncodedString()
        let text = #"{"payload":"# + String(decoding: canonical, as: UTF8.self) + #","signature":""# + signature + #""}"#
        return Data(text.utf8)
    }

    func sha256(payloadJSON: String) throws -> String {
        Hashing.sha256Hex(try CanonicalJSON.canonicalize(Data(payloadJSON.utf8)))
    }

    static func rulesPayload(version: String, organizations: String = TestSigner.cafeOrganization, extra: String = "") -> String {
        #"{"version":"\#(version)","created_on":"2026-12-21","organizations":[\#(organizations)]\#(extra)}"#
    }

    static let cafeOrganization = #"{"id":"cafe-ete","kind":"test","mentions":["Café Été"],"brandTokens":["cafe"],"officialDomains":["xn--caf-dma.fr"]}"#

    func manifest(latest: String, sha256: String) throws -> Data {
        try document(payloadJSON: #"{"generated_on":"2026-12-21","latest":"\#(latest)","versions":[{"version":"\#(latest)","sha256":"\#(sha256)"}]}"#)
    }
}

// MARK: - Version et format

final class RulesPayloadTests: XCTestCase {
    func testVersionComparisonIsNumeric() throws {
        let nine = try XCTUnwrap(RulesVersion("2026.12.9"))
        let ten = try XCTUnwrap(RulesVersion("2026.12.10"))
        XCTAssertLessThan(nine, ten)
        XCTAssertLessThan(try XCTUnwrap(RulesVersion("2026.12.0")), try XCTUnwrap(RulesVersion("2026.12.1")))
        XCTAssertEqual(RulesVersion("2026.12.1"), RulesVersion("2026.12.1"))
    }

    func testMalformedVersionsAreRejected() {
        for bad in ["", "2026.12", "2026.12.1.1", "a.b.c", "2026..1", "2026.12.-1", "../etc", "2026.12.1/../x"] {
            XCTAssertNil(RulesVersion(bad), bad)
        }
    }

    func testDevPayloadParses() throws {
        let verified = try CanonicalJSON.parse(Data(DevVectors.versionJSON.utf8))
        let payload = try RulesPayload.parse(try XCTUnwrap(verified.objectValue?["payload"]))
        XCTAssertEqual(payload.version.raw, "2026.12.1")
        XCTAssertEqual(payload.organizations.map(\.id), ["impots-gouv", "la-poste", "cafe-ete"])
        XCTAssertEqual(payload.organizations.last?.officialDomains, ["xn--caf-dma.fr"])
    }

    func testUnknownFieldRejectsPayload() throws {
        let json = TestSigner.rulesPayload(version: "2026.12.2", extra: #","script":"x""#)
        XCTAssertThrowsError(try RulesPayload.parse(try CanonicalJSON.parse(Data(json.utf8)))) {
            XCTAssertEqual($0 as? RulesPayloadError, .unknownField("script"))
        }
    }

    func testUnknownOrganizationFieldRejectsPayload() throws {
        let org = #"{"id":"a","kind":"bank","mentions":[],"brandTokens":[],"officialDomains":["a.fr"],"regex":".*"}"#
        let json = TestSigner.rulesPayload(version: "2026.12.2", organizations: org)
        XCTAssertThrowsError(try RulesPayload.parse(try CanonicalJSON.parse(Data(json.utf8))))
    }

    func testUnknownKindRejectsPayload() throws {
        let org = #"{"id":"a","kind":"casino","mentions":[],"brandTokens":[],"officialDomains":["a.fr"]}"#
        let json = TestSigner.rulesPayload(version: "2026.12.2", organizations: org)
        XCTAssertThrowsError(try RulesPayload.parse(try CanonicalJSON.parse(Data(json.utf8)))) {
            XCTAssertEqual($0 as? RulesPayloadError, .unknownKind("casino"))
        }
    }

    func testNonPunycodeOrUppercaseDomainsAreRejected() throws {
        for domain in ["café.fr", "Example.fr", "a_b.fr", "-a.fr", "localhost", "a..fr", "a.fr/x"] {
            let org = #"{"id":"a","kind":"bank","mentions":[],"brandTokens":[],"officialDomains":["\#(domain)"]}"#
            let json = TestSigner.rulesPayload(version: "2026.12.2", organizations: org)
            XCTAssertThrowsError(try RulesPayload.parse(try CanonicalJSON.parse(Data(json.utf8))), domain)
        }
    }

    func testDuplicateOrganizationIDsAreRejected() throws {
        let json = TestSigner.rulesPayload(version: "2026.12.2", organizations: TestSigner.cafeOrganization + "," + TestSigner.cafeOrganization)
        XCTAssertThrowsError(try RulesPayload.parse(try CanonicalJSON.parse(Data(json.utf8))))
    }

    func testDevManifestParses() throws {
        let document = try CanonicalJSON.parse(Data(DevVectors.manifestJSON.utf8))
        let manifest = try RulesManifest.parse(try XCTUnwrap(document.objectValue?["payload"]))
        XCTAssertEqual(manifest.latest.raw, "2026.12.1")
        XCTAssertEqual(manifest.entries.first?.sha256, "e89789142c299f7f5b90099ddb9b4983c485d4993b35ebc1add73f50935858ec")
    }

    func testManifestWithUnknownFieldIsRejected() throws {
        let json = #"{"generated_on":"2026-12-21","latest":"2026.12.1","versions":[{"version":"2026.12.1","sha256":"\#(String(repeating: "a", count: 64))"}],"x":1}"#
        XCTAssertThrowsError(try RulesManifest.parse(try CanonicalJSON.parse(Data(json.utf8))))
    }
}

// MARK: - Client (URLProtocol simulé)

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (status: Int, headers: [String: String], body: Data)
    static let handler = Box<Handler?>(nil)
    static let requests = Box<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.value.append(request)
        guard let handler = Self.handler.value, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let result = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: result.status, httpVersion: "HTTP/1.1", headerFields: result.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ServerClientTests: XCTestCase {
    override func setUp() {
        MockURLProtocol.handler.value = nil
        MockURLProtocol.requests.value = []
    }

    private func makeClient(now: @escaping @Sendable () -> Date = { Date() }) throws -> URLSessionServerClient {
        let configuration = ServerConfig.makeSessionConfiguration()
        configuration.protocolClasses = [MockURLProtocol.self]
        return try XCTUnwrap(URLSessionServerClient(baseURL: URL(string: "https://example.test")!, configuration: configuration, now: now))
    }

    func testSendsOnlyConstantHeaders() async throws {
        MockURLProtocol.handler.value = { _ in (200, [:], Data("{}".utf8)) }
        let client = try makeClient()
        _ = try await client.rulesManifest()
        let request = try XCTUnwrap(MockURLProtocol.requests.value.first)
        XCTAssertEqual(request.url?.path, "/v1/rules/manifest")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "VerifiePourMoi")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "fr")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.httpBody)
    }

    func testRedirectIsNotFollowed() async throws {
        MockURLProtocol.handler.value = { _ in (302, ["Location": "http://evil.test/"], Data()) }
        let client = try makeClient()
        do {
            _ = try await client.rulesManifest()
            XCTFail("une redirection ne doit pas réussir")
        } catch {
            XCTAssertEqual(error as? ServerError, .unexpectedStatus(302))
        }
        XCTAssertEqual(MockURLProtocol.requests.value.count, 1)
    }

    func testStatusMapping() async throws {
        let client = try makeClient()
        let expectations: [(Int, ServerError)] = [(404, .notFound), (426, .upgradeRequired), (503, .rulesUnavailable), (500, .unexpectedStatus(500))]
        for (status, expected) in expectations {
            MockURLProtocol.handler.value = { _ in (status, [:], Data()) }
            do {
                _ = try await client.rulesManifest()
                XCTFail("statut \(status)")
            } catch {
                XCTAssertEqual(error as? ServerError, expected)
            }
        }
    }

    func testRateLimitBlocksFurtherRequestsWithoutRetry() async throws {
        let clock = Box(Date(timeIntervalSince1970: 1_000))
        MockURLProtocol.handler.value = { _ in (429, ["Retry-After": "30"], Data()) }
        let client = try makeClient(now: { clock.value })

        do { _ = try await client.rulesManifest(); XCTFail() } catch {
            XCTAssertEqual(error as? ServerError, .rateLimited(retryAfter: 30))
        }
        XCTAssertEqual(MockURLProtocol.requests.value.count, 1, "aucune nouvelle tentative automatique")

        // Pendant la pause : aucune requête envoyée.
        clock.value = Date(timeIntervalSince1970: 1_010)
        do { _ = try await client.rulesManifest(); XCTFail() } catch {
            XCTAssertEqual(error as? ServerError, .rateLimited(retryAfter: 20))
        }
        XCTAssertEqual(MockURLProtocol.requests.value.count, 1)

        // Après la pause : la requête repart.
        clock.value = Date(timeIntervalSince1970: 1_031)
        MockURLProtocol.handler.value = { _ in (200, [:], Data("{}".utf8)) }
        _ = try await client.rulesManifest()
        XCTAssertEqual(MockURLProtocol.requests.value.count, 2)
    }

    func testRetryAfterParsingIsBounded() {
        XCTAssertEqual(URLSessionServerClient.retryDelay(from: "30"), 30)
        XCTAssertEqual(URLSessionServerClient.retryDelay(from: "0"), 1)
        XCTAssertEqual(URLSessionServerClient.retryDelay(from: "999999"), 3600)
        XCTAssertEqual(URLSessionServerClient.retryDelay(from: nil), 60)
        XCTAssertEqual(URLSessionServerClient.retryDelay(from: "Wed, 21 Oct 2026"), 60)
    }

    func testOversizedResponseIsRejected() async throws {
        MockURLProtocol.handler.value = { _ in (200, [:], Data(count: ServerConfig.maxResponseBytes + 1)) }
        let client = try makeClient()
        do { _ = try await client.rulesManifest(); XCTFail() } catch {
            XCTAssertEqual(error as? ServerError, .responseTooLarge)
        }
    }

    func testTransportFailureIsReported() async throws {
        MockURLProtocol.handler.value = nil
        let client = try makeClient()
        do { _ = try await client.rulesManifest(); XCTFail() } catch {
            XCTAssertEqual(error as? ServerError, .transport)
        }
    }

    func testVersionInPathIsRevalidated() async throws {
        let client = try makeClient()
        do { _ = try await client.rulesDocument(version: "../../admin"); XCTFail() } catch {
            XCTAssertEqual(error as? ServerError, .invalidResponse)
        }
        XCTAssertTrue(MockURLProtocol.requests.value.isEmpty)
    }

    func testInsecureAndForeignURLsAreRefused() {
        XCTAssertFalse(ServerConfig.isAllowed(URL(string: "http://example.test")!))
        XCTAssertFalse(ServerConfig.isAllowed(URL(string: "http://localhost.evil.test")!))
        XCTAssertFalse(ServerConfig.isAllowed(URL(string: "ftp://example.test")!))
        XCTAssertTrue(ServerConfig.isAllowed(URL(string: "https://example.test")!))
        XCTAssertNil(URLSessionServerClient(baseURL: URL(string: "http://example.test")!))
        #if DEBUG
        XCTAssertTrue(ServerConfig.isAllowed(URL(string: "http://localhost:3000")!))
        #else
        XCTAssertFalse(ServerConfig.isAllowed(URL(string: "http://localhost:3000")!))
        #endif
    }

    func testSessionConfigurationHasNoStateAndShortTimeout() {
        let configuration = ServerConfig.makeSessionConfiguration()
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.waitsForConnectivity)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 2)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 2)
    }
}

// MARK: - Mise à jour des règles

private final class FakeServerClient: ServerClient, @unchecked Sendable {
    let manifest = Box<Result<Data, ServerError>>(.failure(.transport))
    let document = Box<Result<Data, ServerError>>(.failure(.transport))
    let calls = Box<Int>(0)

    func rulesManifest() async throws -> Data {
        calls.value += 1
        return try manifest.value.get()
    }

    func rulesDocument(version: String) async throws -> Data {
        calls.value += 1
        return try document.value.get()
    }

    func domainLookup(prefix: String) async throws -> Data {
        calls.value += 1
        throw ServerError.transport
    }
}

private final class MemoryStorage: RulesStorage, @unchecked Sendable {
    let data = Box<Data?>(nil)
    func load() -> Data? { data.value }
    func save(_ newData: Data) { data.value = newData }
}

final class RulesUpdaterTests: XCTestCase {
    private let signer = TestSigner()

    private func makeUpdater(
        client: FakeServerClient, storage: MemoryStorage = MemoryStorage(),
        store: OrganizationCatalogStore = OrganizationCatalogStore(initial: .embedded),
        enabled: Bool = true, key: Curve25519.Signing.PublicKey? = nil
    ) -> RulesUpdater {
        RulesUpdater(client: client, publicKey: key ?? signer.publicKey, storage: storage, catalogStore: store, isEnabled: { enabled })
    }

    private func serve(_ client: FakeServerClient, version: String, payload: String? = nil, manifestSHA: String? = nil) throws {
        let payloadJSON = payload ?? TestSigner.rulesPayload(version: version)
        client.document.value = .success(try signer.document(payloadJSON: payloadJSON))
        client.manifest.value = .success(try signer.manifest(latest: version, sha256: manifestSHA ?? (try signer.sha256(payloadJSON: payloadJSON))))
    }

    func testDisabledSendsNoRequest() async throws {
        let client = FakeServerClient()
        try serve(client, version: "2026.12.1")
        let outcome = await makeUpdater(client: client, enabled: false).update()
        XCTAssertEqual(outcome, .disabled)
        XCTAssertEqual(client.calls.value, 0)
    }

    func testValidUpdateIsAppliedAndStored() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        let storage = MemoryStorage()
        try serve(client, version: "2026.12.1")

        let outcome = await makeUpdater(client: client, storage: storage, store: store).update()
        XCTAssertEqual(outcome, .updated(version: "2026.12.1"))
        XCTAssertEqual(store.current.version, "2026.12.1")
        XCTAssertTrue(store.current.organizations.contains { $0.id == "cafe-ete" })
        XCTAssertNotNil(storage.data.value)
        // Les organismes embarqués absents du serveur sont conservés.
        XCTAssertTrue(store.current.organizations.contains { $0.id == "laposte" })
    }

    func testUpdateChangesDetection() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        try serve(client, version: "2026.12.1")
        let text = "Café Été : votre paiement est refusé, régularisez sur https://cafe-ete-promo.com/pay"
        let engine = RiskEngine()

        let before = try engine.analyze(text, inputType: .message, catalog: store.current)
        XCTAssertFalse(before.signals.contains { $0.kind == .lookalikeDomain })

        _ = await makeUpdater(client: client, store: store).update()
        let after = try engine.analyze(text, inputType: .message, catalog: store.current)
        XCTAssertTrue(after.signals.contains { $0.kind == .lookalikeDomain }, "le nouvel organisme doit être reconnu")
        XCTAssertGreaterThan(after.score, before.score)

        // Le domaine officiel (punycode) n'est pas accusé d'imitation.
        let official = try engine.analyze("Café Été : https://xn--caf-dma.fr/menu", inputType: .message, catalog: store.current)
        XCTAssertFalse(official.signals.contains { $0.kind == .lookalikeDomain })
    }

    func testTamperedDocumentIsRejected() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        try serve(client, version: "2026.12.1")
        // Document modifié après signature.
        let genuine = try XCTUnwrap(try? client.document.value.get())
        let tampered = String(decoding: genuine, as: UTF8.self).replacingOccurrences(of: "cafe-ete", with: "cafe-evil")
        client.document.value = .success(Data(tampered.utf8))

        let outcome = await makeUpdater(client: client, store: store).update()
        XCTAssertEqual(outcome, .failed(.invalidSignature))
        XCTAssertEqual(store.current.version, OrganizationCatalog.embedded.version)
    }

    func testWrongKeyIsRejected() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        try serve(client, version: "2026.12.1")
        let other = Curve25519.Signing.PrivateKey().publicKey
        let outcome = await makeUpdater(client: client, store: store, key: other).update()
        XCTAssertEqual(outcome, .failed(.invalidSignature))
        XCTAssertEqual(store.current.version, OrganizationCatalog.embedded.version)
    }

    func testManifestDigestMismatchIsRejected() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        try serve(client, version: "2026.12.1", manifestSHA: String(repeating: "0", count: 64))
        let outcome = await makeUpdater(client: client, store: store).update()
        XCTAssertEqual(outcome, .failed(.invalidSignature))
        XCTAssertEqual(store.current.version, OrganizationCatalog.embedded.version)
    }

    func testOlderOrEqualVersionIsIgnored() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        try serve(client, version: OrganizationCatalog.embedded.version)
        let outcome = await makeUpdater(client: client, store: store).update()
        XCTAssertEqual(outcome, .upToDate)
        XCTAssertEqual(client.calls.value, 1, "seul le manifeste est téléchargé")
    }

    func testUnknownFieldInSignedPayloadIsRejected() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        try serve(client, version: "2026.12.1", payload: TestSigner.rulesPayload(version: "2026.12.1", extra: #","newFeature":1"#))
        let outcome = await makeUpdater(client: client, store: store).update()
        XCTAssertEqual(outcome, .failed(.invalidContent))
        XCTAssertEqual(store.current.version, OrganizationCatalog.embedded.version)
    }

    func testPayloadVersionMustMatchManifest() async throws {
        let client = FakeServerClient()
        let store = OrganizationCatalogStore(initial: .embedded)
        let payload = TestSigner.rulesPayload(version: "2026.12.5")
        client.document.value = .success(try signer.document(payloadJSON: payload))
        client.manifest.value = .success(try signer.manifest(latest: "2026.12.1", sha256: try signer.sha256(payloadJSON: payload)))
        let outcome = await makeUpdater(client: client, store: store).update()
        XCTAssertEqual(outcome, .failed(.invalidContent))
        XCTAssertEqual(store.current.version, OrganizationCatalog.embedded.version)
    }

    func testServerErrorsFallBackSilently() async throws {
        for error in [ServerError.rateLimited(retryAfter: 10), .rulesUnavailable, .upgradeRequired, .transport] {
            let client = FakeServerClient()
            client.manifest.value = .failure(error)
            let store = OrganizationCatalogStore(initial: .embedded)
            let outcome = await makeUpdater(client: client, store: store).update()
            XCTAssertEqual(outcome, .failed(.server(error)))
            XCTAssertEqual(client.calls.value, 1, "pas de nouvelle tentative")
            XCTAssertEqual(store.current.version, OrganizationCatalog.embedded.version)
        }
    }

    func testStoredRulesAreReverifiedOnLoad() async throws {
        let client = FakeServerClient()
        let storage = MemoryStorage()
        try serve(client, version: "2026.12.1")
        _ = await makeUpdater(client: client, storage: storage).update()
        let saved = try XCTUnwrap(storage.data.value)

        // Relecture hors ligne : appliquée.
        let freshStore = OrganizationCatalogStore(initial: .embedded)
        let loaded = await makeUpdater(client: FakeServerClient(), storage: storage, store: freshStore, enabled: false).loadStoredRules()
        XCTAssertEqual(loaded, "2026.12.1")
        XCTAssertEqual(freshStore.current.version, "2026.12.1")

        // Fichier modifié sur disque : ignoré.
        let corrupted = MemoryStorage()
        corrupted.data.value = Data(String(decoding: saved, as: UTF8.self).replacingOccurrences(of: "cafe-ete", with: "cafe-xxx").utf8)
        let otherStore = OrganizationCatalogStore(initial: .embedded)
        let result = await makeUpdater(client: FakeServerClient(), storage: corrupted, store: otherStore, enabled: false).loadStoredRules()
        XCTAssertNil(result)
        XCTAssertEqual(otherStore.current.version, OrganizationCatalog.embedded.version)
    }

    func testNoPublicKeyMeansNoUpdate() async throws {
        let client = FakeServerClient()
        try serve(client, version: "2026.12.1")
        let updater = RulesUpdater(client: client, publicKey: nil, storage: MemoryStorage(), catalogStore: OrganizationCatalogStore(), isEnabled: { true })
        let outcome = await updater.update()
        XCTAssertEqual(outcome, .failed(.noServerOrKey))
        XCTAssertEqual(client.calls.value, 0)
    }

    #if DEBUG
    /// Documents réels générés par le serveur (clé DEV jetable).
    func testDevVectorsUpdateEndToEnd() async throws {
        let client = FakeServerClient()
        client.manifest.value = .success(Data(DevVectors.manifestJSON.utf8))
        client.document.value = .success(Data(DevVectors.versionJSON.utf8))
        let store = OrganizationCatalogStore(initial: .embedded)
        let updater = RulesUpdater(
            client: client, publicKey: try PublicKeyDecoder.ed25519Key(fromPEM: DevVectors.publicKeyPEM),
            storage: MemoryStorage(), catalogStore: store, isEnabled: { true }
        )
        let outcome = await updater.update()
        XCTAssertEqual(outcome, .updated(version: "2026.12.1"))
        XCTAssertTrue(store.current.organizations.contains { $0.id == "impots-gouv" })
    }
    #endif
}
