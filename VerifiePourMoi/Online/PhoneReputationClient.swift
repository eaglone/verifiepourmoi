import Foundation

nonisolated enum PhoneReputationError: Error, Equatable, Sendable {
    /// Aucune URL de serveur configurée (ou URL non HTTPS) : la fonction reste désactivée.
    case notConfigured
    /// Pas de réseau, délai dépassé ou serveur injoignable.
    case transport
    case invalidResponse
    case responseTooLarge
    /// 503 : le serveur n'a encore rien publié ou est en maintenance. Ce n'est pas une erreur pour l'utilisateur.
    case unavailable
    /// 426 : l'app est trop ancienne.
    case upgradeRequired
    /// 429 : attendre avant de recontacter le serveur.
    case rateLimited(retryAfter: TimeInterval)
    /// Signalement déjà reçu : 202 `already_received` (sans id ni jeton).
    case duplicate
    /// 400/422 : le serveur refuse les données envoyées.
    case rejected
    /// 401/403 : jeton de suivi refusé.
    case unauthorized
    case notFound
    case unexpectedStatus(Int)
}

nonisolated enum VersionReply: Sendable, Equatable {
    /// 304 : la version n'a pas changé depuis le dernier ETag.
    case notModified
    /// 200 : version annoncée (si lisible) et nouvel ETag.
    case current(version: String?, etag: String?)
}

nonisolated enum UpdatesReply: Sendable, Equatable {
    case upToDate
    /// Document signé BRUT : à ne jamais utiliser avant `ReputationDocumentVerifier.verify`.
    case document(Data)
}

nonisolated struct ReportReceipt: Sendable, Equatable {
    let id: String
    let status: String
    let trackingToken: String
}

/// Contrat réseau de la réputation de numéros. Protocole pour pouvoir être simulé dans les tests
/// (aucun appel au serveur de production pendant le développement).
nonisolated protocol PhoneReputationClient: Sendable {
    func version(etag: String?) async throws -> VersionReply
    func updates(since: String?) async throws -> UpdatesReply
    func check(phoneNumber: String) async throws -> PhoneCheckResponse
    func submitReport(_ body: Data) async throws -> ReportReceipt
    func reportStatus(id: String, trackingToken: String) async throws -> String
}

/// URL de base lue dans la configuration du build (clé `PhoneReputationBaseURL` des Info.plist
/// Debug/Release) : jamais d'URL dans le code métier. Vide = fonction désactivée.
nonisolated enum PhoneReputationConfig {
    static var baseURL: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "PhoneReputationBaseURL") as? String,
              !text.trimmingCharacters(in: .whitespaces).isEmpty,
              let url = URL(string: text), ServerConfig.isAllowed(url)
        else { return nil }
        return url
    }
}

/// Client URLSession. Session éphémère (aucun cookie ni cache), HTTPS obligatoire, redirections refusées,
/// tailles de réponse bornées. Les lectures (GET) sont retentées avec un délai croissant ; l'envoi d'un
/// signalement ne l'est jamais (il créerait un doublon). Aucun numéro ni jeton n'est journalisé.
actor URLSessionPhoneReputationClient: PhoneReputationClient {
    private let baseURL: URL
    private let session: URLSession
    private let timeout: TimeInterval
    private let retryDelays: [TimeInterval]
    private let now: @Sendable () -> Date
    private var blockedUntil: Date?

    init?(
        baseURL: URL? = PhoneReputationConfig.baseURL,
        timeout: TimeInterval = 10,
        retryDelays: [TimeInterval] = [0.5, 2],
        configuration: URLSessionConfiguration = ServerConfig.makeSessionConfiguration(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        guard let baseURL, ServerConfig.isAllowed(baseURL) else { return nil }
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 3
        self.baseURL = baseURL
        self.session = URLSession(configuration: configuration)
        self.timeout = timeout
        self.retryDelays = retryDelays
        self.now = now
    }

    deinit { session.finishTasksAndInvalidate() }

    // MARK: - Contrat

    func version(etag: String?) async throws -> VersionReply {
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        let reply = try await send(path: "api/v1/phone-reputation/version", method: "GET", headers: headers, maxBytes: 64 * 1024, acceptNotModified: true)
        if reply.status == 304 { return .notModified }
        let object = (try? JSONSerialization.jsonObject(with: reply.data)) as? [String: Any]
        // Le serveur répond 304 à `If-None-Match: "<checksum>"` (guillemets inclus).
        let etag = (object?["checksum"] as? String).map { "\"\($0)\"" } ?? reply.etag
        return .current(version: object?["version"] as? String, etag: etag)
    }

    func updates(since: String?) async throws -> UpdatesReply {
        var query: [URLQueryItem] = []
        if let since { query.append(URLQueryItem(name: "since", value: since)) }
        let reply = try await send(path: "api/v1/phone-reputation/updates", query: query, method: "GET", maxBytes: ReputationDocumentVerifier.maxBytes)
        if let object = (try? JSONSerialization.jsonObject(with: reply.data)) as? [String: Any],
           object["status"] as? String == "up_to_date" {
            return .upToDate
        }
        return .document(reply.data)
    }

    func check(phoneNumber: String) async throws -> PhoneCheckResponse {
        let body = try JSONSerialization.data(withJSONObject: ["phoneNumber": phoneNumber])
        let reply = try await send(path: "api/v1/check/phone", method: "POST", body: body, maxBytes: 64 * 1024, retries: false)
        guard let response = PhoneCheckResponse(data: reply.data) else { throw PhoneReputationError.invalidResponse }
        return response
    }

    func submitReport(_ body: Data) async throws -> ReportReceipt {
        let reply = try await send(path: "api/v1/reports/phone", method: "POST", body: body, maxBytes: 64 * 1024, retries: false)
        guard let object = (try? JSONSerialization.jsonObject(with: reply.data)) as? [String: Any] else { throw PhoneReputationError.invalidResponse }
        if object["status"] as? String == "already_received" { throw PhoneReputationError.duplicate }
        guard let id = object["id"] as? String, !id.isEmpty,
              let status = object["status"] as? String,
              let token = object["trackingToken"] as? String, !token.isEmpty
        else { throw PhoneReputationError.invalidResponse }
        return ReportReceipt(id: id, status: status, trackingToken: token)
    }

    func reportStatus(id: String, trackingToken: String) async throws -> String {
        // L'identifiant est inséré dans un chemin : on n'accepte que des caractères sûrs.
        guard id.range(of: #"^[A-Za-z0-9_\-]{1,64}$"#, options: .regularExpression) != nil else { throw PhoneReputationError.invalidResponse }
        let reply = try await send(path: "api/v1/reports/\(id)/status", method: "GET",
                                   headers: ["Authorization": "Bearer \(trackingToken)"], maxBytes: 64 * 1024)
        guard let status = (try? JSONSerialization.jsonObject(with: reply.data) as? [String: Any])?["status"] as? String
        else { throw PhoneReputationError.invalidResponse }
        return status
    }

    // MARK: - Transport

    private struct Reply { let data: Data; let status: Int; let etag: String? }

    private func send(
        path: String, query: [URLQueryItem] = [], method: String, headers: [String: String] = [:],
        body: Data? = nil, maxBytes: Int, acceptNotModified: Bool = false, retries: Bool = true
    ) async throws -> Reply {
        let delays = (retries && method == "GET") ? retryDelays : []
        var attempt = 0
        while true {
            do {
                return try await sendOnce(path: path, query: query, method: method, headers: headers, body: body,
                                          maxBytes: maxBytes, acceptNotModified: acceptNotModified)
            } catch let error as PhoneReputationError {
                // Seul un échec de transport ou une erreur 5xx inattendue justifie une nouvelle tentative.
                let transient: Bool
                switch error {
                case .transport: transient = true
                case .unexpectedStatus(let code): transient = code >= 500
                default: transient = false
                }
                guard transient, attempt < delays.count else { throw error }
                try await Task.sleep(for: .seconds(delays[attempt]))
                attempt += 1
            }
        }
    }

    private func sendOnce(
        path: String, query: [URLQueryItem], method: String, headers: [String: String],
        body: Data?, maxBytes: Int, acceptNotModified: Bool
    ) async throws -> Reply {
        let current = now()
        if let until = blockedUntil, until > current { throw PhoneReputationError.rateLimited(retryAfter: until.timeIntervalSince(current)) }

        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        guard ServerConfig.isAllowed(url) else { throw PhoneReputationError.notConfigured }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue(ServerConfig.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(ServerConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirectDelegate())
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw PhoneReputationError.transport
        }
        guard let http = response as? HTTPURLResponse else { throw PhoneReputationError.invalidResponse }

        switch http.statusCode {
        case 200, 202:
            break
        case 304 where acceptNotModified:
            return Reply(data: Data(), status: 304, etag: http.value(forHTTPHeaderField: "ETag"))
        case 400, 422: throw PhoneReputationError.rejected
        case 401, 403: throw PhoneReputationError.unauthorized
        case 404: throw PhoneReputationError.notFound
        case 409: throw PhoneReputationError.duplicate
        case 426: throw PhoneReputationError.upgradeRequired
        case 429:
            let wait = URLSessionServerClient.retryDelay(from: http.value(forHTTPHeaderField: "Retry-After"))
            blockedUntil = now().addingTimeInterval(wait)
            throw PhoneReputationError.rateLimited(retryAfter: wait)
        case 503: throw PhoneReputationError.unavailable
        default: throw PhoneReputationError.unexpectedStatus(http.statusCode)
        }
        guard data.count <= maxBytes else { throw PhoneReputationError.responseTooLarge }
        return Reply(data: data, status: http.statusCode, etag: http.value(forHTTPHeaderField: "ETag"))
    }
}
