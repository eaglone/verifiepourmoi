import SwiftUI

/// Réglages > « Informations légales et confidentialité ». Tous les textes sont embarqués : lisibles hors connexion.
struct LegalHubView: View {
    private let content = LegalContent.shared

    var body: some View {
        List {
            #if DEBUG
            if let content, !content.publishable {
                Section {
                    Label("Version de travail : des informations juridiques restent « À COMPLÉTER AVANT PUBLICATION ».", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }
            }
            #endif

            Section("Mes données") {
                NavigationLink("Mes données personnelles") { MyDataView() }
            }

            if let content {
                Section("Documents") {
                    ForEach(content.documents) { document in
                        NavigationLink {
                            LegalDocumentView(document: document)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(document.title)
                                Text(document.versionDescription)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Section {
                    Text("Aucune offre payante ni aucun abonnement n’est proposé dans cette version : il n’y a donc ni conditions générales de vente, ni gestion d’abonnement.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text("Les documents juridiques sont momentanément indisponibles. Réinstallez l’application ou contactez l’éditeur.")
                }
            }
        }
        .navigationTitle("Informations légales et confidentialité")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Hub légal") {
    NavigationStack { LegalHubView() }
}
