import Foundation

/// Tout ce qui est calculé UNE seule fois à partir du texte, puis partagé par toutes les règles.
/// Contient des données personnelles : ne jamais le journaliser.
nonisolated struct AnalysisContext: Sendable {
    let original: String
    /// Minuscules, sans accents, espaces réduits.
    let normalized: String
    /// Texte normalisé sans aucun espace : détecte les mots coupés volontairement (« livr aison »).
    let compact: String
    /// Mots utiles du texte normalisé.
    let words: Set<String>
    let inputType: InputType
    /// Organismes connus pour cette analyse (règles embarquées + liste serveur vérifiée).
    let catalog: OrganizationCatalog
    let links: [LinkInfo]
    /// Domaines des adresses d'expéditeur (courriel) ; vide si le texte n'en contient pas.
    let senders: [LinkInfo]
    let phoneNumbers: [String]
    /// Numéros (français ou internationaux) analysés : démarchage, surtaxe, origine à risque.
    let phoneInfos: [PhoneInfo]
    /// Organismes explicitement nommés dans le texte.
    fileprivate(set) var organizations: [Organization]
    let hasHiddenCharacters: Bool
    let wasTruncated: Bool
    let fullRange: NSRange

    var hasLink: Bool { !links.isEmpty }
    /// Lien qui ne correspond à aucun organisme connu : un lien officiel ne doit pas, à lui seul, alerter.
    var hasUnofficialLink: Bool { links.contains { !$0.isKnownOfficial } }

    func has(_ terms: TermSet) -> Bool { terms.matches(self) }
}

nonisolated enum ContextBuilder {
    /// Au-delà, le texte est tronqué : borne le temps de traitement (un SMS ou un courriel n'atteint jamais cette taille).
    static let maxCharacters = 20_000

    private static let phoneRegex = CompiledRegex(#"(?<!\d)(?:\+33|0033|0)\s?[1-9](?:[\s.\-]?\d{2}){4}(?!\d)"#)

    static func build(text: String, inputType: InputType, catalog: OrganizationCatalog = .embedded) -> AnalysisContext {
        let truncated = text.count > maxCharacters
        let original = truncated ? String(text.prefix(maxCharacters)) : text
        let hidden = original.unicodeScalars.contains(where: TextNormalizer.isHiddenControl)

        let normalized = Perf.measure("normalisation") { TextNormalizer.normalize(original) }
        let originalRange = NSRange(location: 0, length: (original as NSString).length)
        let normalizedRange = NSRange(location: 0, length: (normalized as NSString).length)

        let links = LinkAnalyzer.extract(from: original, range: originalRange, catalog: catalog)
        let senders = LinkAnalyzer.extractSenders(from: original, range: originalRange, catalog: catalog)
        let phones = phoneRegex.matchedStrings(in: original, range: originalRange, limit: 20)

        var context = AnalysisContext(
            original: original,
            normalized: normalized,
            compact: normalized.filter { $0 != " " },
            words: TextNormalizer.words(in: normalized),
            inputType: inputType,
            catalog: catalog,
            links: links,
            senders: senders,
            phoneNumbers: phones,
            phoneInfos: PhoneNumberAnalyzer.extract(from: original, range: originalRange),
            organizations: [],
            hasHiddenCharacters: hidden,
            wasTruncated: truncated,
            fullRange: normalizedRange
        )
        context.organizations = catalog.organizations.filter { context.has($0.mentions) }
        return context
    }
}
