import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class AnalysisViewModel {
    enum State {
        case idle
        case extractingText
        case analyzing
        case success(AnalysisResult)
        case failure(String)
    }

    var text = ""
    var inputType: InputType = .message
    private(set) var state: State = .idle
    /// Confiance de la dernière lecture d'image (0…1), pour avertir l'utilisateur si elle est faible.
    private(set) var ocrConfidence: Double?

    private let analyzer: any RiskAnalysisService
    private let ocr: OCRService
    /// Identifie l'opération en cours : une opération annulée ou remplacée ne modifie plus l'état.
    private var generation = 0
    /// Annule le travail réellement en cours (lecture d'image ou analyse).
    private var cancelWork: (() -> Void)?

    init(
        analyzer: any RiskAnalysisService = OnlineServices.makeAnalyzer(),
        ocr: OCRService = OCRService()
    ) {
        self.analyzer = analyzer
        self.ocr = ocr
    }

    var isProcessing: Bool {
        switch state {
        case .extractingText, .analyzing: true
        default: false
        }
    }

    var result: AnalysisResult? {
        if case .success(let value) = state { value } else { nil }
    }

    var errorMessage: String? {
        if case .failure(let message) = state { message } else { nil }
    }

    var canAnalyze: Bool {
        !isProcessing && !text.allSatisfy(\.isWhitespace)
    }

    /// Remet l'écran à zéro après un collage ou une modification du texte.
    func resetResult() {
        guard !isProcessing else { return }
        state = .idle
    }

    func showError(_ message: String) {
        cancelCurrent()
        state = .failure(message)
    }

    func cancelCurrent() {
        generation += 1
        cancelWork?()
        cancelWork = nil
        if isProcessing { state = .idle }
    }

    // MARK: - Lecture d'une image

    func recognizeImage(_ data: Data) async {
        cancelCurrent()
        let token = generation
        state = .extractingText
        ocrConfidence = nil

        let ocr = self.ocr
        let task = Task { try await ocr.recognizeText(in: data) }
        cancelWork = { task.cancel() }
        do {
            let output = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard token == generation else { return }
            text = output.text
            inputType = .screenshot
            ocrConfidence = output.confidence
            state = .idle
        } catch is CancellationError {
            return
        } catch {
            guard token == generation else { return }
            state = .failure(error.localizedDescription)
        }
    }

    // MARK: - Analyse

    /// Retourne le résultat, ou nil si l'analyse a échoué, a été annulée ou remplacée par une autre.
    func analyze() async -> AnalysisResult? {
        guard canAnalyze else { return nil }   // empêche les doubles appuis
        cancelCurrent()
        let token = generation
        state = .analyzing

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let type: InputType = inputType == .screenshot ? .screenshot : (trimmed.hasPrefix("http") ? .url : .message)
        let analyzer = self.analyzer

        let signpost = Perf.signposter.beginInterval("action → resultat")
        let start = ContinuousClock.now
        defer {
            Perf.signposter.endInterval("action → resultat", signpost)
            Perf.logDuration("action → resultat", since: start)
        }

        let task = Task { try await analyzer.analyze(trimmed, inputType: type) }
        cancelWork = { task.cancel() }
        do {
            let analysis = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard token == generation else { return nil }
            state = .success(analysis)
            return analysis
        } catch is CancellationError {
            return nil
        } catch {
            guard token == generation else { return nil }
            state = .failure("L’analyse n’a pas pu aboutir. Réessayez.")
            return nil
        }
    }
}
