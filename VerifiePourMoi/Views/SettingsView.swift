import StoreKit
import SwiftData
import SwiftUI

/// Achat unique pour retirer les publicités, et restauration d'un achat existant.
private struct AdFreeSection: View {
    private let store = PurchaseStore.shared
    // Le statut n'est connu qu'après la mise à jour du consentement : on le relit à l'affichage.
    @State private var showsPrivacyOptions = AdPrivacyOptions.isRequired

    var body: some View {
        Section {
            if store.isAdFree {
                Label("Publicités retirées. Merci pour votre soutien !", systemImage: "checkmark.seal.fill")
                    .labelStyle(.tintedIcon(.green))
            } else {
                Button {
                    Task { await store.purchase() }
                } label: {
                    HStack {
                        Text("Retirer les publicités")
                        Spacer()
                        // Prix localisé fourni par l'App Store (2,99 €).
                        Text(store.product?.displayPrice ?? "2,99 €").foregroundStyle(.secondary)
                    }
                }
                .disabled(store.isWorking)
                Button("Restaurer mon achat") {
                    Task { await store.restore() }
                }
                .disabled(store.isWorking)
            }
            if showsPrivacyOptions {
                Button("Options de confidentialité publicitaire") {
                    Task { await AdPrivacyOptions.present() }
                }
            }
            if let message = store.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Publicités")
        } footer: {
            Text("Une courte publicité peut apparaître après quelques analyses. Un achat unique la supprime définitivement.")
        }
        .task { showsPrivacyOptions = AdPrivacyOptions.isRequired }
    }
}

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("automaticSave") private var automaticSave = false
    @AppStorage("hideSensitiveHistory") private var hideSensitiveHistory = true
    @State private var showingDeleteConfirmation = false
    @State private var deletionFailed = false
    #if DEBUG
    @AppStorage(Perf.diagnosticsKey) private var diagnosticsEnabled = false
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section("Historique") {
                    Toggle("Enregistrer automatiquement les analyses", isOn: $automaticSave)
                    Toggle("Masquer le contenu sensible dans l’historique", isOn: $hideSensitiveHistory)
                    Button("Effacer toutes mes données", role: .destructive) {
                        showingDeleteConfirmation = true
                    }
                }
                AdFreeSection()
                Section("À propos") {
                    NavigationLink("Informations légales et confidentialité") { LegalHubView() }
                }
                #if DEBUG
                // Visible uniquement dans les builds Debug. Ne journalise que des durées, jamais de contenu.
                Section("Diagnostic (Debug)") {
                    Toggle("Journaliser les durées", isOn: $diagnosticsEnabled)
                }
                #endif
            }
            .navigationTitle("Réglages")
            .confirmationDialog("Effacer toutes vos données ?", isPresented: $showingDeleteConfirmation) {
                Button("Effacer toutes mes données", role: .destructive) {
                    automaticSave = false
                    hideSensitiveHistory = true
                    Task {
                        // Suppression groupée hors du MainActor, sans charger l'historique en mémoire.
                        do {
                            try await HistoryStore(modelContainer: modelContext.container).deleteAll()
                        } catch {
                            deletionFailed = true
                        }
                    }
                }
            } message: {
                Text("Les analyses enregistrées seront supprimées de cet iPhone.")
            }
            .alert("Opération impossible", isPresented: $deletionFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Les données n’ont pas pu être effacées. Réessayez.")
            }
        }
    }
}
