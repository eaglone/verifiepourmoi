import Foundation

/// Réglages V2. Tous désactivés ou prudents par défaut.
nonisolated enum V2Preferences {
    enum Mode: String, Sendable, CaseIterable {
        /// Le moteur V2 produit le résultat affiché (le moteur actuel reste le repli).
        case v2
        /// Moteur actuel uniquement.
        case v1
        /// Le moteur actuel est affiché ; V2 s'exécute en parallèle et les écarts sont journalisés localement (sans contenu).
        case shadow
    }

    static let modeKey = "v2EngineMode"
    static let remoteTextKey = "v2RemoteTextConsent"
    static let semanticKey = "v2SemanticEnabled"

    static func mode(_ defaults: UserDefaults = .standard) -> Mode {
        defaults.string(forKey: modeKey).flatMap(Mode.init(rawValue:)) ?? .v2
    }

    /// Consentement explicite à l'envoi du TEXTE au serveur pour une analyse complémentaire. Désactivé par défaut.
    static func remoteTextConsent(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: remoteTextKey) }

    /// Analyse sémantique locale (appareils compatibles). Désactivée par défaut ; le fonctionnement complet n'en dépend pas.
    static func semanticEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: semanticKey) }
}

nonisolated enum V2RemoteOutcome: Sendable {
    case notRequested
    case response(V2Output)
    case notDeployed
    case unavailable
}

nonisolated protocol V2RemoteAnalyzing: Sendable {
    func analyze(_ input: V2Input) async -> V2RemoteOutcome
}

/// Client de `POST /api/v2/analyze`. N'envoie rien sans consentement explicite ; n'envoie jamais de contact,
/// d'historique d'appels ni de nom. Toute panne laisse le résultat local intact.
nonisolated struct URLSessionV2RemoteClient: V2RemoteAnalyzing {
    private let baseURL: URL?
    private let session: URLSession
    private let hasConsent: @Sendable () -> Bool

    init(baseURL: URL? = ServerConfig.baseURL,
         session: URLSession = URLSession(configuration: ServerConfig.makeSessionConfiguration()),
         hasConsent: @escaping @Sendable () -> Bool = { V2Preferences.remoteTextConsent() && OnlinePreferences.isEnabled() }) {
        self.baseURL = baseURL
        self.session = session
        self.hasConsent = hasConsent
    }

    private static let channels: Set<String> = ["sms", "call_transcript", "email", "messaging", "qr", "web", "unknown"]

    /// Corps de requête strictement conforme au contrat `EngineRequest` : aucun champ supplémentaire.
    static func requestBody(for input: V2Input) -> Data? {
        var body: [String: Any] = ["consent": true]
        let text = String(decoding: Array(input.text.utf16.prefix(10_000)), as: UTF16.self)
        if !text.isEmpty { body["text"] = text }
        if let channel = input.channel, channels.contains(channel) { body["channel"] = channel }
        if let sender = input.senderNumber, V2Normalizer.isE164(sender) { body["senderNumber"] = sender }
        let urls = input.urls.filter { $0.utf16.count <= 2048 }.prefix(10)
        if !urls.isEmpty { body["urls"] = Array(urls) }
        let qr = input.qrPayloads.filter { $0.utf16.count <= 2048 }.prefix(5)
        if !qr.isEmpty { body["qrPayloads"] = Array(qr) }
        var context: [String: Bool] = [:]
        if let v = input.contactKnown { context["contactKnown"] = v }
        if let v = input.unsolicited { context["unsolicited"] = v }
        if let v = input.ocr { context["ocr"] = v }
        if !context.isEmpty { body["context"] = context }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    func analyze(_ input: V2Input) async -> V2RemoteOutcome {
        guard hasConsent() else { return .notRequested }
        guard let baseURL, let body = Self.requestBody(for: input) else { return .unavailable }
        var request = URLRequest(url: baseURL.appending(path: "api/v2/analyze"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ServerConfig.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(ServerConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            switch http.statusCode {
            case 200:
                guard data.count <= ServerConfig.maxResponseBytes,
                      let decoded = try? JSONDecoder().decode(V2RemoteResponse.self, from: data),
                      let output = decoded.validatedOutput() else { return .unavailable }
                return .response(output)
            case 404: return .notDeployed
            default: return .unavailable
            }
        } catch {
            return .unavailable
        }
    }
}
