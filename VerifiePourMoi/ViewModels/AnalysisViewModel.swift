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
            // Les contenus de QR codes sont ajoutés au texte pour être analysés comme des liens ou du texte ordinaire.
            text = ([output.text].filter { !$0.isEmpty } + output.qrPayloads.map { "QR : \($0)" }).joined(separator: "\n")
            inputType = .screenshot
            ocrConfidence = output.confidence
            state = .idle
        } catch is CancellationError {
            return
        } catch {
            guard token == generation else { return }
            // Message français maîtrisé : une erreur inattendue ne doit jamais afficher un texte technique.
            state = .failure((error as? OCRError)?.errorDescription ?? OCRError.failed.errorDescription ?? "La lecture de l’image a échoué.")
        }
    }

    // MARK: - Analyse

    /// `.url` seulement si tout le texte est un seul lien http(s) avec un hôte (schéma insensible à la casse) ;
    /// un message qui contient ou commence par « http… » sans être un lien reste un message.
    nonisolated static func detectInputType(of trimmedText: String) -> InputType {
        guard !trimmedText.contains(where: \.isWhitespace),
              let url = URL(string: trimmedText),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty
        else { return .message }
        return .url
    }

    /// Retourne le résultat, ou nil si l'analyse a échoué, a été annulée ou remplacée par une autre.
    func analyze() async -> AnalysisResult? {
        guard canAnalyze else { return nil }   // empêche les doubles appuis
        cancelCurrent()
        let token = generation
        state = .analyzing

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let type: InputType = inputType == .screenshot ? .screenshot : Self.detectInputType(of: trimmed)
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
