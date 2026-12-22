import Foundation

/// Réglages du serveur. Tout ce qui touche à l'URL et aux en-têtes est ici, à un seul endroit.
nonisolated enum ServerConfig {
    #if DEBUG
    /// Serveur de développement local. Autorisé uniquement en Debug (voir `isAllowed`).
    static let baseURLString = "http://localhost:3000"
    #else
    /// Serveur de production (HTTPS obligatoire, voir `isAllowed`). Les chemins sont ceux de l'API publiée :
    /// `api/v1/rules/download`, `api/v1/health`.
    static let baseURLString = "https://verifie.drone-ops-mission.fr"
    #endif

    /// URL de base, ou nil si elle n'est pas autorisée (HTTPS obligatoire ; HTTP seulement vers localhost en Debug).
    static var baseURL: URL? {
        guard let url = URL(string: baseURLString), isAllowed(url) else { return nil }
        return url
    }

    /// En-têtes constants, sans nom ni version d'app. Aucun autre en-tête n'est ajouté par l'app.
    static let userAgent = "VerifiePourMoi"
    static let acceptLanguage = "fr"

    /// Délai total maximal par requête (secondes).
    static let requestTimeout: TimeInterval = 2
    /// Taille maximale acceptée pour une réponse.
    static let maxResponseBytes = 512 * 1024

    /// HTTPS uniquement. L'exception « http://localhost » n'existe que dans les compilations Debug.
    static func isAllowed(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return false }
        if url.scheme == "https" { return true }
        #if DEBUG
        return url.scheme == "http" && host == "localhost"
        #else
        return false
        #endif
    }

    /// Session éphémère : ni cookies, ni cache, ni identifiants enregistrés, aucune attente de connectivité.
    static func makeSessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        return configuration
    }
}
