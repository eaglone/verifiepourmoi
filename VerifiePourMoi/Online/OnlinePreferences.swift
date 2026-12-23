import Foundation

/// Réglage « Vérification en ligne ». Désactivé par défaut : tant que l'utilisateur ne l'active pas,
/// l'app n'envoie strictement aucune requête réseau.
nonisolated enum OnlinePreferences {
    static let key = "onlineVerificationEnabled"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }
}

/// Assemblage des services en ligne pour l'app : un seul client, partagé par les règles et la réputation.
nonisolated enum OnlineServices {
    /// Ancien client (manifeste de règles « v1/rules/manifest » et recherche de domaine par préfixe « v1/domains/lookup »).
    /// Ces chemins n'existent pas dans l'API publiée (`/api/v1/rules/download`, `/api/v1/check/domain`) : il reste donc
    /// désactivé pour ne jamais envoyer de requête vers des routes inexistantes. Les domaines sont vérifiés sur
    /// l'iPhone avec la liste signée du `threatCache` ; aucun domaine ni préfixe n'est envoyé au serveur.
    static let client: URLSessionServerClient? = nil

    static let reputation = DomainReputationService(client: client, isEnabled: { OnlinePreferences.isEnabled() })
    static let threatCache = ThreatCacheService(publicKey: try? RulesPublicKey.load(), publishesToCallDirectory: true)
    static let threatUpdater = RulesetUpdateService(
        client: URLSessionNetworkClient(), cache: threatCache,
        isEnabled: { OnlinePreferences.isEnabled() }
    )

    // Réputation de numéros de téléphone (base signée hors ligne + signalements). Désactivée sans URL configurée.
    static let phoneClient: URLSessionPhoneReputationClient? = URLSessionPhoneReputationClient()
    // Les menaces vérifiées sont aussi déposées dans le dossier partagé de l'extension d'appels ; elles n'y sont
    // utilisées que si l'utilisateur active « Bloquer les fraudes vérifiées » (désactivé par défaut).
    static let phoneStore = PhoneReputationStore(publishVerifiedThreats: { _ = SharedCallData.saveBlockedNumbers($0) })
    static let phoneSync = PhoneReputationSync(
        client: phoneClient, store: phoneStore, publicKey: try? PhoneReputationPublicKey.load(),
        isEnabled: { OnlinePreferences.isEnabled() }
    )
    static let reports = ReportService(client: phoneClient)

    static func makeRulesUpdater() -> RulesUpdater {
        RulesUpdater(
            client: client,
            publicKey: try? RulesPublicKey.load(),
            isEnabled: { OnlinePreferences.isEnabled() }
        )
    }

    /// Analyse locale + réputation en ligne facultative (qui ne fait rien tant que le réglage est désactivé).
    static func makeAnalyzer() -> any RiskAnalysisService {
        let catalog: @Sendable () -> OrganizationCatalog = { OrganizationCatalogStore.shared.current }
        let v1 = ReputationAwareAnalysisService(
            base: LocalRiskAnalysisService(catalogProvider: catalog),
            reputation: reputation,
            threatCache: threatCache,
            catalogProvider: catalog
        )
        // Moteur V2 (réglage « Moteur d'analyse ») ; le moteur actuel reste le repli et le mode comparaison.
        return V2AnalysisService(
            v1: v1, provider: v2Engines,
            intelProvider: AppV2IntelProvider(phoneStore: phoneStore, threatCache: threatCache),
            remote: URLSessionV2RemoteClient(),
            // Analyse sémantique locale : seulement si l'utilisateur l'active ET si le modèle de l'appareil est prêt.
            semantic: { V2SemanticSupport.makeClassifier() }
        )
    }

    /// Moteur V2 : règles incluses dans l'app ou mise à jour signée vérifiée.
    static let v2Engines = V2EngineProvider()
}
