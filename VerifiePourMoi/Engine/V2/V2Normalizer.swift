import Foundation

// Normalisation défensive du contenu non fiable (portage de normalize.ts).
// Aucune résolution DNS, aucune requête : analyse purement lexicale. Les indices (UTF-16) suivent ceux de JavaScript.

nonisolated struct V2ExtractedURL: Sendable, Equatable {
    var raw: String
    var host: String
    var unicodeHost: String
    var registrableDomain: String?
    var subdomain: String
    var publicSuffix: String?
    var isIp: Bool
    var fromQr: Bool
    var flags: [String]
}

nonisolated struct V2NormalizedInput: Sendable {
    var folded: String
    var deobf: String
    /// Variante où « 1 » devient « l » (confusion OCR fréquente) : le moteur teste les deux lectures.
    var deobfAlt: String
    var flags: [String: Int]
    var urls: [V2ExtractedURL]
    var phones: [String]
    var truncated: Bool
    /// 0 (très bruité) – 1 (propre) : sert à pondérer la confiance.
    var quality: Double
}

// MARK: - Aides sur les expressions régulières

nonisolated enum V2Rx {
    /// Les motifs de ce fichier sont des constantes validées par les tests : un échec est une erreur de programmation.
    static func make(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
        } catch {
            preconditionFailure("Motif invalide : \(pattern)")
        }
    }

    static func fullRange(_ text: NSString) -> NSRange { NSRange(location: 0, length: text.length) }

    static func count(_ regex: NSRegularExpression, in text: String) -> Int {
        regex.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    static func test(_ regex: NSRegularExpression, in text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static func matches(_ regex: NSRegularExpression, in text: String) -> [String] {
        let ns = text as NSString
        return regex.matches(in: text, range: fullRange(ns)).map { ns.substring(with: $0.range) }
    }

    /// Remplacement par fermeture (équivalent de `String.replace(regex, fn)` de JavaScript).
    static func replace(_ regex: NSRegularExpression, in text: String, with transform: (NSTextCheckingResult, NSString) -> String) -> String {
        let ns = text as NSString
        let found = regex.matches(in: text, range: fullRange(ns))
        guard !found.isEmpty else { return text }
        var output = ""
        var cursor = 0
        for match in found {
            output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += transform(match, ns)
            cursor = match.range.location + match.range.length
        }
        output += ns.substring(from: cursor)
        return output
    }

    static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: fullRange(ns), withTemplate: template)
    }
}

// MARK: - Normalisation

nonisolated enum V2Normalizer {
    private static let invisibleClass = "\\p{Cf}\\u00AD\\u034F\\u115F\\u1160\\u17B4\\u17B5\\u180E\\u3164"
    private static let invisibleInsideWord = V2Rx.make("(?<=\\p{L})[\(invisibleClass)]+(?=\\p{L})")
    private static let invisibleAll = V2Rx.make("[\(invisibleClass)]")
    private static let unusualSpace = V2Rx.make("[\\p{Zs}\\u2028\\u2029\\t](?<! )")
    private static let anySpace = V2Rx.make("[\\p{Zs}\\u2028\\u2029\\t]")
    private static let controlChars = V2Rx.make("\\p{Cc}")
    private static let multiSpace = V2Rx.make(" {2,}")
    private static let letterWords = V2Rx.make("[\\p{L}\\p{M}]+")
    private static let marks = V2Rx.make("\\p{M}+")
    private static let latin = V2Rx.make("^\\p{Script=Latin}$")
    private static let cyrillic = V2Rx.make("^\\p{Script=Cyrillic}$")
    private static let greek = V2Rx.make("^\\p{Script=Greek}$")
    private static let separatedRuns = V2Rx.make("(?<![\\p{L}\\p{N}])(?:\\p{L}[.\\-_* ]){3,}\\p{L}(?![\\p{L}\\p{N}])")
    private static let separators = V2Rx.make("[.\\-_* ]")
    private static let leetCandidates = V2Rx.make("(?<![\\p{L}\\p{N}])[\\p{L}\\p{N}@$]{4,}(?![\\p{L}\\p{N}])")
    private static let anyLetter = V2Rx.make("\\p{L}")
    private static let oddChars = V2Rx.make("[0-9@$]")
    private static let stretched = V2Rx.make("(\\p{L})\\1{2,}")
    private static let oneBesideLetter = V2Rx.make("(?<=\\p{L})1|1(?=\\p{L})")
    private static let whitespaceRun = V2Rx.make("\\s+")

    private static let defang: [(NSRegularExpression, String)] = [
        (V2Rx.make("\\bh(?:xx|tt)p(s?):\\/\\/", caseInsensitive: true), "http$1://"),
        (V2Rx.make("\\bhxxp(s?)\\b", caseInsensitive: true), "http$1"),
        (V2Rx.make("\\[\\s*\\.\\s*\\]|\\(\\s*\\.\\s*\\)|\\[\\s*dot\\s*\\]|\\(\\s*dot\\s*\\)|\\{\\s*dot\\s*\\}", caseInsensitive: true), "."),
        (V2Rx.make("\\[\\s*:\\s*\\]"), ":"),
        (V2Rx.make("\\[\\s*\\/\\s*\\]"), "/"),
    ]
    private static let plainScheme = V2Rx.make("^https?:\\/\\/$", caseInsensitive: true)
    private static let urlFinder = V2Rx.make(
        "(?:https?:\\/\\/|www\\.)[^\\s<>\"'`«»]+|(?<![@\\p{L}\\p{N}._-])(?:[\\p{L}\\p{N}](?:[\\p{L}\\p{N}-]{0,61}[\\p{L}\\p{N}])?\\.)+[\\p{L}]{2,24}(?::\\d{2,5})?(?:\\/[^\\s<>\"'`«»]*)?",
        caseInsensitive: true)
    private static let schemeStart = V2Rx.make("^(?:https?:\\/\\/|www\\.)", caseInsensitive: true)
    private static let nonASCII = V2Rx.make("[^\\x00-\\x7F]")
    private static let digitsAndDots = V2Rx.make("^\\d+(\\.\\d+)*$")

    /// Confusables courants (cyrillique, grec, variantes latines), identiques à ceux du moteur de référence.
    private static let confusables: [Character: String] = [
            "\u{430}": "a",
            "\u{432}": "b",
            "\u{435}": "e",
            "\u{451}": "e",
            "\u{43A}": "k",
            "\u{43C}": "m",
            "\u{43D}": "h",
            "\u{43E}": "o",
            "\u{440}": "p",
            "\u{441}": "c",
            "\u{442}": "t",
            "\u{443}": "y",
            "\u{445}": "x",
            "\u{456}": "i",
            "\u{458}": "j",
            "\u{455}": "s",
            "\u{501}": "d",
            "\u{261}": "g",
            "\u{4CF}": "l",
            "\u{4BB}": "h",
            "\u{51B}": "q",
            "\u{51D}": "w",
            "\u{410}": "A",
            "\u{412}": "B",
            "\u{415}": "E",
            "\u{41A}": "K",
            "\u{41C}": "M",
            "\u{41D}": "H",
            "\u{41E}": "O",
            "\u{420}": "P",
            "\u{421}": "C",
            "\u{422}": "T",
            "\u{425}": "X",
            "\u{406}": "I",
            "\u{408}": "J",
            "\u{405}": "S",
            "\u{3B1}": "a",
            "\u{3B5}": "e",
            "\u{3B9}": "i",
            "\u{3BF}": "o",
            "\u{3C1}": "p",
            "\u{3C5}": "u",
            "\u{3BD}": "v",
            "\u{3C7}": "x",
            "\u{3BA}": "k",
            "\u{3C4}": "t",
            "\u{391}": "A",
            "\u{392}": "B",
            "\u{395}": "E",
            "\u{397}": "H",
            "\u{399}": "I",
            "\u{39A}": "K",
            "\u{39C}": "M",
            "\u{39D}": "N",
            "\u{39F}": "O",
            "\u{3A1}": "P",
            "\u{3A4}": "T",
            "\u{3A7}": "X",
            "\u{396}": "Z",
            "\u{3A5}": "Y",
            "\u{131}": "i",
            "\u{1C0}": "l",
            "\u{217C}": "l",
            "\u{2170}": "i",
            "\u{A4F2}": "l",
            "\u{DF}": "ss",
    ]

    // MARK: Scripts et confusables

    /// Scripts présents dans un mot (latin, cyrillique, grec). Les lettres ASCII sont du latin : chemin rapide.
    private static func scripts(of word: String) -> Set<String> {
        var found = Set<String>()
        for character in word {
            if character.isASCII {
                if character.isLetter { found.insert("latin") }
                continue
            }
            let single = String(character)
            if V2Rx.test(latin, in: single) { found.insert("latin") }
            if V2Rx.test(cyrillic, in: single) { found.insert("cyrillic") }
            if V2Rx.test(greek, in: single) { found.insert("greek") }
        }
        return found
    }

    static func foldConfusables(_ text: String, flags: inout [String: Int]) -> String {
        var mixed = 0, folded = 0
        let result = V2Rx.replace(letterWords, in: text) { match, ns in
            let word = ns.substring(with: match.range)
            let scripts = scripts(of: word)
            // Un mot purement cyrillique/grec est une langue réelle ; seul le mélange de scripts est un signal.
            guard scripts.count >= 2, scripts.contains("latin") else { return word }
            mixed += 1
            return word.map { character -> String in
                if let replacement = confusables[character] { folded += 1; return replacement }
                return String(character)
            }.joined()
        }
        if mixed > 0 { flags["mixedScriptWords", default: 0] += mixed }
        if folded > 0 { flags["homoglyphsFolded", default: 0] += folded }
        return result
    }

    private static let leet: [Character: Character] = ["0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s"]

    static func deobfuscate(_ text: String, flags: inout [String: Int]) -> String {
        var out = text
        var runs = 0
        out = V2Rx.replace(separatedRuns, in: out) { match, ns in
            runs += 1
            return V2Rx.replace(separators, in: ns.substring(with: match.range), with: "")
        }
        if runs > 0 { flags["separatedLetterRuns", default: 0] += runs }
        var leetWords = 0
        out = V2Rx.replace(leetCandidates, in: out) { match, ns in
            let word = ns.substring(with: match.range)
            let letters = V2Rx.count(anyLetter, in: word)
            let odd = V2Rx.count(oddChars, in: word)
            if letters < 3 || odd == 0 || letters < odd { return word }
            leetWords += 1
            return String(word.map { leet[$0] ?? $0 })
        }
        if leetWords > 0 { flags["leetWords", default: 0] += leetWords }
        var stretchedCount = 0
        out = V2Rx.replace(stretched, in: out) { match, ns in
            stretchedCount += 1
            let letter = ns.substring(with: match.range(at: 1))
            return letter + letter
        }
        if stretchedCount > 0 { flags["stretchedLetters", default: 0] += stretchedCount }
        return out
    }

    private static let longDigitRun = V2Rx.make("\\d{41,}")

    /// Protection de l'appareil : une suite de plus de 40 chiffres (aucun numéro, IBAN ou code réel n'en contient autant)
    /// est ramenée à 40 avant la recherche des signaux. Sans cela, certaines expressions des règles (`\d+[ ,.]?\d*`)
    /// deviennent quadratiques et bloquent l'analyse plusieurs secondes sur une longue suite de chiffres.
    /// Écart volontaire avec le moteur de référence, sans effet sur les 294 cas communs.
    static func capDigitRuns(_ text: String) -> String {
        V2Rx.replace(longDigitRun, in: text) { match, ns in
            ns.substring(with: NSRange(location: match.range.location, length: 40))
        }
    }

    static func stripAccents(_ text: String) -> String {
        let decomposed = text.decomposedStringWithCanonicalMapping
        return V2Rx.replace(marks, in: decomposed, with: "").precomposedStringWithCanonicalMapping
    }

    // MARK: Téléphones

    private static let phoneFrIntl = V2Rx.make("(?<![\\d+])(?:\\+|00)\\s?33[\\s.\\-]?\\(?0?\\)?[1-9](?:[\\s.\\-]?\\d{2}){4}(?!\\d)")
    private static let phoneFrNat = V2Rx.make("(?<![\\d+])0[1-9](?:[\\s.\\-]?\\d{2}){4}(?!\\d)")
    private static let phoneIntl = V2Rx.make("(?<![\\d+])\\+(?!33)\\d{1,3}[\\s.\\-]?\\d(?:[\\s.\\-]?\\d){6,12}(?!\\d)")
    private static let e164 = V2Rx.make("^\\+[1-9]\\d{7,14}$")

    private static func digits(_ text: String) -> String { String(text.filter { $0.isASCII && $0.isNumber }) }

    static func extractPhones(_ text: String) -> [String] {
        var out: [String] = []
        func add(_ value: String) { if !out.contains(value) { out.append(value) } }
        for match in V2Rx.matches(phoneFrIntl, in: text) {
            var d = digits(match)
            if d.hasPrefix("00") { d.removeFirst(2) }
            if d.hasPrefix("330") { d = "33" + d.dropFirst(3) }
            add("+" + d)
        }
        for match in V2Rx.matches(phoneFrNat, in: text) { add("+33" + digits(match).dropFirst()) }
        for match in V2Rx.matches(phoneIntl, in: text) { add("+" + digits(match)) }
        return out.filter { V2Rx.test(e164, in: $0) }
    }

    static func isE164(_ value: String) -> Bool { V2Rx.test(e164, in: value) }

    /// Classement de numérotation minimal (plan de numérotation français).
    static func classifyNumber(_ e164: String?) -> String {
        guard let e164, isE164(e164) else { return "unknown" }
        guard e164.hasPrefix("+33") else { return "foreign" }
        let n = e164.dropFirst(3)
        guard let first = n.first else { return "unknown" }
        if first == "6" || first == "7" { return "fr_mobile" }
        if ("1"..."5").contains(first) { return "fr_geographic" }
        if first == "9" { return "fr_voip" }
        if n.hasPrefix("89") { return "fr_premium" }
        if first == "8" { return "fr_special" }
        return "unknown"
    }

    // MARK: URL

    private static let percentEscape = V2Rx.make("%[0-9a-f]{2}", caseInsensitive: true)
    private static let schemeColonSlash = V2Rx.make("^[a-z][a-z0-9+.-]*://", caseInsensitive: true)
    private static let trailing = V2Rx.make("[.,;:!?)\\]}»”’>]+$")
    private static let digitRun = V2Rx.make("\\d{4,}")
    private static let hyphen = V2Rx.make("-")

    /// Décode jusqu'à 3 fois (le pourcent-encodage multiple est un indice).
    private static func percentDecode(_ value: String, flags: inout [String]) -> String {
        var current = value
        for i in 0..<3 {
            guard V2Rx.test(percentEscape, in: current) else { break }
            guard let next = current.removingPercentEncoding else { flags.append("invalid_percent_encoding"); break }
            if next == current { break }
            if i >= 1 { flags.append("multiple_encoding") }
            flags.append("percent_encoded")
            current = next
        }
        return current
    }

    static func analyzeURL(_ candidate: String, fromQr: Bool) -> V2ExtractedURL? {
        var flags: [String] = []
        var raw = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        raw = V2Rx.replace(trailing, in: raw, with: "")
        guard !raw.isEmpty else { return nil }
        raw = percentDecode(raw, flags: &flags)
        let hasScheme = V2Rx.test(schemeColonSlash, in: raw)
        let withScheme = hasScheme ? raw : "http://\(raw)"
        guard let parsed = V2URLParser.parse(withScheme) else { return nil }
        let startsWithHttp = V2Rx.test(V2Rx.make("^https?:\\/\\/", caseInsensitive: true), in: raw)
        if parsed.scheme == "http" && !startsWithHttp { flags.append("no_scheme") }
        if parsed.scheme == "http" { flags.append("plain_http") }
        if parsed.hasUserinfo { flags.append("userinfo_trick") }
        if !parsed.port.isEmpty && !["80", "443"].contains(parsed.port) { flags.append("unusual_port") }
        let host = parsed.host
        guard !host.isEmpty else { return nil }

        let unicodeHost = IDNA.toUnicode(host)
        if host.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) { flags.append("punycode") }
        for label in unicodeHost.split(separator: ".", omittingEmptySubsequences: false) where scripts(of: String(label)).count > 1 {
            flags.append("mixed_script_host")
            break
        }
        if V2Rx.test(nonASCII, in: unicodeHost) && !flags.contains("mixed_script_host") {
            // Domaine non latin pur : légitime (IDN) mais à signaler si les confusables laissent penser à une imitation.
            let folded = unicodeHost.map { confusables[$0] ?? String($0) }.joined()
            if folded.unicodeScalars.allSatisfy({ $0.isASCII }) { flags.append("whole_script_confusable") }
        }

        let isIp = parsed.isIp
        if isIp { flags.append("ip_host") }
        if host.utf8.allSatisfy({ (0x30...0x39).contains($0) }) || V2Rx.test(V2Rx.make("^0x[0-9a-f]+$", caseInsensitive: true), in: host) {
            flags.append("numeric_host")
        }
        var registrable: String?
        var suffix: String?
        var subdomain = ""
        var known = true
        if !isIp, let list = PublicSuffixList.shared {
            registrable = list.registrableDomain(of: host)
            if let result = list.suffix(of: host) {
                suffix = result.suffix
                known = result.isKnown
            }
            if let registrable, host.count > registrable.count { subdomain = String(host.dropLast(registrable.count + 1)) }
        }
        if !isIp && !known { flags.append("unknown_suffix") }
        let label: String
        if let registrable, let suffix, registrable.count > suffix.count + 1 {
            label = String(registrable.dropLast(suffix.count + 1))
        } else {
            label = ""
        }
        if V2Rx.count(hyphen, in: label) >= 3 { flags.append("many_hyphens") }
        if V2Rx.test(digitRun, in: label) { flags.append("digit_run") }
        if (host as NSString).length > 60 { flags.append("very_long_host") }
        if !subdomain.isEmpty && subdomain.split(separator: ".", omittingEmptySubsequences: false).count >= 4 { flags.append("deep_subdomains") }
        let truncatedRaw = String(decoding: Array(raw.utf16.prefix(300)), as: UTF16.self)
        return V2ExtractedURL(raw: truncatedRaw, host: host, unicodeHost: unicodeHost, registrableDomain: registrable,
                              subdomain: subdomain, publicSuffix: suffix, isIp: isIp, fromQr: fromQr, flags: flags)
    }

    // MARK: Entrée principale

    static func normalize(_ text: String, extraURLs: [String], qrPayloads: [String], maxLength: Int, maxUrls: Int) -> V2NormalizedInput {
        var flags: [String: Int] = [:]
        let utf16 = text.utf16
        let truncated = utf16.count > maxLength
        var t = (truncated ? String(decoding: Array(utf16.prefix(maxLength)), as: UTF16.self) : text).precomposedStringWithCompatibilityMapping
        let inside = V2Rx.count(invisibleInsideWord, in: t)
        if inside > 0 { flags["invisibleCharsInWords"] = inside }
        let invisibleTotal = V2Rx.count(invisibleAll, in: t)
        if invisibleTotal > 0 { flags["invisibleChars"] = invisibleTotal }
        t = V2Rx.replace(invisibleAll, in: t, with: "")
        t = V2Rx.replace(controlChars, in: t) { match, ns in
            let c = ns.substring(with: match.range)
            return c == "\n" || c == "\t" ? c : " "
        }
        let unusual = V2Rx.count(unusualSpace, in: t)
        if unusual > 0 { flags["unusualSpaces"] = unusual }
        t = V2Rx.replace(multiSpace, in: V2Rx.replace(anySpace, in: t, with: " "), with: " ")

        var defanged = t
        for (regex, replacement) in defang {
            let changed = V2Rx.matches(regex, in: defanged).filter { !V2Rx.test(plainScheme, in: $0) }.count
            if changed > 0 { flags["defangedLinks", default: 0] += changed }
            defanged = V2Rx.replace(regex, in: defanged, with: replacement)
        }

        // Les liens sont extraits avant toute substitution « leet » (qui altérerait les domaines).
        let confusableFolded = foldConfusables(defanged, flags: &flags)
        var candidates: [(value: String, qr: Bool)] = []
        for m in V2Rx.matches(urlFinder, in: confusableFolded) { candidates.append((m, false)) }
        // Domaines à homoglyphes : extraits aussi depuis la forme d'origine, avant repli.
        for m in V2Rx.matches(urlFinder, in: defanged) where V2Rx.test(nonASCII, in: m) { candidates.append((m, false)) }
        for u in extraURLs { candidates.append((u, false)) }
        for q in qrPayloads { candidates.append((q, true)) }

        var urls: [V2ExtractedURL] = []
        var seen = Set<String>()
        for c in candidates {
            if urls.count >= maxUrls { flags["urlsTruncated"] = 1; break }
            let bare = !V2Rx.test(schemeStart, in: c.value)
            guard let parsed = analyzeURL(c.value, fromQr: c.qr) else { continue }
            // Domaine « nu » : accepté seulement si le suffixe est reconnu (évite « ok.Merci »).
            if bare && !c.qr && parsed.flags.contains("unknown_suffix") { continue }
            if bare && !c.qr && V2Rx.test(digitsAndDots, in: parsed.host) && !parsed.isIp { continue }
            let key = "\(parsed.host)|\(parsed.raw)"
            if !seen.insert(key).inserted { continue }
            urls.append(parsed)
        }

        let phones = extractPhones(confusableFolded)
        let folded = stripAccents(confusableFolded).lowercased()
        let deobf = stripAccents(deobfuscate(confusableFolded, flags: &flags)).lowercased()
        var ignored: [String: Int] = [:]
        let alternate = V2Rx.replace(oneBesideLetter, in: confusableFolded, with: "l")
        let deobfAlt = stripAccents(deobfuscate(alternate, flags: &ignored)).lowercased()

        let noise = (flags["invisibleCharsInWords"] ?? 0) * 3 + (flags["mixedScriptWords"] ?? 0) * 3 + (flags["leetWords"] ?? 0)
            + (flags["separatedLetterRuns"] ?? 0) * 2 + (flags["stretchedLetters"] ?? 0)
        let words = max(1, V2Rx.count(whitespaceRun, in: folded) + 1)
        let quality = max(0.3, 1 - min(0.7, Double(noise) / Double(words) * 2))
        return V2NormalizedInput(folded: folded, deobf: deobf, deobfAlt: deobfAlt == deobf ? "" : deobfAlt, flags: flags,
                                 urls: urls, phones: phones, truncated: truncated, quality: quality)
    }
}

// MARK: - Analyse d'URL (sous-ensemble WHATWG pour http/https)

nonisolated struct V2ParsedURL: Sendable {
    var scheme: String
    var host: String
    var port: String
    var hasUserinfo: Bool
    var isIp: Bool
}

nonisolated enum V2URLParser {
    private static let forbiddenHostScalars: Set<Character> = ["\u{0}", "\t", "\n", "\r", " ", "#", "/", ":", "<", ">", "?", "@", "[", "\\", "]", "^", "|", "%"]

    /// Reproduit ce que le moteur de référence tire de `new URL(...)` pour http/https. Nil si le lien est invalide.
    static func parse(_ input: String) -> V2ParsedURL? {
        var s = input.filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
        let lower = s.lowercased()
        let scheme: String
        if lower.hasPrefix("https://") { scheme = "https"; s.removeFirst(8) }
        else if lower.hasPrefix("http://") { scheme = "http"; s.removeFirst(7) }
        else { return nil }
        // Schémas spéciaux : les barres obliques supplémentaires sont ignorées.
        while let first = s.first, first == "/" || first == "\\" { s.removeFirst() }
        let end = s.firstIndex(where: { $0 == "/" || $0 == "\\" || $0 == "?" || $0 == "#" }) ?? s.endIndex
        var authority = String(s[..<end])
        var hasUserinfo = false
        if let at = authority.lastIndex(of: "@") {
            let userinfo = authority[..<at]
            hasUserinfo = !userinfo.isEmpty && userinfo != ":"
            authority = String(authority[authority.index(after: at)...])
        }
        var hostPart = authority
        var port = ""
        var bracketed = false
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            hostPart = String(authority[authority.startIndex...close])
            let rest = authority[authority.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":") else { return nil }
                port = String(rest.dropFirst())
            }
            bracketed = true
        } else if let colon = authority.firstIndex(of: ":") {
            hostPart = String(authority[..<colon])
            port = String(authority[authority.index(after: colon)...])
        }
        if !port.isEmpty {
            guard port.utf8.allSatisfy({ (0x30...0x39).contains($0) }), port.utf8.count <= 6, let value = Int(port), value <= 65535 else { return nil }
            port = String(value)
            if (scheme == "http" && port == "80") || (scheme == "https" && port == "443") { port = "" }
        }
        if bracketed {
            let inner = hostPart.dropFirst().dropLast().lowercased()
            guard !inner.isEmpty, inner.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
            return V2ParsedURL(scheme: scheme, host: String(inner), port: port, hasUserinfo: hasUserinfo, isIp: true)
        }
        let decodedHost = hostPart.removingPercentEncoding ?? hostPart
        let mapped = String(decodedHost.precomposedStringWithCompatibilityMapping.unicodeScalars.filter { $0.properties.generalCategory != .format })
        guard let ascii = IDNA.toASCII(mapped), !ascii.isEmpty else { return nil }
        guard !ascii.contains(where: { forbiddenHostScalars.contains($0) || $0.asciiValue.map { $0 < 0x20 || $0 == 0x7F } ?? false }) else { return nil }
        if endsInNumber(ascii) {
            guard let ipv4 = parseIPv4(ascii) else { return nil }
            return V2ParsedURL(scheme: scheme, host: ipv4, port: port, hasUserinfo: hasUserinfo, isIp: true)
        }
        return V2ParsedURL(scheme: scheme, host: ascii, port: port, hasUserinfo: hasUserinfo, isIp: false)
    }

    private static func parseNumber(_ part: Substring) -> Int? {
        guard !part.isEmpty else { return nil }
        var digits = part
        var radix = 10
        if digits.hasPrefix("0x") || digits.hasPrefix("0X") { digits = digits.dropFirst(2); radix = 16 }
        else if digits.count >= 2, digits.hasPrefix("0") { digits = digits.dropFirst(); radix = 8 }
        if digits.isEmpty { return 0 }
        guard digits.count <= 12 else { return nil }
        return Int(digits, radix: radix)
    }

    private static func endsInNumber(_ host: String) -> Bool {
        var parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.last?.isEmpty == true {
            if parts.count == 1 { return false }
            parts.removeLast()
        }
        guard let last = parts.last, !last.isEmpty else { return false }
        if last.utf8.allSatisfy({ (0x30...0x39).contains($0) }) { return true }
        let lowered = last.lowercased()
        return lowered.hasPrefix("0x") && lowered.dropFirst(2).allSatisfy(\.isHexDigit)
    }

    private static func parseIPv4(_ host: String) -> String? {
        var parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.last?.isEmpty == true, parts.count > 1 { parts.removeLast() }
        guard parts.count <= 4 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let n = parseNumber(part) else { return nil }
            numbers.append(n)
        }
        for n in numbers.dropLast() where n > 255 { return nil }
        var limit = 1
        for _ in 0..<(5 - numbers.count) { limit *= 256 }
        guard let last = numbers.last, last < limit else { return nil }
        var ipv4 = last
        for (index, n) in numbers.dropLast().enumerated() {
            var factor = 1
            for _ in 0..<(3 - index) { factor *= 256 }
            ipv4 += n * factor
        }
        return [24, 16, 8, 0].map { String((ipv4 >> $0) & 255) }.joined(separator: ".")
    }
}
