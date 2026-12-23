import Foundation
import Testing
@testable import VerifiePourMoi

/// Faux fournisseur de publicité : compte les appels, sans aucun SDK.
@MainActor
private final class FakeInterstitialProvider: InterstitialProvider {
    var isReady = true
    private(set) var presentCount = 0
    private(set) var prepareCount = 0

    func prepare() async { prepareCount += 1 }

    func present() -> Bool {
        guard isReady else { return false }
        presentCount += 1
        return true
    }
}

/// Réglages isolés : jamais les réglages réels de l'app.
private func isolatedDefaults() throws -> (UserDefaults, cleanup: () -> Void) {
    let suite = "MonetizationTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (defaults, { defaults.removePersistentDomain(forName: suite) })
}

@MainActor
struct AdCoordinatorTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeCoordinator(
        defaults: UserDefaults,
        adFree: Bool = false,
        provider: FakeInterstitialProvider?,
        now: @escaping () -> Date
    ) -> AdCoordinator {
        // Le PurchaseStore lit son état mémorisé dans ces réglages isolés.
        defaults.set(adFree, forKey: "adFreeUnlocked")
        return AdCoordinator(
            purchases: PurchaseStore(defaults: defaults),
            policy: AdPolicy(),
            frequency: AdFrequencyStore(defaults: defaults),
            provider: provider,
            now: now
        )
    }

    @Test func noAdBeforeTheThirdAnalysis() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let provider = FakeInterstitialProvider()
        let coordinator = makeCoordinator(defaults: defaults, provider: provider, now: { start })

        for _ in 0..<2 {
            coordinator.recordAnalysis()
            coordinator.resultDismissed()
        }
        #expect(provider.presentCount == 0)
    }

    @Test func adIsShownAfterThreeAnalysesThenCounterResets() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let provider = FakeInterstitialProvider()
        let coordinator = makeCoordinator(defaults: defaults, provider: provider, now: { start })

        for _ in 0..<3 { coordinator.recordAnalysis() }
        coordinator.resultDismissed()

        #expect(provider.presentCount == 1)
        let frequency = AdFrequencyStore(defaults: defaults)
        #expect(frequency.analysesSinceLastAd == 0)
        #expect(frequency.lastShown == start)
    }

    @Test func adIsNeverShownWhileTheResultIsBeingRead() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let provider = FakeInterstitialProvider()
        let coordinator = makeCoordinator(defaults: defaults, provider: provider, now: { start })

        // Enregistrer une analyse seule ne déclenche rien : seule la fermeture du résultat le fait.
        for _ in 0..<5 { coordinator.recordAnalysis() }
        #expect(provider.presentCount == 0)
    }

    @Test func purchaseDisablesEverythingIncludingPreparation() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let provider = FakeInterstitialProvider()
        let coordinator = makeCoordinator(defaults: defaults, adFree: true, provider: provider, now: { start })

        for _ in 0..<10 { coordinator.recordAnalysis() }
        coordinator.resultDismissed()

        #expect(provider.presentCount == 0)
        #expect(provider.prepareCount == 0)
        // Le compteur n'avance même plus pour un utilisateur sans publicité.
        #expect(AdFrequencyStore(defaults: defaults).analysesSinceLastAd == 0)
    }

    @Test func counterIsKeptWhenTheAdIsNotReady() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let provider = FakeInterstitialProvider()
        provider.isReady = false
        let coordinator = makeCoordinator(defaults: defaults, provider: provider, now: { start })

        for _ in 0..<3 { coordinator.recordAnalysis() }
        coordinator.resultDismissed()

        // Rien n'a été affiché : la publicité reste due, sans date d'affichage enregistrée.
        let frequency = AdFrequencyStore(defaults: defaults)
        #expect(frequency.analysesSinceLastAd == 3)
        #expect(frequency.lastShown == nil)
    }

    @Test func minimumIntervalIsRespectedBetweenTwoAds() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let provider = FakeInterstitialProvider()
        var current = start
        let coordinator = makeCoordinator(defaults: defaults, provider: provider, now: { current })

        for _ in 0..<3 { coordinator.recordAnalysis() }
        coordinator.resultDismissed()
        #expect(provider.presentCount == 1)

        // Trois nouvelles analyses une minute plus tard : trop tôt.
        current = start.addingTimeInterval(60)
        for _ in 0..<3 { coordinator.recordAnalysis() }
        coordinator.resultDismissed()
        #expect(provider.presentCount == 1)

        // Trois minutes après la première publicité : autorisé.
        current = start.addingTimeInterval(180)
        coordinator.resultDismissed()
        #expect(provider.presentCount == 2)
    }

    @Test func withoutProviderNothingHappensAndNothingCrashes() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let coordinator = makeCoordinator(defaults: defaults, provider: nil, now: { start })
        for _ in 0..<3 { coordinator.recordAnalysis() }
        coordinator.resultDismissed()
        #expect(AdFrequencyStore(defaults: defaults).lastShown == nil)
    }
}

@MainActor
struct PurchaseStoreTests {
    @Test func rememberedStateIsUsedUntilStoreKitAnswers() throws {
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: "adFreeUnlocked")
        #expect(PurchaseStore(defaults: defaults).isAdFree)

        let (fresh, freshCleanup) = try isolatedDefaults()
        defer { freshCleanup() }
        #expect(!PurchaseStore(defaults: fresh).isAdFree)
    }

    @Test func productIdentifierIsStable() {
        // Cet identifiant doit correspondre exactement au produit créé dans App Store Connect.
        #expect(PurchaseStore.productID == "com.prepavolsolutions.VerifiePourMoi.removeads")
    }
}
