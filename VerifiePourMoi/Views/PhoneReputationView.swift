import SwiftUI

/// Résultat de la vérification de réputation d'un numéro : base locale d'abord, serveur seulement sur demande explicite.
struct PhoneReputationResultView: View {
    let number: String

    @State private var verdict: PhoneReputationVerdict?
    @State private var invalidNumber = false
    @State private var serverVerdict: PhoneReputationVerdict?
    @State private var serverError: String?
    @State private var isAskingServer = false
    @State private var confirmingServerCheck = false
    @State private var showingReport = false
    @State private var showingExplanation = false

    private var serverAvailable: Bool { PhoneReputationConfig.baseURL != nil }
    /// Le résultat du serveur, s'il existe, remplace celui de la base locale.
    private var shown: PhoneReputationVerdict? { serverVerdict ?? verdict }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if invalidNumber {
                    ErrorMessageView(message: "Ce numéro n’est pas valide. Saisissez-le avec son indicatif, par exemple 06 12 34 56 78 ou +33 6 12 34 56 78.")
                } else if let shown {
                    let presentation = PhoneReputationPresenter.present(shown)
                    PhoneReputationCard(e164: shown.e164, presentation: presentation)

                    if let notice = presentation.dataNotice {
                        Label(notice, systemImage: "clock.badge.exclamationmark")
                            .font(.footnote)
                            .labelStyle(.tintedIcon(.orange))
                    }

                    actions
                    explanation
                } else {
                    ProgressView("Recherche…").frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Réputation du numéro")
        .navigationBarTitleDisplayMode(.inline)
        .task { await lookupLocally() }
        .sheet(isPresented: $showingReport) {
            ReportPhoneView(initialNumber: number)
        }
        .confirmationDialog("Envoyer ce numéro au serveur ?", isPresented: $confirmingServerCheck, titleVisibility: .visible) {
            Button("Envoyer le numéro") { Task { await askServer() } }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le numéro complet sera envoyé au serveur de Vérifie pour moi pour consulter sa réputation. Aucun autre élément n’est transmis (ni contacts, ni historique d’appels, ni message).")
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 12) {
            if serverAvailable {
                Button {
                    confirmingServerCheck = true
                } label: {
                    if isAskingServer {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        Label("Vérifier auprès du serveur", systemImage: "network")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isAskingServer)
                if let serverError {
                    ErrorMessageView(message: serverError)
                }
            }
            Button {
                showingReport = true
            } label: {
                Label("Signaler ce numéro", systemImage: "exclamationmark.bubble")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
    }

    private var explanation: some View {
        DisclosureGroup(isExpanded: $showingExplanation) {
            VStack(alignment: .leading, spacing: 10) {
                Text("**Numéro signalé et vérifié** : le numéro figure parmi les menaces confirmées après vérification.")
                Text("**À vérifier** : des signalements existent, mais ils ne suffisent pas à confirmer une fraude. Un signalement isolé n’est pas une preuve.")
                Text("**Inconnu** : le numéro n’est pas dans notre base. Ce n’est jamais une garantie de fiabilité.")
                Text("La **confiance** indique la solidité des données disponibles ; elle est distincte du risque.")
                Text("Les données viennent de signalements, vérifiés avant publication, et de listes signées par l’éditeur. Rien n’est bloqué sans votre accord : le blocage des fraudes vérifiées est une option de l’onglet Appels, désactivée par défaut.")
            }
            .font(.footnote)
            .padding(.top, 6)
        } label: {
            Label("Comprendre ce résultat", systemImage: "info.circle")
                .font(.headline)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func lookupLocally() async {
        guard let e164 = PhoneNumberAnalyzer.normalize(number) else { invalidNumber = true; return }
        verdict = await OnlineServices.phoneStore.lookup(e164)
    }

    private func askServer() async {
        guard let e164 = PhoneNumberAnalyzer.normalize(number), let client = OnlineServices.phoneClient else { return }
        isAskingServer = true
        serverError = nil
        defer { isAskingServer = false }
        do {
            let response = try await client.check(phoneNumber: e164)
            serverVerdict = PhoneReputationVerdict(
                e164: e164, status: response.reputationStatus, confidence: response.confidence,
                threatCategory: response.threatCategory, numberCategory: response.numberCategory, source: .server)
        } catch let error as PhoneReputationError {
            switch error {
            case .transport: serverError = "Impossible de joindre le serveur. Le résultat de la base locale reste affiché."
            case .rateLimited: serverError = "Trop de demandes, réessayez plus tard."
            case .unavailable: serverError = "Le service est momentanément indisponible."
            default: serverError = "La vérification auprès du serveur n’a pas pu aboutir."
            }
        } catch {
            serverError = "La vérification auprès du serveur n’a pas pu aboutir."
        }
    }
}

/// Carte de résultat : le ton visuel suit les règles de produit (rouge = menace vérifiée uniquement).
struct PhoneReputationCard: View {
    let e164: String
    let presentation: PhoneReputationPresentation

    private var tint: Color {
        switch presentation.tone {
        case .strongWarning: .red
        case .toVerify: .orange
        case .neutral: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: presentation.symbol)
                    .font(.largeTitle)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(presentation.title).font(.title3.bold()).foregroundStyle(tint)
                    Text(e164).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text(presentation.summary).font(.body)

            if !presentation.details.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(presentation.details, id: \.self) { line in
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Label(presentation.spoofingNotice, systemImage: "exclamationmark.triangle")
                .font(.footnote.weight(.semibold))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(tint.opacity(0.5), lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }
}

/// État de la base de réputation : version, validité et dates réelles de mise à jour.
struct PhoneReputationStatusCard: View {
    @AppStorage(OnlinePreferences.key) private var onlineEnabled = false
    @State private var info: (database: PhoneReputationDatabase?, state: PhoneReputationSyncState)?
    @State private var isSyncing = false
    @State private var message: String?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Base de réputation des numéros", systemImage: "externaldrive.badge.checkmark")
                    .font(.headline)
                if let database = info?.database {
                    Text("\(database.count) numéro(s) dans la base")
                        .font(.title3.bold().monospacedDigit())
                    Text("Version \(database.version). Valable jusqu’au \(database.expiresAt.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.footnote)
                    if database.isExpired() {
                        Label("Base ancienne : les résultats peuvent être dépassés.", systemImage: "clock.badge.exclamationmark")
                            .font(.footnote).labelStyle(.tintedIcon(.orange))
                    }
                } else {
                    Text("Aucune base téléchargée pour l’instant. Les numéros non trouvés sont affichés comme « inconnus ».")
                        .font(.footnote)
                }
                if let synced = info?.state.lastSyncedAt {
                    Text("Dernière mise à jour reçue : \(synced.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let attempt = info?.state.lastAttemptAt, let code = info?.state.lastOutcome {
                    Text("Dernière tentative : \(attempt.formatted(date: .abbreviated, time: .shortened)) — \(Self.outcomeText(code))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let checked = info?.state.lastCheckedAt {
                    Text("Dernière vérification : \(checked.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !onlineEnabled {
                    Label("Activez la vérification en ligne dans Réglages pour recevoir les mises à jour.", systemImage: "wifi.slash")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if PhoneReputationConfig.baseURL == nil {
                    Label("Le serveur de réputation n’est pas encore disponible dans cette version.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }

                Button {
                    Task { await refresh() }
                } label: {
                    if isSyncing {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        Label("Actualiser la base", systemImage: "arrow.clockwise").frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isSyncing || !onlineEnabled)

                NavigationLink {
                    ReportsTrackingView()
                } label: {
                    Label("Mes signalements", systemImage: "list.bullet.clipboard").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
        .task { info = await OnlineServices.phoneStore.snapshot() }
    }

    private static func outcomeText(_ code: String) -> String {
        switch code {
        case "installed": "base téléchargée et vérifiée"
        case "up_to_date": "base déjà à jour"
        case "nothing_published": "rien de publié par le serveur"
        case "offline": "serveur injoignable"
        case "rejected": "mise à jour refusée (vérification échouée)"
        default: "échec"
        }
    }

    private func refresh() async {
        isSyncing = true
        defer { isSyncing = false }
        let outcome = await OnlineServices.phoneSync.sync(force: true)
        info = await OnlineServices.phoneStore.snapshot()
        message = switch outcome {
        case .installed: "Base mise à jour."
        case .upToDate, .skippedRecent: "La base est à jour."
        case .nothingPublished: "Aucune base n’est encore publiée par le serveur."
        case .offline: "Serveur injoignable : la base actuelle reste utilisée."
        case .rejected: "La mise à jour reçue n’a pas pu être vérifiée : la base actuelle reste utilisée."
        case .notConfigured: "Le serveur de réputation n’est pas encore disponible dans cette version."
        case .disabled: "La vérification en ligne est désactivée."
        case .failed: "La mise à jour n’a pas pu aboutir : la base actuelle reste utilisée."
        }
    }
}
