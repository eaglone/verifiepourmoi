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
    private static let blockedFileName = "blocked_numbers.txt"
    private static let includeRangesKey = "includeTelemarketingRanges"
    private static let blockVerifiedKey = "blockVerifiedThreats"

    private static var reportedURL: URL? { fileURL(reportedFileName) }
    private static var blockedURL: URL? { fileURL(blockedFileName) }

    private static func fileURL(_ name: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?.appending(path: name)
    }

    private static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    /// Vrai si le dossier de groupe est disponible (entitlement présent et signature valide).
    static var isAvailable: Bool { reportedURL != nil }

    // MARK: Tranches de démarchage

    /// Les tranches de démarchage forment 12 millions d'entrées : l'utilisateur peut les retirer
    /// si le système refuse de les charger. Désactivé par défaut (le chargement est très long pour iOS).
    static var includeTelemarketingRanges: Bool {
        get { defaults?.object(forKey: includeRangesKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: includeRangesKey) }
    }

    /// Blocage des fraudes vérifiées : choix explicite de l'utilisateur, désactivé par défaut.
    /// Quand il est actif, iOS refuse les appels des numéros de `loadBlockedNumbers()` sans faire sonner l'iPhone.
    /// Nombre de tranches (d'un million de numéros chacune) envoyées à l'extension. iOS refuse parfois la liste
    /// complète : l'app réduit alors ce nombre jusqu'à ce que le système accepte le chargement.
    static var telemarketingRangeCount: Int {
        get { min(max(defaults?.object(forKey: "telemarketingRangeCount") as? Int ?? TelemarketingRanges.prefixes.count, 0), TelemarketingRanges.prefixes.count) }
        set { defaults?.set(newValue, forKey: "telemarketingRangeCount") }
    }

    static var blockVerifiedThreats: Bool {
        get { defaults?.object(forKey: blockVerifiedKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: blockVerifiedKey) }
    }

    /// Vrai si la dernière liste acceptée par iOS contenait des entrées de blocage. Écrit par l'extension.
    /// Sert à ne toucher aux entrées de blocage que si elles existent : sans l'option, le chargement reste
    /// exactement celui de l'identification seule.
    static var blockingEntriesLoaded: Bool {
        get { defaults?.bool(forKey: "blockingEntriesLoaded") ?? false }
        set { defaults?.set(newValue, forKey: "blockingEntriesLoaded") }
    }

    /// Dernière erreur signalée par iOS à l'extension (domaine et code), pour l'afficher dans l'app.
    /// Écrit par l'extension ; effacé à chaque nouveau chargement.
    static var lastExtensionError: String? {
        get { defaults?.string(forKey: "lastExtensionError") }
        set { defaults?.set(newValue, forKey: "lastExtensionError") }
    }

    /// Résumé du dernier chargement terminé par l'extension (« 12 000 003 entrées en 94 s »). Écrit par l'extension.
    /// Sert à vérifier sur l'appareil que la liste complète a bien été chargée, et combien de temps ça prend.
    static var lastLoadSummary: String? {
        get { defaults?.string(forKey: "lastLoadSummary") }
        set { defaults?.set(newValue, forKey: "lastLoadSummary") }
    }

    /// Empreinte de la liste que le système a chargée avec succès la dernière fois (écrite par l'app).
    /// Permet de ne recharger l'extension que si quelque chose a changé.
    static var appliedSignature: String? {
        get { defaults?.string(forKey: "appliedSignature") }
        set { defaults?.set(newValue, forKey: "appliedSignature") }
    }

    // MARK: Numéros signalés

    /// Numéros en format international sans « + » (« 33612345678 »), triés, sans doublon.
    static func loadReportedNumbers() -> [Int64] { load(from: reportedURL) }

    /// Enregistre la liste. Retourne vrai si elle a changé. Lisible téléphone verrouillé (l'extension s'exécute alors).
    @discardableResult
    static func saveReportedNumbers(_ numbers: [Int64]) -> Bool { save(numbers, to: reportedURL) }

    // MARK: Numéros à bloquer

    /// Numéros des seules menaces « vérifiées » (même format). Lus par l'extension uniquement si
    /// `blockVerifiedThreats` est actif.
    static func loadBlockedNumbers() -> [Int64] { load(from: blockedURL) }

    @discardableResult
    static func saveBlockedNumbers(_ numbers: [Int64]) -> Bool { save(numbers, to: blockedURL) }

    private static func load(from url: URL?) -> [Int64] {
        guard let url, let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return normalized(text.split(whereSeparator: \.isNewline).compactMap { Int64($0) })
    }

    private static func save(_ numbers: [Int64], to url: URL?) -> Bool {
        guard let url else { return false }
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

    // MARK: Entrées envoyées à CallKit

    /// Entrées de blocage, dans l'ordre strictement croissant exigé par CallKit. Un numéro invalide, hors ordre
    /// ou en double est ignoré plutôt que d'envoyer à iOS des données qu'il rejetterait (« données non valides »).
    static func forEachBlockingEntry(_ numbers: [Int64], _ emit: (Int64) -> Void) {
        var last: Int64 = 0
        for number in normalized(numbers) where number > last {
            last = number
            emit(number)
        }
    }

    /// Entrées d'identification : numéros signalés fusionnés avec les tranches de démarchage (si demandées),
    /// dans l'ordre strictement croissant exigé par CallKit, sans doublon. Un numéro signalé situé dans une
    /// tranche garde le libellé le plus grave. Rien n'est construit en mémoire : les entrées sortent une à une.
    static func forEachIdentificationEntry(
        reported: [Int64],
        includeTelemarketingRanges: Bool,
        rangeLimit: Int = Int.max,
        _ emit: (Int64, String) -> Void
    ) {
        let reported = normalized(reported)
        var next = 0                 // prochain numéro signalé à émettre
        var last: Int64 = 0          // garde-fou : jamais de numéro hors ordre ni en double

        func send(_ number: Int64, label: String) {
            guard number > last, number < 1_000_000_000_000_000 else { return }
            last = number
            emit(number, label)
        }
        func sendReported(below limit: Int64) {
            while next < reported.count, reported[next] < limit {
                send(reported[next], label: reportedLabel)
                next += 1
            }
        }

        if includeTelemarketingRanges {
            for range in TelemarketingRanges.internationalRanges.prefix(max(rangeLimit, 0)) {
                sendReported(below: range.lowerBound)
                for number in range {
                    if next < reported.count, reported[next] == number {
                        send(number, label: reportedLabel)
                        next += 1
                    } else {
                        send(number, label: TelemarketingRanges.label)
                    }
                }
            }
        }
        sendReported(below: Int64.max)
    }
}
