import SwiftUI

struct ResultView: View {
    let result: AnalysisResult
    let isSaved: Bool
    let onSave: () -> Void

    private var shareSummary: String {
        "J’ai vérifié un message avec Vérifie pour moi. Niveau indicatif : \(result.level.title). \(result.signals.count) élément(s) suspect(s) relevé(s). Peux-tu m’aider à vérifier auprès de la source officielle ? Le contenu du message n’est pas inclus."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                AnalysisSummaryView(result: result)

                VStack(spacing: 10) {
                    ShareLink(item: shareSummary) {
                        Label("Demander à un proche", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        onSave()
                    } label: {
                        Label(isSaved ? "Analyse enregistrée" : "Enregistrer cette analyse", systemImage: isSaved ? "checkmark" : "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSaved)
                }
                .controlSize(.large)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Démarches officielles en France").font(.title3.bold())
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ResultDisclaimer.ifAlreadyReplied)
                                .font(.footnote)
                            ForEach(ResultDisclaimer.officialLinks, id: \.url) { link in
                                if let url = URL(string: link.url) { Link(link.title, destination: url) }
                            }
                            Text(ResultDisclaimer.emergency)
                                .font(.footnote)
                            if let limits = LegalContent.shared?.document("limites") {
                                NavigationLink("Limites de l’analyse") { LegalDocumentView(document: limits) }
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Résultat")
    }
}
