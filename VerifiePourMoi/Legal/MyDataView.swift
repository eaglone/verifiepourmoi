import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Export JSON de l'historique local (portabilité). Ne contient que ce qui est déjà enregistré sur l'iPhone.
nonisolated struct HistoryExport: Transferable, Sendable {
    nonisolated struct Item: Codable, Sendable, Equatable {
        let date: Date
        let inputType: String
        let excerpt: String
        let score: Int
        let riskLevel: String
    }

    let items: [Item]

    static func encode(_ items: [Item]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(items)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { export in
            try encode(export.items)
        }
    }
}

/// Réglages > Informations légales > « Mes données personnelles ».
/// Il n'existe pas de compte : tout ce qui est stocké l'est sur l'iPhone et se gère ici.
struct MyDataView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedAnalysis.date, order: .reverse) private var analyses: [SavedAnalysis]
    @AppStorage(ConsentKeys.hideSensitiveHistory) private var hideSensitiveHistory = true
    @AppStorage(TermsAcceptance.versionKey) private var acceptedVersion = ""
    @AppStorage(TermsAcceptance.dateKey) private var acceptedDate = ""
    @State private var confirmingHistoryDeletion = false
    @State private var confirmingWithdrawal = false
    @State private var deletionFailed = false

    private let content = LegalContent.shared

    private var exportItems: [HistoryExport.Item] {
        analyses.map {
            HistoryExport.Item(date: $0.date, inputType: $0.inputTypeRaw, excerpt: $0.textExcerpt, score: $0.score, riskLevel: $0.riskLevelRaw)
        }
    }

    var body: some View {
        List {
            Section {
                OnlineVerificationToggle()
                AutomaticSaveToggle()
                Toggle("Masquer le contenu sensible dans l’historique", isOn: $hideSensitiveHistory)
                Button("Retirer tous mes consentements facultatifs") { confirmingWithdrawal = true }
            } header: {
                Text("Mes préférences")
            } footer: {
                Text("Chaque réglage est indépendant et désactivé par défaut lorsqu’il envoie des données ou conserve des analyses. Vérification en ligne : \(OnlineVerificationToggle.detail)")
            }

            Section("Conditions d’utilisation") {
                if acceptedVersion.isEmpty {
                    Text("Aucune acceptation enregistrée.")
                } else {
                    Text("Version \(acceptedVersion) acceptée\(acceptedDate.isEmpty ? "" : " le \(LegalDocument.longDate(acceptedDate))").")
                }
            }

            Section {
                LabeledContent("Analyses enregistrées", value: "\(analyses.count)")
                ShareLink(item: HistoryExport(items: exportItems), preview: SharePreview("Historique Vérifie pour moi")) {
                    Label("Exporter mon historique (JSON)", systemImage: "square.and.arrow.up")
                }
                .disabled(analyses.isEmpty)
                Button("Effacer mon historique local", role: .destructive) { confirmingHistoryDeletion = true }
                    .disabled(analyses.isEmpty)
            } header: {
                Text("Sur cet iPhone")
            } footer: {
                Text("Les analyses, les captures et les réglages restent sur cet iPhone. Supprimer l’application efface toutes les données locales.")
            }

            Section {
                if let email = content?.contact.email, let mail = Self.mailURL(email: email) {
                    Link(destination: mail) { Label("Écrire à l’éditeur pour exercer mes droits", systemImage: "envelope") }
                } else {
                    Text("Les coordonnées de l’éditeur seront affichées ici à la publication.")
                }
                if let base = content?.contact.siteBaseUrl, let url = URL(string: base)?.appending(path: "privacy-choices") {
                    Link(destination: url) { Label("Formulaire de demande en ligne", systemImage: "globe") }
                }
            } header: {
                Text("Accès, rectification, effacement, opposition, limitation, portabilité")
            } footer: {
                Text("Délai de réponse : un mois à compter de la réception de la demande, prolongeable de deux mois si nécessaire (vous en êtes informé). Nous demandons uniquement les informations nécessaires pour vérifier votre identité. Vous pouvez saisir la CNIL : cnil.fr/fr/plaintes.")
            }

            Section("Compte") {
                Text("Il n’existe pas de compte utilisateur dans cette application : il n’y a donc aucun compte à supprimer.")
            }
        }
        .navigationTitle("Mes données personnelles")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Effacer l’historique local ?", isPresented: $confirmingHistoryDeletion, titleVisibility: .visible) {
            Button("Effacer l’historique", role: .destructive) {
                Task {
                    do {
                        try await HistoryStore(modelContainer: modelContext.container).deleteAll()
                    } catch {
                        deletionFailed = true
                    }
                }
            }
        } message: {
            Text("Les analyses enregistrées seront supprimées de cet iPhone. Cette action est définitive.")
        }
        .confirmationDialog("Retirer vos consentements facultatifs ?", isPresented: $confirmingWithdrawal, titleVisibility: .visible) {
            Button("Tout retirer", role: .destructive) { ConsentKeys.withdrawAll() }
        } message: {
            Text("La vérification en ligne et l’enregistrement automatique seront désactivés. Votre historique actuel n’est pas effacé.")
        }
        .alert("Opération impossible", isPresented: $deletionFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Les données n’ont pas pu être effacées. Réessayez.")
        }
    }

    static func mailURL(email: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = email
        components.queryItems = [URLQueryItem(name: "subject", value: "Vérifie pour moi : demande relative à mes données personnelles")]
        return components.url
    }
}

#Preview("Mes données, texte très grand") {
    NavigationStack { MyDataView() }
        .modelContainer(for: SavedAnalysis.self, inMemory: true)
        .dynamicTypeSize(.accessibility3)
}
