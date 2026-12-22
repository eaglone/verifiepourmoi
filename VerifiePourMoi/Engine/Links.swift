import Foundation

/// Résultat de l'analyse d'une adresse Internet. Ne jamais journaliser ces valeurs.
nonisolated struct LinkInfo: Sendable, Equatable {
    /// Nom d'hôte en minuscules, sans port.
    let host: String
    /// Domaine enregistrable : ce qui appartient réellement à son propriétaire
    /// (`impots.gouv.fr.exemple.net` → `exemple.net`).
    let registrableDomain: String
    let isIPAddress: Bool
    let isShortener: Bool
    let hasDeceptiveCharacters: Bool
    let looksRandomlyGenerated: Bool
    /// Vrai si le domaine enregistrable est celui d'un organisme connu.
    let isKnownOfficial: Bool
}

nonisolated enum LinkAnalyzer {
    private static let urlRegex = CompiledRegex(
        #"https?://[^\s<>"']+|(?<![@\w./-])(?:www\.)?[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)*\.(?:com|net|org|info|top|xyz|fr|icu|online|site|shop|cc|co|link|click|live|buzz|vip|ly|gl|is|me)\b(?:/[^\s<>"']*)?"#,
        options: [.caseInsensitive]
    )

    /// Suffixes publics à plusieurs niveaux : le domaine enregistrable compte alors un niveau de plus.
    /// Liste volontairement courte (pas de liste publique complète embarquée).
    static let multiLabelSuffixes: Set<String> = [
        "gouv.fr", "asso.fr", "com.fr", "nom.fr", "co.uk", "org.uk", "gov.uk", "ac.uk",
        "com.au", "co.jp", "com.br", "co.za", "com.tr", "com.cn", "co.in", "com.mx"
    ]

    static let shorteners: Set<String> = [
        "bit.ly", "tinyurl.com", "t.co", "is.gd", "cutt.ly", "ow.ly", "shorturl.at",
        "rebrand.ly", "tiny.cc", "goo.gl", "buff.ly", "rb.gy", "lnkd.in", "t.ly", "s.id"
    ]

    static let maxLinks = 200

    /// Extensions peu coûteuses, très utilisées par les faux sites. Ne prouve rien seule : indice faible.
    static let cheapTLDs: Set<String> = [
        "site", "top", "xyz", "icu", "online", "shop", "click", "buzz", "vip", "live", "link", "cc", "cfd", "sbs", "rest", "store", "today"
    ]

    // MARK: - Adresses d'expéditeur

    /// Adresse de courriel précédée d'une étiquette d'en-tête (« De : », « From : », « Répondre à : »…).
    private static let labeledSenderRegex = CompiledRegex(
        #"(?:\bde|\bfrom|exp[ée]diteur|r[ée]pondre\s*[àa]|reply-to|sender|envoy[ée]\s*par)\s*:?\s*(?:[^\n<@]{0,60}<)?[a-z0-9._%+\-]+@([a-z0-9\-]+(?:\.[a-z0-9\-]+)+)"#,
        options: [.caseInsensitive]
    )
    private static let anyEmailRegex = CompiledRegex(
        #"[a-z0-9._%+\-]+@([a-z0-9\-]+(?:\.[a-z0-9\-]+)+)"#,
        options: [.caseInsensitive]
    )

    /// Domaines des adresses d'expéditeur trouvées dans le texte (courriel collé ou capture d'écran).
    /// Les adresses étiquetées comme expéditeur sont prioritaires ; à défaut, toutes les adresses du texte.
    static func extractSenders(from text: String, range: NSRange, catalog: OrganizationCatalog = .embedded) -> [LinkInfo] {
        var domains = labeledSenderRegex.captureStrings(in: text, range: range, limit: 10)
        if domains.isEmpty { domains = anyEmailRegex.captureStrings(in: text, range: range, limit: 10) }
        var seen = Set<String>()
        return domains.compactMap { domain in
            guard let info = parse(domain, catalog: catalog), seen.insert(info.host).inserted else { return nil }
            return info
        }
    }

    static func extract(from text: String, range: NSRange, catalog: OrganizationCatalog = .embedded) -> [LinkInfo] {
        let raws = urlRegex.matchedStrings(in: text, range: range, limit: maxLinks)
        var seen = Set<String>()
        var result: [LinkInfo] = []
        for raw in raws {
            guard let info = parse(raw, catalog: catalog), seen.insert(info.host).inserted else { continue }
            result.append(info)
        }
        return result
    }

    static func parse(_ raw: String, catalog: OrganizationCatalog = .embedded) -> LinkInfo? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}»\"'"))
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        let host = URLComponents(string: withScheme)?.host ?? manualHost(of: withScheme)
        guard var h = host?.lowercased(), !h.isEmpty else { return nil }
        if h.hasSuffix(".") { h.removeLast() }
        if h.hasPrefix("[") { h = h.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }

        let isIP = isIPAddress(h)
        let registrable = isIP ? h : registrableDomain(of: h)
        let official = catalog.isOfficial(host: h, registrable: registrable)
        return LinkInfo(
            host: h,
            registrableDomain: registrable,
            isIPAddress: isIP,
            isShortener: shorteners.contains(registrable),
            hasDeceptiveCharacters: hasDeceptiveCharacters(h),
            looksRandomlyGenerated: !isIP && looksRandom(registrable),
            isKnownOfficial: official
        )
    }

    /// Solution de repli quand URLComponents refuse l'adresse (caractères non ASCII, par exemple).
    private static func manualHost(of urlString: String) -> String? {
        guard let schemeEnd = urlString.range(of: "://") else { return nil }
        let rest = urlString[schemeEnd.upperBound...]
        let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let afterUser = authority.split(separator: "@").last ?? authority
        let host = afterUser.split(separator: ":").first ?? afterUser
        return String(host)
    }

    static func isIPAddress(_ host: String) -> Bool {
        if host.contains(":") { return host.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." } }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) }
    }

    static func registrableDomain(of host: String) -> String {
        // Liste complète des suffixes publics pour les hôtes ASCII ; repli sur la liste courte sinon.
        if host.utf8.allSatisfy({ $0 < 128 }), let list = PublicSuffixList.shared,
           let registrable = list.registrableDomain(of: host) {
            return registrable
        }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        let take = multiLabelSuffixes.contains(lastTwo) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    /// Punycode, caractères non ASCII ou mélange d'alphabets (cyrillique, grec) dans le nom d'hôte.
    static func hasDeceptiveCharacters(_ host: String) -> Bool {
        if host.contains("xn--") { return true }
        return host.unicodeScalars.contains { !$0.isASCII }
    }

    /// Nom de domaine à l'aspect généré aléatoirement : lettres et chiffres alternés (ex. « hni8u5p »).
    static func looksRandom(_ registrable: String) -> Bool {
        guard let name = registrable.split(separator: ".").first, name.count >= 5 else { return false }
        var transitions = 0
        var previous: Bool?
        for ch in name where ch.isLetter || ch.isNumber {
            let isDigit = ch.isNumber
            if let p = previous, p != isDigit { transitions += 1 }
            previous = isDigit
        }
        return transitions >= 3
    }

    /// Le nom d'hôte évoque-t-il la marque d'un organisme (sans en être le domaine officiel) ?
    static func imitates(_ organization: Organization, host: String, registrable: String) -> Bool {
        if organization.owns(host: host, registrable: registrable) { return false }
        let flat = host.filter { $0.isLetter || $0.isNumber }
        let parts = host.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        for token in organization.brandTokens {
            if token.count >= 6 {
                if flat.contains(token) { return true }
            } else if parts.contains(token) {
                return true
            }
        }
        // Un domaine officiel utilisé comme simple sous-domaine d'un autre site.
        return organization.officialDomains.contains { host.contains($0) }
    }
}
