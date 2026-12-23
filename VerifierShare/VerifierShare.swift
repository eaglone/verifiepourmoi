import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Extension de partage : « Partager → Vérifie pour moi » depuis Mail, Messages, WhatsApp, Photos, Safari…
/// L'analyse se fait entièrement sur l'appareil, avec le même moteur que l'app. Rien n'est enregistré ni envoyé.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let root = ShareRootView(
            model: ShareModel(context: extensionContext),
            close: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }
}

/// Lit le contenu partagé (texte, lien, image) puis l'analyse.
@MainActor @Observable
final class ShareModel {
    enum State {
        case loading
        case result(AnalysisResult)
        case failure(String)
    }

    private(set) var state: State = .loading
    private let context: NSExtensionContext?

    init(context: NSExtensionContext?) {
        self.context = context
    }

    func run() async {
        do {
            let (text, type) = try await collectContent()
            state = .result(try Self.analyze(text, inputType: type))
        } catch let error as LocalizedError {
            state = .failure(error.errorDescription ?? "L’analyse a échoué.")
        } catch {
            state = .failure("L’analyse a échoué. Réessayez depuis l’app.")
        }
    }

    private struct RulesUnavailable: LocalizedError {
        var errorDescription: String? { "Les règles d’analyse sont indisponibles. Ouvrez l’app Vérifie pour moi et réessayez." }
    }

    /// Moteur V2 avec les règles incluses dans l'extension. Analyse locale uniquement : l'extension ne consulte ni
    /// la base de numéros ni la liste de menaces et n'envoie rien au serveur.
    private static func analyze(_ text: String, inputType: InputType) throws -> AnalysisResult {
        guard let url = Bundle.main.url(forResource: "rules-v2", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rules = try? V2RulesValidator.decode(data)
        else { throw RulesUnavailable() }

        var input = V2Input(text: text, channel: inputType == .url ? "web" : "unknown")
        if inputType == .screenshot { input.ocr = true }
        let output = V2Engine(rules: rules).analyze(input)

        let now = Date()
        let freshness = V2Freshness(
            rulesVersion: rules.rulesVersion, rulesDate: rules.generatedAt, rulesInstalledFromUpdate: false,
            phoneBaseVersion: nil, phoneBaseExpiry: nil, threatListVersion: nil, threatListExpiry: nil,
            publicSuffixListDate: PublicSuffixList.embeddedListDate)
        let report = V2Presenter.report(from: output, remote: .notRequested, freshness: freshness, now: now, ocr: inputType == .screenshot)
        return V2Presenter.analysisResult(output: output, report: report, text: text, inputType: inputType)
    }

    private nonisolated func loadData(from provider: NSItemProvider, as type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? EmptyContent())
                }
            }
        }
    }

    private struct EmptyContent: LocalizedError {
        var errorDescription: String? { "Aucun texte à analyser dans ce contenu partagé." }
    }

    /// Rassemble le texte de tout ce qui est partagé. Une image passe par la lecture de texte (OCR) de l'app.
    private func collectContent() async throws -> (String, InputType) {
        var parts: [String] = []
        var type = InputType.message

        for case let item as NSExtensionItem in context?.inputItems ?? [] {
            if let attributed = item.attributedContentText?.string, !attributed.isEmpty { parts.append(attributed) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    let data = try await loadData(from: provider, as: .image)
                    parts.append(try await OCRService().recognizeText(in: data).text)
                    type = .screenshot
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    let data = try await loadData(from: provider, as: .url)
                    if let string = String(data: data, encoding: .utf8) { parts.append(string) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    let data = try await loadData(from: provider, as: .plainText)
                    if let string = String(data: data, encoding: .utf8) { parts.append(string) }
                }
            }
        }

        // Le même texte peut arriver deux fois (contenu attribué + pièce jointe) : on retire les doublons.
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0).inserted }
        let text = unique.joined(separator: "\n")
        guard !text.allSatisfy(\.isWhitespace) else { throw EmptyContent() }
        return (text, type)
    }
}

struct ShareRootView: View {
    let model: ShareModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch model.state {
                    case .loading:
                        ProgressView("Analyse en cours…")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    case .result(let result):
                        AnalysisSummaryView(result: result)
                    case .failure(let message):
                        ErrorMessageView(message: message)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Vérifie pour moi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Terminé", action: close)
                }
            }
        }
        .task { await model.run() }
    }
}
