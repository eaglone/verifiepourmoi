import Foundation
import OSLog

/// Mesures de performance. Aucune donnée personnelle n'est jamais passée à ces fonctions :
/// seuls des noms d'étapes fixes (StaticString) et des durées sont enregistrés.
nonisolated enum Perf {
    static let subsystem = Bundle.main.bundleIdentifier ?? "VerifiePourMoi"
    static let signposter = OSSignposter(subsystem: subsystem, category: "Performance")
    private static let logger = Logger(subsystem: subsystem, category: "Performance")

    /// Mode de diagnostic : disponible uniquement dans les builds Debug.
    /// Active la journalisation des durées dans la console (jamais de contenu analysé).
    static var isDiagnosticsEnabled: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: diagnosticsKey)
        #else
        false
        #endif
    }

    static let diagnosticsKey = "diagnosticsEnabled"

    /// Mesure une étape synchrone : intervalle visible dans Instruments (signpost)
    /// et, en Debug avec le diagnostic activé, durée écrite dans le journal.
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        let start = ContinuousClock.now
        defer {
            signposter.endInterval(name, state)
            logDuration(name, since: start)
        }
        return try body()
    }

    /// Variante asynchrone pour l'OCR et l'enregistrement.
    static func measure<T>(_ name: StaticString, _ body: () async throws -> T) async rethrows -> T {
        let state = signposter.beginInterval(name)
        let start = ContinuousClock.now
        defer {
            signposter.endInterval(name, state)
            logDuration(name, since: start)
        }
        return try await body()
    }

    static func logDuration(_ name: StaticString, since start: ContinuousClock.Instant) {
        #if DEBUG
        guard isDiagnosticsEnabled else { return }
        let d = ContinuousClock.now - start
        let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        logger.info("\(name, privacy: .public) : \(ms, format: .fixed(precision: 2), privacy: .public) ms")
        #endif
    }
}
