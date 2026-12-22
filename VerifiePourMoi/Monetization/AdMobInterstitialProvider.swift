#if canImport(GoogleMobileAds)
import AppTrackingTransparency
import GoogleMobileAds
import UIKit
import UserMessagingPlatform

/// Publicité plein écran Google AdMob (SDK « Google-Mobile-Ads-SDK » 12 ou plus récent).
/// Debug : bloc d'annonces de TEST de Google (ne jamais afficher ni toucher ses vraies publicités
/// en développement). Release : bloc d'annonces réel de l'app.
@MainActor
final class AdMobInterstitialProvider: InterstitialProvider {
    #if DEBUG
    private static let adUnitID = "ca-app-pub-3940256099942544/4411468910"   // test Google
    #else
    private static let adUnitID = "ca-app-pub-9251779394112678/6053735315"
    #endif

    private var ad: InterstitialAd?
    private var started = false
    private var loading = false

    func prepare() async {
        if !started {
            started = true
            // 1. Consentement européen (RGPD) : le formulaire n'apparaît que si la loi l'exige.
            do {
                try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
                try await ConsentForm.loadAndPresentIfRequired(from: Self.topViewController())
            } catch {
                // Sans consentement valide, `canRequestAds` reste faux : aucune publicité ne sera demandée.
            }
            // 2. Autorisation de suivi iOS (ATT), demandée une seule fois par le système.
            _ = await ATTrackingManager.requestTrackingAuthorization()
            guard ConsentInformation.shared.canRequestAds else { return }
            await MobileAds.shared.start()
        }
        await load()
    }

    func present() -> Bool {
        guard let ad, let controller = Self.topViewController() else { return false }
        ad.present(from: controller)
        self.ad = nil
        return true
    }

    private func load() async {
        guard ad == nil, !loading, ConsentInformation.shared.canRequestAds else { return }
        loading = true
        defer { loading = false }
        ad = try? await InterstitialAd.load(with: Self.adUnitID, request: Request())
    }

    fileprivate static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

/// Bouton « Options de confidentialité » exigé par Google dans l'EEE : rouvre le formulaire de consentement.
enum AdPrivacyOptions {
    /// Vrai seulement si Google indique que l'entrée doit être proposée (après la mise à jour du consentement).
    @MainActor static var isRequired: Bool {
        ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    @MainActor static func present() async {
        try? await ConsentForm.presentPrivacyOptionsForm(from: AdMobInterstitialProvider.topViewController())
    }
}
#else
enum AdPrivacyOptions {
    @MainActor static var isRequired: Bool { false }
    @MainActor static func present() async {}
}
#endif
