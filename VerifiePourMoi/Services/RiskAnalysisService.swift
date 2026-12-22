import Foundation

nonisolated protocol RiskAnalysisService: Sendable {
    /// S'exécute hors du MainActor et se termine par `CancellationError` si la tâche est annulée.
    @concurrent func analyze(_ text: String, inputType: InputType) async throws -> AnalysisResult
}
