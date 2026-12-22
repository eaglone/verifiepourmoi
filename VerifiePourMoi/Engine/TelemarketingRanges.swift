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

    static let label = "Démarchage commercial"
}
