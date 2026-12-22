import Foundation

/// Données partagées entre l'app et l'extension d'identification d'appels, via le dossier de groupe (App Group).
/// Fichier sans dépendance : il est compilé dans l'app ET dans l'extension.
///
/// Contenu : la liste des numéros signalés (vérifiés et signés par le serveur, déjà contrôlés par l'app),
/// et le réglage « tranches de démarchage ». Aucune donnée personnelle.
nonisolated enum SharedCallData {
    /// Identifiant du groupe. Doit être identique dans les entitlements de l'app et de l'extension.
    static let groupID = "group.com.prepavolsolutions.VerifiePourMoi"
    static let reportedLabel = "Fraude signalée"

    private static let reportedFileName = "reported_numbers.txt"
    private static let includeRangesKey = "includeTelemarketingRanges"

    private static var reportedURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appending(path: reportedFileName)
    }

    private static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    /// Vrai si le dossier de groupe est disponible (entitlement présent et signature valide).
    static var isAvailable: Bool { reportedURL != nil }

    // MARK: Tranches de démarchage

    /// Les tranches de démarchage forment 12 millions d'entrées : l'utilisateur peut les retirer
    /// si le système refuse de les charger. Actif par défaut.
    static var includeTelemarketingRanges: Bool {
        get { defaults?.object(forKey: includeRangesKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: includeRangesKey) }
    }

    /// Empreinte de la liste que le système a chargée avec succès la dernière fois (écrite par l'app).
    /// Permet de ne recharger l'extension que si quelque chose a changé.
    static var appliedSignature: String? {
        get { defaults?.string(forKey: "appliedSignature") }
        set { defaults?.set(newValue, forKey: "appliedSignature") }
    }

    // MARK: Numéros signalés

    /// Numéros en format international sans « + » (« 33612345678 »), triés, sans doublon.
    static func loadReportedNumbers() -> [Int64] {
        guard let url = reportedURL, let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return normalized(text.split(whereSeparator: \.isNewline).compactMap { Int64($0) })
    }

    /// Enregistre la liste. Retourne vrai si elle a changé. Lisible téléphone verrouillé (l'extension s'exécute alors).
    @discardableResult
    static func saveReportedNumbers(_ numbers: [Int64]) -> Bool {
        guard let url = reportedURL else { return false }
        let sorted = normalized(numbers)
        let data = Data(sorted.map(String.init).joined(separator: "\n").utf8)
        if let existing = try? Data(contentsOf: url), existing == data { return false }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    /// Valeurs valides pour CallKit : positives, 15 chiffres au plus, triées, sans doublon.
    static func normalized(_ numbers: [Int64]) -> [Int64] {
        Array(Set(numbers.filter { $0 > 0 && $0 < 1_000_000_000_000_000 })).sorted()
    }
}
