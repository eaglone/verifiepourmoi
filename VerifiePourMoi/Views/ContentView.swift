import SwiftUI

struct ContentView: View {
    @AppStorage(TermsAcceptance.versionKey) private var acceptedTermsVersion = ""
    private let legalContent = LegalContent.shared

    private var needsOnboarding: Binding<Bool> {
        Binding(
            get: { TermsAcceptance.needsAcceptance(content: legalContent, acceptedVersion: acceptedTermsVersion) },
            set: { _ in }
        )
    }

    var body: some View {
        // L'API `Tab` construit le contenu de chaque onglet seulement quand il est affiché :
        // l'écran d'analyse est utilisable sans attendre l'historique ni les réglages.
        TabView {
            Tab("Analyser", systemImage: "checkmark.shield") {
                AnalyzeView()
            }
            Tab("Appels", systemImage: "phone.badge.checkmark") {
                CallsView()
            }
            Tab("Historique", systemImage: "clock") {
                HistoryView()
            }
            Tab("Réglages", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .fullScreenCover(isPresented: needsOnboarding) {
            if let legalContent {
                LegalOnboardingView(content: legalContent)
            }
        }
    }
}
