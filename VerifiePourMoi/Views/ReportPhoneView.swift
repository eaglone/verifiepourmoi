import SwiftUI

/// Formulaire de signalement d'un numéro. Rien n'est envoyé sans consentement coché et confirmation explicite.
struct ReportPhoneView: View {
    let initialNumber: String
    @Environment(\.dismiss) private var dismiss

    @State private var number: String
    @State private var category: ReportCategory = .fakeBankAdvisor
    @State private var date = Date()
    @State private var comment = ""
    @State private var consent = false
    @State private var confirming = false
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var sent: ReportRecord?

    init(initialNumber: String) {
        self.initialNumber = initialNumber
        _number = State(initialValue: initialNumber)
    }

    private var draft: PhoneReportDraft {
        PhoneReportDraft(phoneNumber: number, category: category, approximateDate: date, comment: comment, consent: consent)
    }
    private var issues: [ReportValidationIssue] { draft.validate() }
    private var earliestDate: Date { Calendar.current.date(byAdding: .day, value: -PhoneReportDraft.maxAgeDays, to: Date()) ?? Date() }

    var body: some View {
        NavigationStack {
            Group {
                if let sent {
                    confirmation(for: sent)
                } else {
                    form
                }
            }
            .navigationTitle("Signaler un numéro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent == nil ? "Annuler" : "Fermer") { dismiss() } }
            }
        }
    }

    private var form: some View {
        Form {
            Section("Numéro") {
                TextField("Ex. 01 62 12 34 56", text: $number)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .font(.body.monospacedDigit())
            }
            Section("Ce qui s’est passé") {
                Picker("Type de comportement", selection: $category) {
                    ForEach(ReportCategory.allCases) { Text($0.label).tag($0) }
                }
                DatePicker("Date approximative", selection: $date, in: earliestDate...Date(), displayedComponents: .date)
            }
            Section {
                TextField("Commentaire facultatif", text: $comment, axis: .vertical)
                    .lineLimit(3...8)
                Text("\(comment.count) / \(PhoneReportDraft.maxCommentLength) caractères")
                    .font(.caption)
                    .foregroundStyle(comment.count > PhoneReportDraft.maxCommentLength ? .red : .secondary)
            } header: {
                Text("Commentaire")
            } footer: {
                Text("N’écrivez aucune information personnelle (nom, adresse e-mail, numéro de carte). Ne demandez pas non plus qui possède le numéro.")
            }

            Section("Ce qui sera envoyé") {
                Text("• Le numéro, le type de comportement et la date approximative\n• Votre commentaire, s’il y en a un\n• Un identifiant aléatoire propre à cette installation, qui ne vous identifie pas")
                    .font(.footnote)
                Text("Jamais envoyés : vos contacts, votre historique d’appels, vos messages, votre nom ou votre numéro de téléphone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $consent) {
                    Text("Je comprends que mon signalement est pseudonymisé et vérifié avant toute publication, et qu’un seul signalement ne suffit pas à qualifier un numéro.")
                        .font(.subheadline)
                }
            }

            if let errorMessage {
                Section { ErrorMessageView(message: errorMessage) }
            } else if consent, let issue = issues.first {
                Section { Label(issue.message, systemImage: "exclamationmark.circle").font(.footnote).labelStyle(.tintedIcon(.orange)) }
            }

            Section {
                Button {
                    confirming = true
                } label: {
                    if isSending {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Envoyer le signalement").frame(maxWidth: .infinity)
                    }
                }
                .disabled(!issues.isEmpty || isSending)
            }
        }
        .confirmationDialog("Envoyer ce signalement ?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Envoyer") { Task { await send() } }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les informations ci-dessus seront transmises au serveur de Vérifie pour moi pour modération.")
        }
    }

    private func confirmation(for record: ReportRecord) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Signalement transmis", systemImage: "checkmark.circle.fill")
                .font(.title2.bold())
                .labelStyle(.tintedIcon(.green))
            Text("Votre signalement a été transmis.\nIl sera évalué avant d’être intégré à la base de réputation.")
                .font(.body)
            Label("Statut : \(record.reportStatus.label)", systemImage: "hourglass")
                .font(.subheadline)
            Text("Vous pouvez suivre son avancement dans « Mes signalements ». Rien ne garantit qu’il sera publié.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func send() async {
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            sent = try await OnlineServices.reports.submit(draft)
        } catch let error as ReportError {
            errorMessage = error.message
        } catch {
            errorMessage = ReportError.failed.message
        }
    }
}

/// Suivi des signalements déjà transmis. Le statut affiché est celui que le serveur a renvoyé.
struct ReportsTrackingView: View {
    @State private var records: [ReportRecord] = []
    @State private var refreshingID: String?
    @State private var message: String?

    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView("Aucun signalement", systemImage: "exclamationmark.bubble",
                                       description: Text("Les signalements que vous transmettez apparaîtront ici."))
            }
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.maskedNumber).font(.headline.monospacedDigit())
                    Text(record.categoryLabel).font(.subheadline)
                    Label(record.reportStatus.label, systemImage: "hourglass").font(.subheadline)
                    Text("Transmis le \(record.createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                    if let checked = record.lastCheckedAt {
                        Text("Statut vérifié le \(checked.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await refresh(record) }
                    } label: {
                        if refreshingID == record.id { ProgressView() } else { Text("Actualiser le statut") }
                    }
                    .buttonStyle(.bordered)
                    .disabled(refreshingID != nil)
                }
                .accessibilityElement(children: .contain)
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Mes signalements")
        .navigationBarTitleDisplayMode(.inline)
        .task { records = await OnlineServices.reports.records }
    }

    private func refresh(_ record: ReportRecord) async {
        refreshingID = record.id
        message = nil
        defer { refreshingID = nil }
        do {
            _ = try await OnlineServices.reports.refresh(id: record.id)
        } catch let error as ReportError {
            message = error.message
        } catch {
            message = ReportError.failed.message
        }
        records = await OnlineServices.reports.records
    }
}
