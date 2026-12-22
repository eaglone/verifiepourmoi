import Foundation

/// Numéro de version des règles « AAAA.M.N » (ex. « 2026.12.1 »). Strict : seuls des chiffres et deux points.
/// Comparable numériquement (« 2026.12.10 » > « 2026.12.9 »).
nonisolated struct RulesVersion: Comparable, Equatable, Sendable {
    let raw: String
    private let parts: [Int]

    init?(_ raw: String) {
        guard raw.utf8.count <= 20 else { return nil }
        let pieces = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 3 else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.utf8.count <= 6, piece.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
                  let number = Int(piece) else { return nil }
            numbers.append(number)
        }
        self.raw = raw
        self.parts = numbers
    }

    static func < (lhs: RulesVersion, rhs: RulesVersion) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

nonisolated enum RulesPayloadError: Error, Equatable {
    case malformed
    /// Champ inconnu : l'ensemble de la mise à jour est refusé (le serveur parle un format que cette app ne comprend pas).
    case unknownField(String)
    case unknownKind(String)
    case invalidValue(String)
    case tooLarge
}

/// Entrée du manifeste signé : une version et l'empreinte SHA-256 de son JSON canonique.
nonisolated struct RulesManifest: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let version: RulesVersion
        let sha256: String
    }

    let latest: RulesVersion
    let entries: [Entry]

    /// Cherche l'entrée d'une version.
    func entry(for version: RulesVersion) -> Entry? { entries.first { $0.version == version } }

    /// Lecture stricte du `payload` (déjà vérifié) d'un manifeste.
    static func parse(_ payload: JSONValue) throws -> RulesManifest {
        guard let object = payload.objectValue else { throw RulesPayloadError.malformed }
        for key in object.keys where !["generated_on", "latest", "versions"].contains(key) {
            throw RulesPayloadError.unknownField(key)
        }
        guard let latestRaw = object["latest"]?.stringValue, let latest = RulesVersion(latestRaw),
              case .array(let items)? = object["versions"], items.count <= 200
        else { throw RulesPayloadError.malformed }

        var entries: [Entry] = []
        for item in items {
            guard let entry = item.objectValue, Set(entry.keys) == ["version", "sha256"],
                  let versionRaw = entry["version"]?.stringValue, let version = RulesVersion(versionRaw),
                  let sha = entry["sha256"]?.stringValue?.lowercased(), isHex64(sha)
            else { throw RulesPayloadError.malformed }
            entries.append(Entry(version: version, sha256: sha))
        }
        guard entries.contains(where: { $0.version == latest }) else { throw RulesPayloadError.malformed }
        return RulesManifest(latest: latest, entries: entries)
    }

    private static func isHex64(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }
}

/// Règles décodées : uniquement des données d'organismes. Aucun code, aucune expression régulière venant du serveur.
nonisolated struct RulesPayload: Sendable {
    let version: RulesVersion
    let organizations: [Organization]

    static let maxOrganizations = 300
    static let maxListCount = 100
    static let maxStringLength = 200

    /// Correspondance entre les `kind` du serveur et ceux du moteur. Toute autre valeur refuse la mise à jour :
    /// mieux vaut garder les règles actuelles qu'interpréter un type inconnu.
    static func kind(from raw: String) -> OrganizationKind? {
        switch raw {
        case "bank": .bank
        case "delivery", "postal": .delivery
        case "administration", "tax_authority": .administration
        case "toll": .toll
        case "test": .other
        default: nil
        }
    }

    /// Lecture stricte du `payload` (déjà vérifié par signature). Tout champ inconnu ⇒ erreur.
    static func parse(_ payload: JSONValue) throws -> RulesPayload {
        guard let object = payload.objectValue else { throw RulesPayloadError.malformed }
        for key in object.keys where !["version", "created_on", "organizations"].contains(key) {
            throw RulesPayloadError.unknownField(key)
        }
        guard let versionRaw = object["version"]?.stringValue, let version = RulesVersion(versionRaw),
              object["created_on"]?.stringValue != nil,
              case .array(let items)? = object["organizations"]
        else { throw RulesPayloadError.malformed }
        guard items.count <= maxOrganizations else { throw RulesPayloadError.tooLarge }

        var seenIDs = Set<String>()
        var organizations: [Organization] = []
        for item in items {
            let organization = try parseOrganization(item)
            guard seenIDs.insert(organization.id).inserted else { throw RulesPayloadError.invalidValue("id") }
            organizations.append(organization)
        }
        return RulesPayload(version: version, organizations: organizations)
    }

    private static func parseOrganization(_ value: JSONValue) throws -> Organization {
        guard let object = value.objectValue else { throw RulesPayloadError.malformed }
        for key in object.keys where !["id", "kind", "mentions", "brandTokens", "officialDomains"].contains(key) {
            throw RulesPayloadError.unknownField(key)
        }
        guard let id = object["id"]?.stringValue, isValidID(id),
              let kindRaw = object["kind"]?.stringValue
        else { throw RulesPayloadError.malformed }
        guard let kind = kind(from: kindRaw) else { throw RulesPayloadError.unknownKind(kindRaw) }

        let mentions = try strings(object["mentions"], field: "mentions")
        let tokens = try strings(object["brandTokens"], field: "brandTokens")
        let domains = try strings(object["officialDomains"], field: "officialDomains")
        guard !domains.isEmpty else { throw RulesPayloadError.invalidValue("officialDomains") }

        // Les domaines doivent être en minuscules et déjà en punycode (ASCII) : aucune conversion silencieuse.
        for domain in domains where !isValidDomain(domain) { throw RulesPayloadError.invalidValue("officialDomains") }

        var words: [String] = []
        var phrases: [String] = []
        for mention in mentions {
            let normalized = TextNormalizer.normalize(mention)
            guard !normalized.isEmpty else { throw RulesPayloadError.invalidValue("mentions") }
            if normalized.utf8.allSatisfy({ (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) }) {
                words.append(normalized)
            } else {
                phrases.append(normalized)
            }
        }
        let normalizedTokens = tokens.map { TextNormalizer.normalize($0) }.filter { !$0.isEmpty }

        return Organization(
            id: id, kind: kind,
            mentions: TermSet(words: words, phrases: phrases),
            brandTokens: normalizedTokens,
            officialDomains: Set(domains)
        )
    }

    private static func strings(_ value: JSONValue?, field: String) throws -> [String] {
        guard case .array(let items)? = value, items.count <= maxListCount else { throw RulesPayloadError.invalidValue(field) }
        return try items.map {
            guard let text = $0.stringValue, !text.isEmpty, text.count <= maxStringLength else {
                throw RulesPayloadError.invalidValue(field)
            }
            return text
        }
    }

    private static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 64
            && id.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D || $0 == 0x5F }
    }

    /// Nom de domaine ASCII minuscule, au moins deux libellés, libellés de 1 à 63 caractères sans tiret en bord.
    static func isValidDomain(_ domain: String) -> Bool {
        guard domain.utf8.count <= 253 else { return false }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard !label.isEmpty, label.utf8.count <= 63, label.first != "-", label.last != "-",
                  label.utf8.allSatisfy({ (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D })
            else { return false }
        }
        return true
    }
}
