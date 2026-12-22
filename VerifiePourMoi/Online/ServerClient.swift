import Foundation

nonisolated enum ServerError: Error, Equatable, Sendable {
    case transport
    case invalidResponse
    case responseTooLarge
    case notFound
    /// 426 : l'app est trop ancienne pour ce serveur.
    case upgradeRequired
    /// 503 : règles indisponibles.
    case rulesUnavailable
    /// 429 : attendre `retryAfter` secondes avant de recontacter le serveur.
    case rateLimited(retryAfter: TimeInterval)
    case unexpectedStatus(Int)
}

/// Contrat du serveur. Protocole pour pouvoir être simulé dans les tests.
/// Les réponses sont renvoyées BRUTES : elles ne doivent jamais être utilisées avant vérification de leur signature.
nonisolated protocol ServerClient: Sendable {
    func rulesManifest() async throws -> Data
    func rulesDocument(version: String) async throws -> Data
    /// Seul paramètre envoyé : `prefix`, exactement 4 caractères hexadécimaux minuscules.
    func domainLookup(prefix: String) async throws -> Data
}

/// Refuse toute redirection : une réponse 3xx n'est jamais suivie (ni vers HTTP, ni vers un autre hôte).
nonisolated final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Client réseau. Session éphémère, aucun cookie ni cache, deux en-têtes constants, aucun identifiant.
/// Il ne journalise jamais d'URL, de domaine ni de réponse.
actor URLSessionServerClient: ServerClient {
    private let baseURL: URL
    private let session: URLSession
    private let now: @Sendable () -> Date
    /// Après un 429, plus aucune requête n'est envoyée avant cette date.
    private var blockedUntil: Date?

    /// Retourne nil si l'URL n'est pas autorisée (HTTPS obligatoire).
    init?(
        baseURL: URL? = ServerConfig.baseURL,
        configuration: URLSessionConfiguration = ServerConfig.makeSessionConfiguration(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        guard let baseURL, ServerConfig.isAllowed(baseURL) else { return nil }
        self.baseURL = baseURL
        self.session = URLSession(configuration: configuration)
        self.now = now
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func rulesManifest() async throws -> Data {
        try await get(path: "v1/rules/manifest")
    }

    func rulesDocument(version: String) async throws -> Data {
        // La version vient d'un document signé, mais on la revalide : elle est insérée dans un chemin.
        guard RulesVersion(version) != nil else { throw ServerError.invalidResponse }
        return try await get(path: "v1/rules/\(version)")
    }

    func domainLookup(prefix: String) async throws -> Data {
        // Garde-fou de confidentialité : jamais plus de 4 caractères du hachage, jamais autre chose que de l'hexadécimal.
        guard DomainHash.isValidPrefix(prefix) else { throw ServerError.invalidResponse }
        return try await get(path: "v1/domains/lookup", query: [URLQueryItem(name: "prefix", value: prefix)])
    }

    private func get(path: String, query: [URLQueryItem] = []) async throws -> Data {
        let current = now()
        if let until = blockedUntil, until > current {
            throw ServerError.rateLimited(retryAfter: until.timeIntervalSince(current))
        }

        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        guard ServerConfig.isAllowed(url) else { throw ServerError.transport }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: ServerConfig.requestTimeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(ServerConfig.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(ServerConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirectDelegate())
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ServerError.transport
        }

        guard let http = response as? HTTPURLResponse else { throw ServerError.invalidResponse }
        switch http.statusCode {
        case 200:
            break
        case 404:
            throw ServerError.notFound
        case 426:
            throw ServerError.upgradeRequired
        case 429:
            let wait = Self.retryDelay(from: http.value(forHTTPHeaderField: "Retry-After"))
            blockedUntil = now().addingTimeInterval(wait)
            throw ServerError.rateLimited(retryAfter: wait)
        case 503:
            throw ServerError.rulesUnavailable
        default:
            throw ServerError.unexpectedStatus(http.statusCode)
        }
        guard data.count <= ServerConfig.maxResponseBytes else { throw ServerError.responseTooLarge }
        return data
    }

    /// `Retry-After` en secondes (valeur absente ou illisible : 60 s). Borné entre 1 s et 1 h
    /// pour qu'un serveur ne puisse pas bloquer l'app indéfiniment.
    static func retryDelay(from header: String?) -> TimeInterval {
        guard let header, let seconds = Int(header.trimmingCharacters(in: .whitespaces)), seconds >= 0 else { return 60 }
        return TimeInterval(min(max(seconds, 1), 3600))
    }
}
