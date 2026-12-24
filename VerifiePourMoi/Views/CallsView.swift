import CallKit
import CryptoKit
import IdentityLookup
import SwiftData
import SwiftUI

/// État de l'extension d'identification d'appels (« Démarchage commercial » à l'écran d'appel).
@MainActor @Observable
final class CallDirectoryController {
    enum Status: Equatable {
        case unknown
        case enabled
        case disabled
        case failed(String)
    }

    private(set) var status: Status = .unknown
    private(set) var isLoading = false
    /// Information affichée sous la carte (ex. tranches de démarchage retirées automatiquement).
    private(set) var notice: String?
    private(set) var reportedCount = SharedCallData.loadReportedNumbers().count
    /// Nombre de fraudes vérifiées disponibles pour le blocage (le blocage lui-même est un choix de l'utilisateur).
    private(set) var blockableCount = SharedCallData.loadBlockedNumbers().count

    /// Identifiant de l'extension : celui de l'app suivi du nom de la cible.
    private static var extensionID: String { (Bundle.main.bundleIdentifier ?? "") + ".VerifierCalls" }

    /// Empreinte de ce que l'extension doit charger : liste signalée + réglage des tranches de démarchage.
    private static func currentSignature() -> String {
        var data = Data()
        for number in SharedCallData.loadReportedNumbers() { withUnsafeBytes(of: number.bigEndian) { data.append(contentsOf: $0) } }
        data.append(SharedCallData.includeTelemarketingRanges ? 1 : 0)
        data.append(UInt8(SharedCallData.telemarketingRangeCount))
        // La liste à bloquer ne compte que si le blocage est actif : sinon, ses changements ne doivent pas
        // déclencher un rechargement inutile de l'extension.
        data.append(SharedCallData.blockVerifiedThreats ? 1 : 0)
        if SharedCallData.blockVerifiedThreats {
            for number in SharedCallData.loadBlockedNumbers() { withUnsafeBytes(of: number.bigEndian) { data.append(contentsOf: $0) } }
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func refresh() async {
        reportedCount = SharedCallData.loadReportedNumbers().count
        blockableCount = SharedCallData.loadBlockedNumbers().count
        do {
            let value = try await CXCallDirectoryManager.sharedInstance.enabledStatusForExtension(withIdentifier: Self.extensionID)
            status = value == .enabled ? .enabled : .disabled
        } catch {
            status = .failed(Self.message(for: error))
        }
    }

    private static var isAutomaticReloadRunning = false

    /// Au lancement de l'app : recharge l'extension seulement si la liste ou le réglage a changé
    /// et si l'utilisateur l'a activée. Silencieux : aucune erreur n'est montrée ici.
    static func reloadIfNeeded() async {
        // Démarrage, retour au premier plan et tâche de fond peuvent se croiser : un seul rechargement à la fois.
        guard !isAutomaticReloadRunning else { return }
        isAutomaticReloadRunning = true
        defer { isAutomaticReloadRunning = false }
        guard SharedCallData.isAvailable, SharedCallData.appliedSignature != currentSignature() else { return }
        let enabled = try? await CXCallDirectoryManager.sharedInstance.enabledStatusForExtension(withIdentifier: extensionID)
        guard enabled == .enabled else { return }
        _ = try? await reloadWithFallback()
    }

    /// Charge la liste. Si iOS la refuse (trop longue ou chargement interrompu), le nombre de tranches de démarchage
    /// est réduit puis ajusté par dichotomie entre le plus grand nombre accepté et le plus petit refusé, pour garder
    /// le maximum de tranches que le système accepte (12, 6, 3, 1 réussi, puis 2 essayé…). Les tranches sont retirées
    /// si même une seule est refusée : les numéros signalés ne doivent jamais être bloqués par elles.
    /// Renvoie vrai si la liste a dû être réduite ; lève l'erreur si le chargement échoue pour une autre raison.
    private static func reloadWithFallback() async throws -> Bool {
        var searching = false
        var good = 0              // plus grand nombre de tranches accepté pendant cette recherche
        var bad = Int.max         // plus petit nombre refusé
        while true {
            let signature = currentSignature()
            do {
                try await CXCallDirectoryManager.sharedInstance.reloadExtension(withIdentifier: extensionID)
                SharedCallData.appliedSignature = signature
                guard searching else { return false }
                guard SharedCallData.includeTelemarketingRanges else { return true }
                good = SharedCallData.telemarketingRangeCount
                let next = (good + bad) / 2
                guard next > good else { return true }
                SharedCallData.telemarketingRangeCount = next      // essaie plus grand : rechargement suivant
            } catch {
                let code = CXErrorCodeCallDirectoryManagerError.Code(rawValue: (error as NSError).code)
                guard SharedCallData.includeTelemarketingRanges,
                      code == .maximumEntriesExceeded || code == .loadingInterrupted else { throw error }
                searching = true
                bad = min(bad, SharedCallData.telemarketingRangeCount)
                if bad <= good { good = 0 }                         // un succès précédent n'est plus fiable
                let next = (good + bad) / 2
                if next > good {
                    SharedCallData.telemarketingRangeCount = next
                } else if good > 0 {
                    SharedCallData.telemarketingRangeCount = good   // revient au dernier réglage accepté
                } else {
                    SharedCallData.includeTelemarketingRanges = false
                }
            }
        }
    }

    /// Demande au système de (re)charger la liste. Le chargement de plusieurs millions de numéros peut durer.
    /// Si le système refuse les tranches de démarchage (liste trop longue ou chargement interrompu), elles sont retirées
    /// et la liste des numéros signalés est rechargée seule : elle ne doit jamais être bloquée par elles.
    func reload() async {
        isLoading = true
        notice = nil
        defer { isLoading = false }
        do {
            if try await Self.reloadWithFallback() {
                let total = TelemarketingRanges.prefixes.count
                if SharedCallData.includeTelemarketingRanges {
                    let accepted = SharedCallData.telemarketingRangeCount
                    notice = "iOS n’a accepté que \(accepted) tranche\(accepted > 1 ? "s" : "") de démarchage sur \(total) (\(accepted) million\(accepted > 1 ? "s" : "") de numéros). Les numéros signalés restent actifs."
                } else {
                    notice = "Le système n’a pas pu charger les numéros de démarchage : ils ont été retirés. Les numéros signalés restent actifs."
                }
            }
        } catch {
            status = .failed(Self.message(for: error))
            return
        }
        await refresh()
    }

    /// Active ou désactive le blocage des fraudes vérifiées, puis recharge. Le réglage reste celui de l'utilisateur :
    /// si le chargement échoue, le message d'erreur s'affiche et le rechargement suivant réessaie.
    func setBlockVerifiedThreats(_ enabled: Bool) async {
        SharedCallData.blockVerifiedThreats = enabled
        await reload()
    }

    /// Ouvre directement « Blocage d'appels et identification » dans Réglages, là où l'utilisateur active l'extension.
    /// Si le système refuse, repli sur la page de réglages de l'app (les étapes affichées restent valables).
    func openCallSettings() async {
        do {
            try await CXCallDirectoryManager.sharedInstance.openSettings()
        } catch {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                await UIApplication.shared.open(url)
            }
        }
    }

    /// Active ou retire les tranches de démarchage, puis recharge.
    func setTelemarketingRanges(_ enabled: Bool) async {
        SharedCallData.includeTelemarketingRanges = enabled
        if enabled { SharedCallData.telemarketingRangeCount = TelemarketingRanges.prefixes.count }
        await reload()
    }

    private static func message(for error: any Error) -> String {
        let nsError = error as NSError
        guard nsError.domain == CXErrorCodeCallDirectoryManagerError.errorDomain,
              let code = CXErrorCodeCallDirectoryManagerError.Code(rawValue: nsError.code) else {
            return "L’identification des appels n’a pas pu être chargée."
        }
        switch code {
        case .extensionDisabled: return "L’identification est désactivée : activez-la dans Réglages."
        case .maximumEntriesExceeded: return "La liste de numéros est trop longue pour ce système."
        case .entriesOutOfOrder, .duplicateEntries: return "iOS a refusé la liste de numéros (ordre ou doublon). Réessayez ; si l’erreur revient, retirez le blocage ou les numéros de démarchage."
        case .loadingInterrupted: return "Le chargement a été interrompu. Réessayez."
        case .currentlyLoading: return "Un chargement est déjà en cours."
        default: return "L’identification des appels n’a pas pu être chargée."
        }
    }
}

struct CallsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("automaticSave") private var automaticSave = false
    @State private var viewModel = AnalysisViewModel()
    @State private var directory = CallDirectoryController()
    @State private var number = ""
    @State private var said = ""
    @State private var showingResult = false
    @State private var resultSaved = false
    @State private var saveErrorMessage: String?
    @FocusState private var focused: Bool

    private var canCheck: Bool { !number.allSatisfy(\.isWhitespace) && !viewModel.isProcessing }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Un appel suspect ?")
                        .font(.largeTitle.bold())
                    Text("Saisissez le numéro qui vous a appelé. L’analyse se fait sur cet iPhone.")
                        .foregroundStyle(.secondary)

                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("Numéro de l’appelant", systemImage: "phone.arrow.down.left")
                                .font(.headline)
                            TextField("Ex. 01 62 12 34 56", text: $number)
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .font(.title3.monospacedDigit())
                                .padding(12)
                                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .focused($focused)

                            Text("Ce que la personne a dit (facultatif)")
                                .font(.subheadline.bold())
                            TextField("Ex. « conseiller de votre banque, opération suspecte »", text: $said, axis: .vertical)
                                .lineLimit(2...5)
                                .padding(12)
                                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .focused($focused)
                        }
                    }

                    if let error = viewModel.errorMessage ?? saveErrorMessage {
                        ErrorMessageView(message: error)
                    }
                    if viewModel.isProcessing {
                        ProgressView("Analyse en cours…").frame(maxWidth: .infinity)
                    }

                    Button {
                        focused = false
                        viewModel.text = [number, said].filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n")
                        viewModel.inputType = .message
                        Task {
                            if let result = await viewModel.analyze() {
                                resultSaved = false
                                if automaticSave { save(result) }
                                showingResult = true
                            }
                        }
                    } label: {
                        Label("Vérifier cet appel", systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canCheck)

                    // Réputation du numéro saisi : base locale signée, serveur sur demande explicite.
                    NavigationLink {
                        PhoneReputationResultView(number: number)
                    } label: {
                        Label("Réputation de ce numéro", systemImage: "number.circle")
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.bordered)
                    .disabled(number.allSatisfy(\.isWhitespace))

                    PhoneReputationStatusCard()

                    CallIdentificationCard(controller: directory)

                    // Identification en direct : proposée seulement si un jeton valide est disponible (voir LiveLookupAvailability).
                    LiveLookupCard()

                    CallReflexesCard()
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Appels")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showingResult) {
                if let result = viewModel.result {
                    ResultView(result: result, isSaved: resultSaved) { save(result) }
                }
            }
            .task { await directory.refresh() }
            // L'utilisateur revient des Réglages après avoir activé l'extension.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await directory.refresh() } }
            }
        }
    }

    private func save(_ result: AnalysisResult) {
        guard !resultSaved else { return }
        do {
            modelContext.insert(SavedAnalysis(result: result))
            try modelContext.save()
            resultSaved = true
            saveErrorMessage = nil
        } catch {
            saveErrorMessage = "L’analyse n’a pas pu être enregistrée."
        }
    }
}

/// Carte d'activation de l'identification des appels, avec les étapes à suivre dans Réglages.
private struct CallIdentificationCard: View {
    let controller: CallDirectoryController
    @AppStorage(OnlinePreferences.key) private var onlineEnabled = false
    @State private var includeRanges = SharedCallData.includeTelemarketingRanges
    @State private var blockVerified = SharedCallData.blockVerifiedThreats

    private let steps: [(symbol: String, text: String)] = [
        ("gearshape.fill", "Ouvrez Réglages › Apps › Téléphone"),
        ("phone.badge.waveform.fill", "Touchez « Blocage d’appels et identification »"),
        ("checkmark.circle.fill", "Activez « Vérifie pour moi »"),
    ]

    /// Combien de numéros le blocage concernerait, et d'où ils viennent.
    private var blockableSummary: String {
        if controller.blockableCount > 0 {
            return "\(controller.blockableCount) numéro(s) vérifié(s) dans la base de réputation."
        }
        return onlineEnabled
            ? "Aucun numéro vérifié dans la base pour l’instant : rien ne sera bloqué."
            : "Aucun numéro vérifié : activez la vérification en ligne dans Réglages pour recevoir la base de réputation."
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Identifier les appels", systemImage: "phone.badge.checkmark")
                        .font(.headline)
                    Spacer(minLength: 8)
                    statusBadge
                }
                Text("À l’appel, votre iPhone affiche « Fraude signalée » pour un numéro de la liste vérifiée, ou « Démarchage commercial » pour un numéro réservé au démarchage. Un vrai conseiller bancaire ou administratif n’appelle jamais depuis ces derniers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Toggle(isOn: $includeRanges) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Numéros de démarchage").font(.subheadline.bold())
                        Text("12 millions de numéros réservés par l’Arcep").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(controller.isLoading)
                .onChange(of: includeRanges) { _, value in
                    guard value != SharedCallData.includeTelemarketingRanges else { return }
                    Task { await controller.setTelemarketingRanges(value) }
                }
                .onChange(of: controller.notice) { _, _ in includeRanges = SharedCallData.includeTelemarketingRanges }

                // Blocage : option distincte de l'identification, désactivée par défaut, limitée aux fraudes vérifiées.
                // Proposée seulement quand l'extension est activée : sinon rien ne pourrait être bloqué.
                if controller.status == .enabled {
                    Toggle(isOn: $blockVerified) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bloquer les fraudes vérifiées").font(.subheadline.bold())
                            Text("iOS refuse l’appel sans faire sonner votre iPhone. Seuls les numéros « fraude vérifiée » sont concernés, jamais le démarchage. Un numéro pouvant être usurpé, un appel légitime peut être bloqué. Vous pouvez désactiver ce réglage à tout moment.")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(blockableSummary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    // Pendant un chargement (plusieurs millions de numéros), un second appui provoquerait
                    // « chargement déjà en cours » : l'interrupteur est verrouillé jusqu'à la fin.
                    .disabled(controller.isLoading)
                    .onChange(of: blockVerified) { _, value in
                        guard value != SharedCallData.blockVerifiedThreats else { return }
                        Task { await controller.setBlockVerifiedThreats(value) }
                    }
                }

                if controller.isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Chargement de la liste par iOS… cela peut prendre un moment.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Label {
                    if onlineEnabled {
                        Text(controller.reportedCount == 0
                             ? "Aucun numéro signalé chargé pour l’instant."
                             : "\(controller.reportedCount) numéro(s) signalé(s) chargé(s).")
                    } else {
                        Text("Pour recevoir la liste des numéros signalés, activez la vérification en ligne dans Réglages.")
                    }
                } icon: {
                    Image(systemName: onlineEnabled ? "list.bullet.rectangle" : "wifi.slash")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                if controller.status != .enabled {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            HStack(spacing: 12) {
                                Image(systemName: step.symbol)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(Color.accentColor.gradient, in: Circle())
                                    .accessibilityHidden(true)
                                Text("\(index + 1). \(step.text)").font(.subheadline)
                                Spacer(minLength: 0)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Button {
                        Task { await controller.openCallSettings() }
                    } label: {
                        Label("Ouvrir les Réglages", systemImage: "arrow.up.forward.app")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        Task { await controller.reload() }
                    } label: {
                        if controller.isLoading {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                        } else {
                            Label("Recharger la liste", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(controller.isLoading)
                }

                if let summary = SharedCallData.lastLoadSummary {
                    Label("Dernier chargement : \(summary)", systemImage: "checkmark.seal.fill")
                        .font(.footnote)
                        .labelStyle(.tintedIcon(.green))
                }

                if let notice = controller.notice {
                    Label(notice, systemImage: "info.circle.fill")
                        .font(.footnote)
                        .labelStyle(.tintedIcon(.orange))
                }

                if case .failed(let message) = controller.status {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .labelStyle(.tintedIcon(.orange))
                    // Code d'erreur renvoyé par l'extension (utile pour le diagnostic).
                    if let detail = SharedCallData.lastExtensionError {
                        Text("Détail technique : \(detail)")
                            .font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    @ViewBuilder private var statusBadge: some View {
        switch controller.status {
        case .enabled:
            Label("Activé", systemImage: "checkmark.circle.fill").font(.caption.bold()).labelStyle(.tintedIcon(.green))
        case .disabled:
            Label("Désactivé", systemImage: "xmark.circle.fill").font(.caption.bold()).foregroundStyle(.secondary)
        case .unknown, .failed:
            EmptyView()
        }
    }
}

/// Rappels simples pour un appel inattendu.
private struct CallReflexesCard: View {
    private let items: [(symbol: String, text: String)] = [
        ("hand.raised.fill", "Une banque ne demande jamais un code reçu par SMS ni un virement « de sécurité »."),
        ("phone.down.fill", "Raccrochez, puis rappelez vous-même le numéro officiel figurant sur votre carte ou votre site."),
        ("clock.badge.exclamationmark.fill", "Une urgence ou une menace au téléphone est un signal d’alerte."),
    ]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Les bons réflexes", systemImage: "lightbulb.fill").font(.headline)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        Text(item.text).font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
