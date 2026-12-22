import Foundation

/// Service d'analyse locale : enveloppe asynchrone, hors MainActor, autour du moteur synchrone.
/// Les organismes connus sont lus à chaque analyse : une mise à jour de règles vérifiée
/// est prise en compte sans relancer l'app.
nonisolated struct LocalRiskAnalysisService: RiskAnalysisService {
    private let engine: RiskEngine
    private let catalogProvider: @Sendable () -> OrganizationCatalog

    init() {
        self.engine = RiskEngine()
        self.catalogProvider = { .embedded }
    }

    init(engine: RiskEngine, catalogProvider: @escaping @Sendable () -> OrganizationCatalog = { .embedded }) {
        self.engine = engine
        self.catalogProvider = catalogProvider
    }

    init(catalogProvider: @escaping @Sendable () -> OrganizationCatalog) {
        self.engine = RiskEngine()
        self.catalogProvider = catalogProvider
    }

    @concurrent func analyze(_ text: String, inputType: InputType) async throws -> AnalysisResult {
        try engine.analyze(text, inputType: inputType, catalog: catalogProvider())
    }
}
