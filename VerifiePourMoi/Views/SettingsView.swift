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

/// Réglages du moteur d'analyse V2 (version de test) : mode d'affichage et envoi optionnel du texte au serveur.
private struct EngineSection: View {
    @AppStorage(V2Preferences.modeKey) private var mode = V2Preferences.Mode.v2.rawValue
    @AppStorage(V2Preferences.remoteTextKey) private var remoteText = false
    @AppStorage(V2Preferences.semanticKey) private var semantic = false

    var body: some View {
        Section {
            Picker("Moteur affiché", selection: $mode) {
                Text("V2").tag(V2Preferences.Mode.v2.rawValue)
                Text("Actuel (v1)").tag(V2Preferences.Mode.v1.rawValue)
                Text("Comparer (Shadow)").tag(V2Preferences.Mode.shadow.rawValue)
            }
            Toggle("Vérification complémentaire du texte par le serveur", isOn: $remoteText)
            // Proposé seulement si le modèle de l'appareil est prêt ; l'analyse fonctionne pleinement sans.
            if V2SemanticSupport.isAvailable {
                Toggle("Analyse sémantique sur l’appareil", isOn: $semantic)
            }
        } header: {
            Text("Moteur d’analyse (test)")
        } footer: {
            Text("En mode Comparer, le résultat de l’ancien moteur est affiché et les écarts avec V2 sont comptés sur l’appareil, sans conserver le contenu. L’envoi du texte au serveur est désactivé par défaut ; en cas d’échec réseau, le résultat local est conservé et indiqué comme non vérifié à distance.")
        }
    }
}

/// Versions des données utilisées par l'analyse : utile pour comparer avec le serveur lors des tests.
private struct DataVersionsSection: View {
    @State private var rules = "…"
    @State private var threats = "…"
    @State private var phones = "…"

    var body: some View {
        Section {
            LabeledContent("Règles V2", value: rules)
            LabeledContent("Liste de menaces", value: threats)
            LabeledContent("Base de numéros", value: phones)
        } header: {
            Text("Versions des données (test)")
        } footer: {
            Text("« Aucune » signifie qu'aucun jeu signé n'a encore été installé : l'app utilise alors ses règles locales.")
        }
        .task {
            if let loaded = OnlineServices.v2Engines.load() {
                rules = loaded.engine.rules.rulesVersion + (loaded.fromUpdate ? " (mise à jour)" : " (embarquées)")
            } else {
                rules = "indisponibles"
            }
            threats = await OnlineServices.threatCache.currentVersion() ?? "Aucune"
            let phoneDatabase = await OnlineServices.phoneStore.snapshot().database
            phones = phoneDatabase.map { "\($0.version) · \($0.count) numéros" } ?? "Aucune"
        }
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
                EngineSection()
                DataVersionsSection()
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
