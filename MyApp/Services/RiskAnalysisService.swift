import Foundation

protocol RiskAnalysisService: Sendable {
    func analyze(_ text: String, inputType: InputType) async -> AnalysisResult
}
