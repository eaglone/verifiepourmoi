import Foundation

/// Résultat de l'analyse d'un numéro de téléphone. Ne jamais journaliser ces valeurs.
nonisolated struct PhoneInfo: Sendable, Equatable {
    /// Format international sans espaces (« +33162123456 »).
    let e164: String
    /// Numéro d'une tranche réservée au démarchage commercial.
    let isTelemarketing: Bool
    /// Numéro surtaxé (08 9x).
    let isPremium: Bool
    /// Numéro étranger d'une origine souvent utilisée par les appels « une sonnerie » (rappel surtaxé).
    let isSuspiciousInternational: Bool
}

nonisolated enum PhoneNumberAnalyzer {
    /// Tranches réservées au démarchage : voir `TelemarketingRanges` (partagé avec l'extension d'appels).
    static let telemarketingPrefixes = TelemarketingRanges.prefixes

    /// Indicatifs de pays souvent à l'origine d'appels « une sonnerie » (Wangiri). Indice faible, jamais une preuve.
    static let wangiriCountryCodes: Set<String> = [
        "222", "223", "224", "225", "226", "227", "228", "229", "235", "236", "237", "240", "241", "242", "243", "257"
    ]

    /// Formes reconnues dans un texte : numéros français, puis numéros internationaux (+ ou 00).
    static let frenchRegex = CompiledRegex(#"(?<!\d)(?:\+33|0033|0)\s?[1-9](?:[\s.\-]?\d{2}){4}(?!\d)"#)
    static let internationalRegex = CompiledRegex(#"(?<![\d+])(?:\+|00)(?!33)[1-9]\d{0,2}[\s.\-]?\d(?:[\s.\-]?\d){6,11}(?!\d)"#)

    /// Normalise vers un format international (« +33… »). Retourne nil si ce n'est pas un numéro plausible.
    static func normalize(_ raw: String) -> String? {
        var text = raw.replacingOccurrences(of: "(0)", with: "")
        let hasPlus = text.contains("+")
        text = text.filter(\.isNumber)
        guard !text.isEmpty else { return nil }

        let digits: String
        if hasPlus {
            digits = text
        } else if text.hasPrefix("00") {
            digits = String(text.dropFirst(2))
        } else if text.hasPrefix("0"), text.count == 10 {
            digits = "33" + text.dropFirst()
        } else {
            return nil
        }
        guard (8...15).contains(digits.count) else { return nil }
        return "+" + digits
    }

    static func info(for raw: String) -> PhoneInfo? {
        guard let e164 = normalize(raw) else { return nil }
        let digits = String(e164.dropFirst())

        var telemarketing = false
        var premium = false
        var suspiciousInternational = false

        if digits.hasPrefix("33") {
            let national = digits.dropFirst(2)
            if national.count == 9, let prefix = Int64(national.prefix(3)) {
                telemarketing = telemarketingPrefixes.contains(prefix)
            }
            // 08 9x : numéros surtaxés.
            premium = national.count == 9 && national.hasPrefix("89")
        } else {
            telemarketing = TelemarketingRanges.isOverseas(digits)
            suspiciousInternational = wangiriCountryCodes.contains(String(digits.prefix(3)))
        }
        return PhoneInfo(e164: e164, isTelemarketing: telemarketing, isPremium: premium,
                         isSuspiciousInternational: suspiciousInternational)
    }

    /// Tous les numéros trouvés dans un texte, sans doublon.
    static func extract(from text: String, range: NSRange) -> [PhoneInfo] {
        let raws = frenchRegex.matchedStrings(in: text, range: range, limit: 20)
            + internationalRegex.matchedStrings(in: text, range: range, limit: 20)
        var seen = Set<String>()
        return raws.compactMap { info(for: $0) }.filter { seen.insert($0.e164).inserted }
    }
}
