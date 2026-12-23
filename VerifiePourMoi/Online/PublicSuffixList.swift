import Foundation

/// Liste des suffixes publics (Public Suffix List) pour calculer le domaine enregistrable (eTLD+1).
///
/// Fichier embarqué : `Resources/public_suffix_list.txt`, issu de https://publicsuffix.org/list/ (licence MPL 2.0).
/// Version embarquée : 2026-12-18 (aussi écrite sur la première ligne du fichier). La section « PRIVATE »
/// est conservée volontairement (github.io, vercel.app… sont donc des suffixes : `a.github.io` ≠ `b.github.io`).
/// Les règles Unicode ont été converties en punycode à l'import. À rafraîchir à chaque version publiée.
/// Le serveur ne vérifie que le format : c'est l'app qui répond du bon domaine enregistrable.
nonisolated struct PublicSuffixList: Sendable {
    static let embeddedListDate = "2026-12-18"

    private let rules: Set<String>
    private let wildcardParents: Set<String>
    private let exceptions: Set<String>

    /// Format : une règle par ligne (ASCII), « *.x » pour un joker, « !x » pour une exception, « # » = commentaire.
    init(text: String) {
        var rules = Set<String>(), wildcards = Set<String>(), exceptions = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let first = line.first, first != "#" else { continue }
            if first == "!" {
                exceptions.insert(String(line.dropFirst()))
            } else if line.hasPrefix("*.") {
                wildcards.insert(String(line.dropFirst(2)))
            } else {
                rules.insert(String(line))
            }
        }
        self.rules = rules
        self.wildcardParents = wildcards
        self.exceptions = exceptions
    }

    var ruleCount: Int { rules.count + wildcardParents.count + exceptions.count }

    /// Liste embarquée, lue une seule fois. Nil si le fichier est absent du bundle (le code appelant se replie alors).
    static let shared: PublicSuffixList? = {
        guard let url = Bundle.main.url(forResource: "public_suffix_list", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        let list = PublicSuffixList(text: text)
        return list.ruleCount > 1000 ? list : nil
    }()

    /// Suffixe public d'un hôte ASCII en minuscules. `isKnown` est faux quand aucune règle de la liste ne
    /// correspond (suffixe par défaut = dernier libellé) : le moteur V2 y voit un indice (`unknown_suffix`).
    func suffix(of host: String) -> (suffix: String, isKnown: Bool)? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let count = labels.count
        guard count >= 1, !labels.contains(where: \.isEmpty) else { return nil }
        var suffixLength = 1
        var known = false
        for index in 0..<count {
            let candidate = labels[index...].joined(separator: ".")
            if exceptions.contains(candidate) {
                suffixLength = count - index - 1
                known = true
                break
            }
            let parent = index + 1 < count ? labels[(index + 1)...].joined(separator: ".") : nil
            if rules.contains(candidate) || (parent.map { wildcardParents.contains($0) } ?? false) {
                suffixLength = count - index
                known = true
                break
            }
        }
        return (labels.suffix(max(1, suffixLength)).joined(separator: "."), known)
    }

    /// Domaine enregistrable d'un hôte ASCII en minuscules (ex. `a.b.example.co.uk` → `example.co.uk`).
    /// Nil si l'hôte est lui-même un suffixe public (ex. `co.uk`) ou n'a qu'un libellé.
    func registrableDomain(of host: String) -> String? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let count = labels.count
        guard count >= 2, !labels.contains(where: \.isEmpty) else { return nil }

        // Règle par défaut : le dernier libellé est le suffixe. Le plus long suffixe correspondant l'emporte.
        var suffixLength = 1
        for index in 0..<count {
            let candidate = labels[index...].joined(separator: ".")
            if exceptions.contains(candidate) {
                suffixLength = count - index - 1
                break
            }
            let parent = index + 1 < count ? labels[(index + 1)...].joined(separator: ".") : nil
            if rules.contains(candidate) || (parent.map { wildcardParents.contains($0) } ?? false) {
                suffixLength = count - index
                break
            }
        }
        guard count > suffixLength else { return nil }
        return labels.suffix(suffixLength + 1).joined(separator: ".")
    }
}
