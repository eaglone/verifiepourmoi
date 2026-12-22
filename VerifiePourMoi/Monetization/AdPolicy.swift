import Foundation

/// Règle de fréquence des publicités, volontairement discrète pour une app utilisée dans l'inquiétude.
/// Pure et sans état : facile à tester.
nonisolated struct AdPolicy: Sendable {
    /// Nombre d'analyses terminées avant une publicité (la 1re publicité n'apparaît pas avant la 3e analyse).
    var analysesBetweenAds = 3
    /// Délai minimal entre deux publicités.
    var minimumInterval: TimeInterval = 120

    func shouldShow(analysesSinceLastAd: Int, lastShown: Date?, now: Date, isAdFree: Bool) -> Bool {
        guard !isAdFree, analysesSinceLastAd >= analysesBetweenAds else { return false }
        if let lastShown, now.timeIntervalSince(lastShown) < minimumInterval { return false }
        return true
    }
}

/// Compteurs mémorisés entre deux lancements (aucune donnée personnelle : un entier et une date).
nonisolated struct AdFrequencyStore {
    private let defaults: UserDefaults
    private let countKey = "adAnalysesSinceLastAd"
    private let dateKey = "adLastShownDate"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var analysesSinceLastAd: Int { defaults.integer(forKey: countKey) }
    var lastShown: Date? { defaults.object(forKey: dateKey) as? Date }

    func recordAnalysis() { defaults.set(analysesSinceLastAd + 1, forKey: countKey) }

    func recordAdShown(at date: Date) {
        defaults.set(0, forKey: countKey)
        defaults.set(date, forKey: dateKey)
    }
}
