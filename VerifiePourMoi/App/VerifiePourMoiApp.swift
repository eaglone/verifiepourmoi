import SwiftData
import SwiftUI

@main
struct VerifiePourMoiApp: App {
    private let rulesUpdater = OnlineServices.makeRulesUpdater()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Doit être enregistrée avant la fin du lancement. iOS décide seul du moment d'exécution.
        PhoneReputationBackground.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task { PurchaseStore.shared.start() }
                .task {
                    // Base de réputation : relue hors ligne, puis synchronisée (au plus toutes les 6 h).
                    await OnlineServices.phoneStore.loadStored()
                    _ = await OnlineServices.phoneSync.sync()
                    PhoneReputationBackground.schedule()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { _ = await OnlineServices.phoneSync.sync() } }
                }
                .task {
                    // Règles déjà vérifiées par le passé (signature revérifiée, aucun réseau),
                    // puis mise à jour éventuelle : ne fait rien tant que « Vérification en ligne » est désactivée.
                    await rulesUpdater.loadStoredRules()
                    await OnlineServices.threatCache.loadStored()
                    async let rulesUpdate = rulesUpdater.update()
                    async let threatUpdate = OnlineServices.threatUpdater.update()
                    _ = await (rulesUpdate, threatUpdate)
                    // Plages de numéros (document signé) : sans effet si la vérification en ligne est désactivée.
                    _ = await V2PhoneRangesSync().refresh()
                    // Si la liste des numéros signalés a changé, l'extension d'appels la recharge (silencieux).
                    await CallDirectoryController.reloadIfNeeded()
                }
        }
        .modelContainer(for: SavedAnalysis.self)
    }
}
