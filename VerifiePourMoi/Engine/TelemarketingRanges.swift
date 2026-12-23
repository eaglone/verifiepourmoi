import Foundation

/// Tranches de numéros que l'Arcep réserve au démarchage commercial depuis le 1er janvier 2023.
/// Fichier sans aucune dépendance : il est partagé entre le moteur d'analyse et l'extension d'identification d'appels.
nonisolated enum TelemarketingRanges {
    /// Trois premiers chiffres du numéro national (sans le 0 initial). Exemple : 01 62 xx xx xx → 162.
    static let prefixes: [Int64] = [162, 163, 270, 271, 377, 378, 424, 425, 568, 569, 948, 949]

    /// Chaque tranche en format international (« 33 162 000000 » à « 33 162 999999 »), dans l'ordre croissant
    /// exigé par CallKit.
    static var internationalRanges: [ClosedRange<Int64>] {
        prefixes.sorted().map { prefix in
            let first = 33_000_000_000 + prefix * 1_000_000
            return first...(first + 999_999)
        }
    }

    /// Tranches d'outre-mer (09 475 à 09 479, 100 000 numéros chacune), en E.164 sans le « + ». Elles servent à
    /// reconnaître un numéro collé ou partagé ; elles ne sont pas envoyées à l'extension d'appels (liste déjà très longue).
    static let overseasPrefixes: [String] = [
        "5909475", "5949476", "5969477", "2629478", "2629479"
    ]

    /// Vrai si le numéro (chiffres E.164, sans « + ») appartient à une tranche d'outre-mer réservée au démarchage.
    static func isOverseas(_ digits: String) -> Bool {
        overseasPrefixes.contains { digits.hasPrefix($0) }
    }

    static let label = "Démarchage commercial"
}
