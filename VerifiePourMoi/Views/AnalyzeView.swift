import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct AnalyzeView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("automaticSave") private var automaticSave = false
    @State private var viewModel = AnalysisViewModel()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingResult = false
    @State private var resultSaved = false
    @State private var saveErrorMessage: String?
    @FocusState private var textEditorFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Un doute sur un message ?")
                        .font(.largeTitle.bold())
                    Text("Collez son texte ou choisissez une capture. L’analyse se fait sur cet iPhone.")
                        .foregroundStyle(.secondary)

                    Button {
                        let pasteboard = UIPasteboard.general
                        if let string = pasteboard.string, !string.isEmpty {
                            viewModel.text = string
                            viewModel.inputType = .message
                            viewModel.resetResult()
                        } else if let image = pasteboard.image, let data = image.pngData() {
                            // Capture d'écran copiée (ex. « Copier » depuis l'aperçu d'une capture) : lecture du texte.
                            Task { await viewModel.recognizeImage(data) }
                        }
                    } label: {
                        Label("Coller un message ou une capture", systemImage: "doc.on.clipboard")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, minHeight: 58)
                    }
                    .buttonStyle(.borderedProminent)

                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("Choisir une capture d’écran", systemImage: "photo")
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.bordered)

                    ShareGuideView()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Texte à vérifier").font(.headline)
                        TextEditor(text: $viewModel.text)
                            .frame(minHeight: 180)
                            .padding(8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("Texte à vérifier, modifiable")
                            .focused($textEditorFocused)
                        if viewModel.inputType == .screenshot {
                            Text("Texte extrait de l’image : corrigez-le, puis confirmez en touchant « Vérifier ce message ».")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let confidence = viewModel.ocrConfidence, confidence < 0.5 {
                                Label("La lecture de l’image est peu sûre. Relisez le texte et corrigez-le si besoin.", systemImage: "exclamationmark.triangle")
                                    .font(.footnote)
                                    .labelStyle(.tintedIcon(.orange))
                            }
                        }
                    }

                    if let error = viewModel.errorMessage ?? saveErrorMessage {
                        ErrorMessageView(message: error)
                    }

                    switch viewModel.state {
                    case .extractingText:
                        ProgressView("Lecture de l’image…").frame(maxWidth: .infinity)
                    case .analyzing:
                        ProgressView("Analyse en cours…").frame(maxWidth: .infinity)
                    case .idle, .success, .failure:
                        EmptyView()
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    textEditorFocused = false
                    Task {
                        if let result = await viewModel.analyze() {
                            AdCoordinator.shared.recordAnalysis()
                            resultSaved = false
                            if automaticSave {
                                save(result)
                            }
                            showingResult = true
                        }
                    }
                } label: {
                    Label("Vérifier ce message", systemImage: "checkmark.shield")
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canAnalyze)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle("Analyser")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Terminé") { textEditorFocused = false }
                }
            }
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                Task {
                    defer { selectedPhoto = nil }   // libère l'élément de photothèque dès la lecture terminée
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else {
                            viewModel.showError("Impossible de lire la capture d’écran.")
                            return
                        }
                        await viewModel.recognizeImage(data)
                    } catch {
                        // Message français maîtrisé : jamais le texte technique de l'erreur système.
                        viewModel.showError("Impossible de lire la capture d’écran.")
                    }
                }
            }
            .onChange(of: showingResult) { _, isShowing in
                // Publicité courte seulement une fois le résultat quitté, jamais pendant sa lecture.
                if !isShowing { AdCoordinator.shared.resultDismissed() }
            }
            .navigationDestination(isPresented: $showingResult) {
                if let result = viewModel.result {
                    ResultView(result: result, isSaved: resultSaved) {
                        save(result)
                    }
                }
            }
        }
    }

    private func save(_ result: AnalysisResult) {
        guard !resultSaved else { return }
        do {
            try Perf.measure("enregistrement swiftdata") {
                modelContext.insert(SavedAnalysis(result: result))
                try modelContext.save()
            }
            resultSaved = true
            saveErrorMessage = nil
        } catch {
            saveErrorMessage = "L’analyse n’a pas pu être enregistrée."
        }
    }
}
