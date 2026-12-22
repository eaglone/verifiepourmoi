import SwiftData
import SwiftUI

@main
struct MyApp: App {
    private let rulesUpdater = OnlineServices.makeRulesUpdater()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task {
                    // Règles déjà vérifiées par le passé (signature revérifiée, aucun réseau),
                    // puis mise à jour éventuelle : ne fait rien tant que « Vérification en ligne » est désactivée.
                    await rulesUpdater.loadStoredRules()
                    _ = await rulesUpdater.update()
                }
        }
        .modelContainer(for: SavedAnalysis.self)
    }
}
