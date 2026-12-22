import Foundation
import Observation

/// Fournisseur de publicité plein écran. L'implémentation AdMob est dans `AdMobInterstitialProvider`
/// et n'existe que si le SDK Google est ajouté au projet ; sinon aucune publicité n'est affichée.
@MainActor
protocol InterstitialProvider {
    /// Prépare le fournisseur (consentement, chargement) ; peut être appelé plusieurs fois.
    func prepare() async
    /// Affiche la publicité si elle est prête. Retourne `true` si elle a été affichée.
    func present() -> Bool
}

/// Décide quand afficher une publicité courte : après une analyse, jamais pendant la lecture du résultat.
@MainActor
@Observable
final class AdCoordinator {
    static let shared = AdCoordinator()

    private let purchases: PurchaseStore
    private let policy: AdPolicy
    private let frequency: AdFrequencyStore
    private let provider: (any InterstitialProvider)?
    private let now: () -> Date
    private var preparing = false

    init(
        purchases: PurchaseStore = .shared,
        policy: AdPolicy = AdPolicy(),
        frequency: AdFrequencyStore = AdFrequencyStore(),
        provider: (any InterstitialProvider)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.purchases = purchases
        self.policy = policy
        self.frequency = frequency
        self.provider = provider ?? Self.makeProvider()
        self.now = now
    }

    private static func makeProvider() -> (any InterstitialProvider)? {
        #if canImport(GoogleMobileAds)
        AdMobInterstitialProvider()
        #else
        nil
        #endif
    }

    /// À appeler quand une analyse vient de réussir.
    func recordAnalysis() {
        guard !purchases.isAdFree else { return }
        frequency.recordAnalysis()
    }

    /// À appeler quand l'utilisateur quitte l'écran de résultat (jamais avant).
    func resultDismissed() {
        guard !purchases.isAdFree, let provider else { return }
        let due = policy.shouldShow(
            analysesSinceLastAd: frequency.analysesSinceLastAd,
            lastShown: frequency.lastShown,
            now: now(),
            isAdFree: purchases.isAdFree
        )
        if due, provider.present() {
            frequency.recordAdShown(at: now())
        }
        // Consentement et chargement de la publicité suivante, hors de la lecture d'un résultat.
        guard !preparing else { return }
        preparing = true
        Task {
            await provider.prepare()
            preparing = false
        }
    }
}
