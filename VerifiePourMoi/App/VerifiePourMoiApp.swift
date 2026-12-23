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
                .onChange(of: scenePhase) { _, phase in
                    // Retour au premier plan : synchronisation (au plus toutes les 6 h), puis rechargement de
                    // l'extension d'appels seulement si une liste a changé.
                    if phase == .active {
                        Task {
                            _ = await OnlineServices.phoneSync.sync()
                            await CallDirectoryController.reloadIfNeeded()
                        }
                    }
                }
                .task {
                    // Séquence de démarrage unique et ordonnée : le rechargement de l'extension d'appels doit venir
                    // APRÈS toutes les mises à jour, sinon il peut recharger une liste déjà périmée.
                    // 1. Données déjà vérifiées par le passé (signatures revérifiées, aucun réseau).
                    await OnlineServices.phoneStore.loadStored()
                    await rulesUpdater.loadStoredRules()
                    await OnlineServices.threatCache.loadStored()
                    // 2. Mises à jour, sans effet tant que « Vérification en ligne » est désactivée.
                    //    La base de numéros est vérifiée à chaque lancement (test léger par ETag, sans délai de 6 h).
                    async let phoneUpdate = OnlineServices.phoneSync.sync(force: true)
                    async let rulesUpdate = rulesUpdater.update()
                    async let threatUpdate = OnlineServices.threatUpdater.update()
                    _ = await (phoneUpdate, rulesUpdate, threatUpdate)
                    // Plages de numéros (document signé) : sans effet si la vérification en ligne est désactivée.
                    _ = await V2PhoneRangesSync().refresh()
                    PhoneReputationBackground.schedule()
                    // 3. Une fois tout à jour : l'extension d'appels recharge les listes si elles ont changé (silencieux).
                    await CallDirectoryController.reloadIfNeeded()
                }
        }
        .modelContainer(for: SavedAnalysis.self)
    }
}
