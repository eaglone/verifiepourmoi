import SwiftUI

/// Premier lancement (ou nouvelle version des conditions). Quatre parties distinctes :
/// 1. acceptation des CGU (seule condition pour continuer) ;
/// 2. information sur la confidentialité (aucune case à cocher : ce n'est pas un consentement) ;
/// 3. autorisations iOS (aucune demandée au démarrage) ;
/// 4. options facultatives, désactivées par défaut et indépendantes de l'acceptation des CGU.
struct LegalOnboardingView: View {
    let content: LegalContent
    @AppStorage(TermsAcceptance.versionKey) private var acceptedVersion = ""
    @AppStorage(TermsAcceptance.dateKey) private var acceptedDate = ""
    @State private var acceptsTerms = false

    private var terms: LegalDocument? { content.document("cgu") }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Vérifie pour moi vous aide à repérer les tentatives d’arnaque. C’est une aide à la vigilance : elle ne garantit pas l’authenticité d’un message.")
                }

                Section {
                    if let terms {
                        NavigationLink("Lire les conditions d’utilisation") { LegalDocumentView(document: terms) }
                    }
                    Toggle("J’ai lu et j’accepte les conditions d’utilisation", isOn: $acceptsTerms)
                } header: {
                    Text("1. Conditions d’utilisation")
                } footer: {
                    Text("Cette acceptation est nécessaire pour utiliser l’application. Elle ne vaut pas consentement aux options facultatives ci-dessous.")
                }

                Section {
                    Text("L’analyse se fait sur votre iPhone. Les messages et les captures ne sont pas envoyés à nos serveurs. Rien n’est conservé sans votre action, sauf si vous enregistrez une analyse.")
                    if let privacy = content.document("confidentialite") {
                        NavigationLink("Lire la politique de confidentialité") { LegalDocumentView(document: privacy) }
                    }
                } header: {
                    Text("2. Confidentialité")
                } footer: {
                    Text("Information : aucune case à cocher n’est requise ici.")
                }

                Section {
                    Text("Aucune autorisation n’est demandée au démarrage. Pour analyser une capture, vous choisissez vous-même l’image dans le sélecteur de photos d’iOS ; l’application n’accède pas à toute votre photothèque.")
                } header: {
                    Text("3. Autorisations iOS")
                }

                Section {
                    OnlineVerificationToggle()
                    AutomaticSaveToggle()
                } header: {
                    Text("4. Options facultatives")
                } footer: {
                    Text("Désactivées par défaut. Avant 15 ans, la vérification en ligne ne doit être activée qu’avec l’accord d’un parent. Vous pouvez les modifier à tout moment dans Réglages > Informations légales et confidentialité > Mes données personnelles.")
                }

                Section {
                    Button("Continuer") { accept() }
                        .disabled(!acceptsTerms)
                }
            }
            .navigationTitle("Bienvenue")
        }
        .interactiveDismissDisabled()
    }

    private func accept() {
        guard let terms else { return }
        acceptedDate = Date.now.formatted(.iso8601.year().month().day())
        acceptedVersion = terms.version
    }
}

#Preview("Onboarding, texte très grand") {
    if let content = LegalContent.shared {
        LegalOnboardingView(content: content)
            .dynamicTypeSize(.accessibility3)
    }
}
