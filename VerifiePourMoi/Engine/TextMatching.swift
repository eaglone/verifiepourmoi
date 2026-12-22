import Foundation

/// Expression régulière compilée une seule fois (champ `static let`) puis réutilisée.
/// NSRegularExpression est immuable après création et sûre à utiliser depuis plusieurs threads.
nonisolated final class CompiledRegex: @unchecked Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String, options: NSRegularExpression.Options = []) {
        // Les motifs sont des constantes du code : une erreur ici est une erreur de programmation.
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Motif invalide : \(pattern)")
        }
    }

    func isMatch(in text: String, range: NSRange) -> Bool {
        regex.firstMatch(in: text, options: [], range: range) != nil
    }

    /// Premier groupe capturant de chaque correspondance.
    func captureStrings(in text: String, range: NSRange, limit: Int = .max) -> [String] {
        let ns = text as NSString
        var results: [String] = []
        regex.enumerateMatches(in: text, options: [], range: range) { match, _, stop in
            guard let match, match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return }
            results.append(ns.substring(with: match.range(at: 1)))
            if results.count >= limit { stop.pointee = true }
        }
        return results
    }

    func matchedStrings(in text: String, range: NSRange, limit: Int = .max) -> [String] {
        let ns = text as NSString
        var results: [String] = []
        regex.enumerateMatches(in: text, options: [], range: range) { match, _, stop in
            guard let match else { return }
            results.append(ns.substring(with: match.range))
            if results.count >= limit { stop.pointee = true }
        }
        return results
    }
}

/// Ensemble de termes déjà normalisés (minuscules, sans accents).
/// - `words` : mots entiers, recherchés dans l'ensemble de mots du contexte (accès direct).
/// - `phrases` : expressions ou débuts de mot (« immediat » trouve « immediatement »),
///   regroupées dans UNE seule regex compilée à la création.
nonisolated struct TermSet: Sendable {
    let words: Set<String>
    private let phraseRegex: CompiledRegex?

    init(words: [String] = [], phrases: [String] = []) {
        self.words = Set(words)
        if phrases.isEmpty {
            phraseRegex = nil
        } else {
            let alternation = phrases.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            // Début de mot obligatoire, fin libre.
            phraseRegex = CompiledRegex("(?<![a-z0-9])(?:\(alternation))")
        }
    }

    func matches(_ context: AnalysisContext) -> Bool {
        if !words.isEmpty, !words.isDisjoint(with: context.words) { return true }
        return phraseRegex?.isMatch(in: context.normalized, range: context.fullRange) ?? false
    }
}

nonisolated enum TextNormalizer {
    /// Caractères invisibles ou de contrôle de direction souvent utilisés pour tromper la lecture.
    static func isHiddenControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF, 0x00AD: true
        default: false
        }
    }

    /// Normalisation unique : minuscules, sans accents, apostrophes unifiées, espaces réduits,
    /// caractères invisibles retirés.
    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        var output = String.UnicodeScalarView()
        output.reserveCapacity(folded.unicodeScalars.count)
        var previousWasSpace = true
        for scalar in folded.unicodeScalars {
            if isHiddenControl(scalar) { continue }
            if scalar == "\u{2019}" || scalar == "\u{2018}" || scalar == "`" {
                output.append("'")
                previousWasSpace = false
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !previousWasSpace { output.append(" ") }
                previousWasSpace = true
            } else {
                output.append(scalar)
                previousWasSpace = false
            }
        }
        var result = String(output)
        if result.hasSuffix(" ") { result.removeLast() }
        return result
    }

    /// Mots (lettres et chiffres) du texte normalisé.
    static func words(in normalized: String) -> Set<String> {
        var set = Set<String>()
        for part in normalized.split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
            set.insert(String(part))
        }
        return set
    }
}
