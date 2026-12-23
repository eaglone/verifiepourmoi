import Foundation

// Signalement utilisateur d'un numéro : POST /api/v1/reports/phone puis suivi par GET /api/v1/reports/{id}/status.
//
// Contrat du serveur de production : les identifiants de catégorie ci-dessous (12 à l'envoi, 9 dans les réponses) sont les identifiants exacts
// du serveur ; 202 `already_received` (sans id) signale un doublon, 400 un refus. L'app n'annonce un succès
// que sur un 202 `pending_verification` avec id et jeton de suivi.

nonisolated enum ReportCategory: String, CaseIterable, Sendable, Identifiable {
    case commercialSolicitation = "commercial_solicitation"
    case fakeBankAdvisor = "fake_bank_advisor"
    case fakeParcel = "fake_parcel"
    case fakeTechSupport = "fake_tech_support"
    case administrationImpersonation = "government_impersonation"
    case fakeInvestment = "investment_scam"
    case silentCall = "silent_call"
    case fraudulentSMS = "fraudulent_sms"
    case other = "other_suspicious"
    // Ajoutées côté serveur le 2026-12-23 (envoi seulement : les réponses du serveur n'utilisent que les 9 catégories ci-dessus).
    case phishing = "phishing"
    case automatedCall = "automated_call"
    case identityTheft = "identity_theft"

    var id: String { rawValue }
    var serverValue: String { rawValue }

    var label: String {
        switch self {
        case .commercialSolicitation: "Démarchage commercial"
        case .fakeBankAdvisor: "Faux conseiller bancaire"
        case .fakeParcel: "Faux colis"
        case .fakeTechSupport: "Faux support informatique"
        case .administrationImpersonation: "Usurpation d’administration"
        case .fakeInvestment: "Faux investissement"
        case .silentCall: "Appel silencieux"
        case .fraudulentSMS: "SMS frauduleux"
        case .other: "Autre comportement suspect"
        case .phishing: "Phishing"
        case .automatedCall: "Appel automatisé"
        case .identityTheft: "Usurpation d’identité"
        }
    }
}

nonisolated enum ReportValidationIssue: Equatable, Sendable {
    case invalidNumber
    case dateInFuture
    case dateTooOld
    case commentTooLong
    case commentContainsPersonalData
    case consentMissing

    var message: String {
        switch self {
        case .invalidNumber: "Ce numéro n’est pas valide."
        case .dateInFuture: "La date ne peut pas être dans le futur."
        case .dateTooOld: "Le signalement doit concerner les 90 derniers jours."
        case .commentTooLong: "Le commentaire est limité à 500 caractères."
        case .commentContainsPersonalData: "Retirez du commentaire les adresses e-mail, numéros de téléphone ou autres informations personnelles."
        case .consentMissing: "Cochez la case pour confirmer que vous avez compris comment le signalement est utilisé."
        }
    }
}

nonisolated struct PhoneReportDraft: Sendable, Equatable {
    var phoneNumber: String
    var category: ReportCategory
    var approximateDate: Date
    var comment: String
    var consent: Bool

    static let maxCommentLength = 500
    static let maxAgeDays = 90

    /// Numéro normalisé au format international, ou nil.
    var normalizedNumber: String? { PhoneNumberAnalyzer.normalize(phoneNumber) }

    func validate(now: Date = Date(), calendar: Calendar = .current) -> [ReportValidationIssue] {
        var issues: [ReportValidationIssue] = []
        if normalizedNumber == nil { issues.append(.invalidNumber) }
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: approximateDate)
        if day > today { issues.append(.dateInFuture) }
        if let limit = calendar.date(byAdding: .day, value: -Self.maxAgeDays, to: today), day < limit { issues.append(.dateTooOld) }
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > Self.maxCommentLength { issues.append(.commentTooLong) }
        if Self.containsPersonalData(trimmed) { issues.append(.commentContainsPersonalData) }
        if !consent { issues.append(.consentMissing) }
        return issues
    }

    /// Motifs d'informations personnelles évidentes, compilés une seule fois.
    /// Chacun cible un format précis : une date ou une heure (« 12 03 2026 à 14h30 ») ne doit pas être refusée.
    private static let personalDataPatterns: [CompiledRegex] = [
        // Adresse e-mail.
        CompiledRegex(#"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, options: .caseInsensitive),
        // Numéro français (06 12 34 56 78, 06.12.34.56.78, +33 6 12 34 56 78, 0033…).
        CompiledRegex(#"(?:\+33|0033|\b0)[ .\-]?[1-9](?:[ .\-]?\d{2}){4}\b"#),
        // Autre numéro international (+225 07 12 34 56 78…).
        CompiledRegex(#"\+\d{1,3}[ .\-]?\d(?:[ .\-]?\d){6,11}"#),
        // IBAN, avec ou sans espaces.
        CompiledRegex(#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}(?: ?[A-Z0-9]{1,3})?\b"#, options: .caseInsensitive),
        // Numéro de carte : groupes de 4 chiffres puis une fin de 1 à 7 chiffres.
        CompiledRegex(#"\b\d{4}[ .\-]?\d{4}[ .\-]?\d{4}[ .\-]?\d{1,7}\b"#),
        // Suite de 9 chiffres collés ou plus (compte, sécurité sociale, numéro sans espaces).
        CompiledRegex(#"\d{9,}"#),
    ]

    /// Détecte les informations personnelles évidentes : e-mail, numéro de téléphone, IBAN, numéro de carte
    /// ou longue suite de chiffres. Contrôle volontairement prudent : il aide l'utilisateur, il ne garantit rien.
    static func containsPersonalData(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return personalDataPatterns.contains { $0.isMatch(in: text, range: range) }
    }

    /// Corps JSON envoyé au serveur (et seulement ces champs).
    func requestBody(installationId: String, calendar: Calendar = .current) throws -> Data {
        guard let number = normalizedNumber else { throw ReportError.invalid([.invalidNumber]) }
        var object: [String: Any] = [
            "phoneNumber": number,
            "category": category.serverValue,
            "approximateDate": Self.dayFormatter.string(from: approximateDate),
            "consent": true,
            "installationId": installationId,
        ]
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { object["comment"] = trimmed }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

nonisolated enum ReportError: Error, Equatable, Sendable {
    case invalid([ReportValidationIssue])
    case notConfigured
    case offline
    case tooManyReports
    case duplicate
    case rejected
    case unavailable
    /// Le jeton de suivi n'a pas pu être conservé (ou a été perdu) : le statut ne peut plus être relu.
    case trackingUnavailable
    case failed

    var message: String {
        switch self {
        case .invalid(let issues): issues.first?.message ?? "Le signalement n’est pas valide."
        case .notConfigured: "Le service de signalement n’est pas encore disponible dans cette version."
        case .offline: "Impossible de joindre le serveur. Vérifiez votre connexion et réessayez : votre signalement n’a pas été envoyé."
        case .tooManyReports: "Trop de signalements, réessayez plus tard."
        case .duplicate: "Signalement déjà reçu : merci, il est déjà pris en compte."
        case .rejected: "Le serveur a refusé ce signalement. Vérifiez les informations saisies."
        case .unavailable: "Le service est momentanément indisponible. Votre signalement n’a pas été envoyé."
        case .trackingUnavailable: "Votre signalement a bien été transmis, mais son suivi n’est pas disponible sur cet appareil."
        case .failed: "Le signalement n’a pas pu être transmis."
        }
    }
}

nonisolated enum ReportStatus: Sendable, Equatable {
    case pendingVerification, accepted, closed
    case other(String)

    init(serverValue: String) {
        switch serverValue {
        case "pending_verification": self = .pendingVerification
        case "accepted": self = .accepted
        case "closed": self = .closed
        default: self = .other(serverValue)
        }
    }

    var serverValue: String {
        switch self {
        case .pendingVerification: "pending_verification"
        case .accepted: "accepted"
        case .closed: "closed"
        case .other(let raw): raw
        }
    }

    /// Libellés neutres : aucune promesse de publication.
    var label: String {
        switch self {
        case .pendingVerification: "En cours de vérification"
        case .accepted: "Pris en compte"
        case .closed: "Clôturé"
        case .other: "Statut en cours de mise à jour"
        }
    }
}

/// Trace locale d'un signalement transmis. Le numéro est masqué : seul un repère reste visible.
nonisolated struct ReportRecord: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let createdAt: Date
    let category: String
    let maskedNumber: String
    var status: String
    var lastCheckedAt: Date?

    var reportStatus: ReportStatus { ReportStatus(serverValue: status) }
    var categoryLabel: String { ReportCategory(rawValue: category)?.label ?? "Autre comportement suspect" }

    /// « +33 6 •• •• •• 78 » : début et fin seulement.
    static func mask(_ e164: String) -> String {
        guard e164.count > 6 else { return "••••" }
        return String(e164.prefix(3)) + " •• •• •• " + String(e164.suffix(2))
    }
}

/// Identifiant d'installation pseudonymisé : UUID aléatoire créé une fois, conservé dans le trousseau.
/// Il ne dérive d'aucun identifiant de l'appareil (ni IDFA, ni IDFV) ni d'aucune donnée de l'utilisateur.
nonisolated struct InstallationIdentity {
    static let account = "installationId"
    let secrets: any SecretStore

    func current() throws -> String {
        if let existing = secrets.string(for: Self.account), UUID(uuidString: existing) != nil { return existing }
        let created = UUID().uuidString.lowercased()
        try secrets.set(created, for: Self.account)
        return created
    }
}

actor ReportService {
    private let client: (any PhoneReputationClient)?
    private let secrets: any SecretStore
    private let ledgerURL: URL
    private(set) var records: [ReportRecord] = []

    init(
        client: (any PhoneReputationClient)?,
        secrets: any SecretStore = KeychainStore(),
        ledgerURL: URL = URL.applicationSupportDirectory.appending(path: "VerifiePourMoi/reports.json")
    ) {
        self.client = client
        self.secrets = secrets
        self.ledgerURL = ledgerURL
        if let data = try? Data(contentsOf: ledgerURL), let saved = try? JSONDecoder().decode([ReportRecord].self, from: data) {
            records = saved
        }
    }

    /// Valide, envoie, puis enregistre le jeton de suivi. Ne retourne un succès que si le serveur a confirmé (202 + corps lisible).
    func submit(_ draft: PhoneReportDraft, now: Date = Date()) async throws -> ReportRecord {
        let issues = draft.validate(now: now)
        guard issues.isEmpty, let number = draft.normalizedNumber else { throw ReportError.invalid(issues) }
        guard let client else { throw ReportError.notConfigured }

        let installationId: String
        do { installationId = try InstallationIdentity(secrets: secrets).current() } catch { throw ReportError.failed }
        let body: Data
        do { body = try draft.requestBody(installationId: installationId) } catch { throw ReportError.failed }

        let receipt: ReportReceipt
        do {
            receipt = try await client.submitReport(body)
        } catch let error as PhoneReputationError {
            switch error {
            case .rateLimited: throw ReportError.tooManyReports
            case .duplicate: throw ReportError.duplicate
            case .rejected: throw ReportError.rejected
            case .transport: throw ReportError.offline
            case .unavailable: throw ReportError.unavailable
            case .notConfigured: throw ReportError.notConfigured
            default: throw ReportError.failed
            }
        } catch {
            throw ReportError.failed
        }

        // Le jeton n'est montré qu'une fois : on le garde dans le trousseau, jamais dans un fichier ni un journal.
        try? secrets.set(receipt.trackingToken, for: Self.tokenAccount(receipt.id))
        let record = ReportRecord(id: receipt.id, createdAt: now, category: draft.category.serverValue,
                                  maskedNumber: ReportRecord.mask(number), status: receipt.status, lastCheckedAt: nil)
        records.insert(record, at: 0)
        persist()
        return record
    }

    /// Interroge le serveur pour un signalement. Le statut affiché est celui que le serveur retourne.
    func refresh(id: String, now: Date = Date()) async throws -> ReportRecord {
        guard let client else { throw ReportError.notConfigured }
        guard let index = records.firstIndex(where: { $0.id == id }) else { throw ReportError.failed }
        // Jeton absent (écriture dans le trousseau échouée à l'envoi, ou trousseau réinitialisé) :
        // on le dit clairement plutôt que d'afficher une erreur générique.
        guard let token = secrets.string(for: Self.tokenAccount(id)) else { throw ReportError.trackingUnavailable }
        do {
            records[index].status = try await client.reportStatus(id: id, trackingToken: token)
            records[index].lastCheckedAt = now
            persist()
            return records[index]
        } catch let error as PhoneReputationError {
            switch error {
            case .transport: throw ReportError.offline
            case .unavailable: throw ReportError.unavailable
            case .rateLimited: throw ReportError.tooManyReports
            default: throw ReportError.failed
            }
        }
    }

    func deleteAll() {
        for record in records { secrets.remove(Self.tokenAccount(record.id)) }
        records = []
        try? FileManager.default.removeItem(at: ledgerURL)
    }

    private static func tokenAccount(_ id: String) -> String { "reportToken.\(id)" }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: ledgerURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
