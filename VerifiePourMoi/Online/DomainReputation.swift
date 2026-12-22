import Foundation

/// Calcul de l'empreinte envoyée au serveur. Seuls 4 caractères d'un hachage SHA-256 quittent l'appareil.
nonisolated enum DomainHash {
    static let prefixLength = 4

    /// Domaine enregistrable (eTLD+1, minuscules, punycode) d'un hôte, ou nil s'il ne faut RIEN interroger :
    /// adresse IP, hôte invalide, suffixe public seul, liste des suffixes indisponible.
    static func registrableDomain(forHost host: String, list: PublicSuffixList? = .shared) -> String? {
        guard let list, let ascii = IDNA.toASCII(host), !LinkAnalyzer.isIPAddress(ascii),
              let registrable = list.registrableDomain(of: ascii),
              RulesPayload.isValidDomain(registrable)
        else { return nil }
        return registrable
    }

    /// SHA-256 du domaine enregistrable, en hexadécimal minuscule.
    static func hash(of registrableDomain: String) -> String {
        Hashing.sha256Hex(registrableDomain)
    }

    /// Les 4 premiers caractères du hachage : la seule donnée envoyée pour une recherche.
    static func prefix(ofHash hash: String) -> String {
        String(hash.prefix(prefixLength))
    }

    static func isValidPrefix(_ prefix: String) -> Bool {
        prefix.utf8.count == prefixLength && prefix.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    static func isValidHash(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }
}

nonisolated enum ReputationCategory: String, Sendable {
    case phishing
    case fakeParcel = "fake_parcel"
    case fakeRefund = "fake_refund"
    case other
}

nonisolated struct ReputationEntry: Equatable, Sendable {
    let hash: String
    let category: ReputationCategory
    /// 1 à 3.
    let confidence: Int
    let date: String
}

nonisolated enum ReputationParser {
    static let maxEntries = 1000

    /// Réponse `{"prefix": "...", "entries": [...]}`. La réponse n'est PAS signée : elle ne sert qu'à AJOUTER de la
    /// prudence, jamais à rassurer. Toute entrée mal formée est ignorée ; un préfixe différent de celui demandé
    /// invalide la réponse entière.
    static func parse(_ data: Data, expectedPrefix: String) -> [ReputationEntry]? {
        guard let value = try? CanonicalJSON.parse(data), let object = value.objectValue,
              object["prefix"]?.stringValue == expectedPrefix,
              case .array(let items)? = object["entries"], items.count <= maxEntries
        else { return nil }

        var entries: [ReputationEntry] = []
        for item in items {
            guard let entry = item.objectValue,
                  let hash = entry["hash"]?.stringValue?.lowercased(), DomainHash.isValidHash(hash),
                  hash.hasPrefix(expectedPrefix),
                  case .integer(let confidence)? = entry["confidence"], (1...3).contains(confidence),
                  let date = entry["date"]?.stringValue, date.utf8.count <= 10
            else { continue }
            let category = entry["category"]?.stringValue.flatMap(ReputationCategory.init(rawValue:)) ?? .other
            entries.append(ReputationEntry(hash: hash, category: category, confidence: Int(confidence), date: date))
        }
        return entries
    }
}

nonisolated protocol RemoteRiskAnalysisService: Sendable {
    func reputation(forHost host: String) async -> ReputationEntry?
}

/// Recherche de réputation par préfixe de hachage (k-anonymat). Le hachage complet n'est comparé qu'ici, en local.
///
/// Garanties (et limites) :
/// - 4 caractères hexadécimaux d'un hachage sont envoyés ; jamais l'URL, le chemin, le port, le texte ni une IP.
/// - Le serveur voit tout de même l'adresse IP de l'appareil (réseau) : le k-anonymat protège le domaine testé, pas l'IP.
/// - Réponses gardées en mémoire seulement, durée limitée, jamais écrites sur disque ni journalisées.
/// - Toute erreur (réseau, 429, 5xx) = aucun résultat, sans nouvelle tentative, et une courte pause avant de réessayer.
actor DomainReputationService: RemoteRiskAnalysisService {
    static let cacheLifetime: TimeInterval = 15 * 60
    static let failureCooldown: TimeInterval = 60
    static let maxCachedPrefixes = 256

    private let client: (any ServerClient)?
    private let isEnabled: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private var cache: [String: (entries: [ReputationEntry], expires: Date)] = [:]
    private var inFlight: [String: Task<[ReputationEntry]?, Never>] = [:]
    private var pausedUntil: Date?

    init(client: (any ServerClient)?, isEnabled: @escaping @Sendable () -> Bool, now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.isEnabled = isEnabled
        self.now = now
    }

    /// Entrée de réputation d'un hôte, ou nil (désactivé, inconnu, erreur : l'analyse locale suffit).
    func reputation(forHost host: String) async -> ReputationEntry? {
        guard isEnabled(), client != nil,
              let registrable = DomainHash.registrableDomain(forHost: host)
        else { return nil }
        let hash = DomainHash.hash(of: registrable)
        guard let entries = await entries(forPrefix: DomainHash.prefix(ofHash: hash)) else { return nil }
        return entries.filter { $0.hash == hash }.max { $0.confidence < $1.confidence }
    }

    /// Vide le cache (ex. quand l'utilisateur désactive la vérification en ligne).
    func clearCache() {
        cache.removeAll()
    }

    private func entries(forPrefix prefix: String) async -> [ReputationEntry]? {
        let current = now()
        if let cached = cache[prefix], cached.expires > current { return cached.entries }
        if let pausedUntil, pausedUntil > current { return nil }
        if let task = inFlight[prefix] { return await task.value }
        guard let client else { return nil }

        let task = Task<[ReputationEntry]?, Never> {
            guard let data = try? await client.domainLookup(prefix: prefix) else { return nil }
            return ReputationParser.parse(data, expectedPrefix: prefix)
        }
        inFlight[prefix] = task
        let result = await task.value
        inFlight[prefix] = nil

        if let result {
            if cache.count >= Self.maxCachedPrefixes { cache.removeAll() }
            cache[prefix] = (result, now().addingTimeInterval(Self.cacheLifetime))
        } else {
            pausedUntil = now().addingTimeInterval(Self.failureCooldown)
        }
        return result
    }
}
