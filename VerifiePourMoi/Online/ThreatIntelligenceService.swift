import Foundation

nonisolated protocol NetworkClient: Sendable {
    func get(path: String) async throws -> Data
}

actor URLSessionNetworkClient: NetworkClient {
    private let baseURL: URL
    private let session: URLSession

    init?(baseURL: URL? = ServerConfig.baseURL) {
        guard let baseURL, ServerConfig.isAllowed(baseURL) else { return nil }
        self.baseURL = baseURL
        self.session = URLSession(configuration: ServerConfig.makeSessionConfiguration())
    }

    deinit { session.invalidateAndCancel() }

    func get(path: String) async throws -> Data {
        guard path == "api/v1/rules/download" || path == "api/v1/health" else {
            throw ServerError.invalidResponse
        }
        let url = baseURL.appending(path: path)
        guard ServerConfig.isAllowed(url) else { throw ServerError.transport }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: ServerConfig.requestTimeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(ServerConfig.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(ServerConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirectDelegate())
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ServerError.transport
        }
        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        guard http.statusCode == 200 else {
            if http.statusCode == 503 { throw ServerError.rulesUnavailable }
            throw ServerError.unexpectedStatus(http.statusCode)
        }
        guard data.count <= ServerConfig.maxResponseBytes else { throw ServerError.responseTooLarge }
        return data
    }
}

nonisolated enum ThreatUpdateOutcome: Sendable, Equatable {
    case disabled
    case unavailable
    case updated(version: String)
    case failed
}

actor RulesetUpdateService {
    private let client: (any NetworkClient)?
    private let cache: ThreatCacheService
    private let isEnabled: @Sendable () -> Bool

    init(client: (any NetworkClient)?, cache: ThreatCacheService, isEnabled: @escaping @Sendable () -> Bool) {
        self.client = client
        self.cache = cache
        self.isEnabled = isEnabled
    }

    func update() async -> ThreatUpdateOutcome {
        guard isEnabled() else { return .disabled }
        guard let client else { return .unavailable }
        do {
            let data = try await client.get(path: "api/v1/rules/download")
            let version = try await cache.install(data)
            return .updated(version: version)
        } catch is CancellationError {
            return .failed
        } catch {
            return .failed
        }
    }
}

actor ThreatIntelligenceService {
    private let cache: ThreatCacheService
    private let updater: RulesetUpdateService

    init(cache: ThreatCacheService, updater: RulesetUpdateService) {
        self.cache = cache
        self.updater = updater
    }

    func cachedDomainThreat(for host: String) async -> ThreatDomainEntry? {
        await cache.lookup(host: host)
    }

    func refresh() async -> ThreatUpdateOutcome {
        await updater.update()
    }
}
