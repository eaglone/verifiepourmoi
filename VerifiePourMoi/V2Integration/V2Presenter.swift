import Foundation

/// Version et fraîcheur des données utilisées par une analyse.
nonisolated struct V2Freshness: Sendable, Equatable {
    var rulesVersion: String
    var rulesDate: String?
    var rulesInstalledFromUpdate: Bool = false
    var phoneBaseVersion: String?
    var phoneBaseExpiry: Date?
    var threatListVersion: String?
    var threatListExpiry: Date?
    var publicSuffixListDate: String?
}

/// Transforme une sortie du moteur V2 en rapport affichable et en `AnalysisResult` compatible avec l'app.
nonisolated enum V2Presenter {
    private static func frenchDate(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
    }

    private static func isoDay(_ iso: String?) -> String? {
        guard let iso, iso.count >= 10 else { return nil }
        let ms = V2Math.parseISO(iso)
        return ms.isNaN ? nil : frenchDate(Date(timeIntervalSince1970: ms / 1000))
    }

    static func report(from output: V2Output, remote: V2Report.RemoteState, freshness: V2Freshness, now: Date = Date(), ocr: Bool = false) -> V2Report {
        V2Report(
            riskScore: output.riskScore, riskLevelKey: output.riskLevel, riskTitle: V2Wording.level(output.riskLevel),
            confidencePercent: Int((output.confidence * 100).rounded()), confidenceTitle: V2Wording.confidenceTitle(output.confidence),
            confidenceNotes: output.confidenceFactors.compactMap(V2Wording.confidenceNote),
            evidence: evidence(from: output), sources: sources(from: output, remote: remote, freshness: freshness, now: now),
            freshness: freshnessLines(freshness, now: now), limitations: limitations(from: output, remote: remote, ocr: ocr),
            decisionTitle: V2Wording.decision(output.decision.recommended), remote: remote, rulesVersion: output.rulesVersion)
    }

    // MARK: Preuves

    private static func origin(of detector: V2Detector) -> String {
        if detector.source.hasPrefix("server/") { return "Serveur" }
        switch detector.layer {
        case "rules": return "Texte"
        case "url_reputation": return "Lien"
        case "phone_reputation": return "Numéro"
        case "obfuscation": return "Texte"
        case "campaign": return "Campagne"
        case "semantic": return "IA locale"
        default: return "Contexte"
        }
    }

    /// Seuls les détecteurs qui ont réellement contribué au risque sont présentés comme preuves.
    static func evidence(from output: V2Output) -> [V2Report.Evidence] {
        var lines: [V2Report.Evidence] = []
        for (index, d) in output.detectors.enumerated() where d.riskContribution > 0 {
            let refs = d.evidence
            let title: String
            var detail: String?
            switch d.layer {
            case "rules":
                title = d.category.flatMap { V2Wording.categories[$0] } ?? "Indice dans le texte"
                detail = refs.compactMap { V2Wording.signals[$0.ref] }.joined(separator: " · ")
            case "url_reputation":
                if d.detectorId == "url.intel" {
                    title = "Lien présent dans une liste vérifiée de sites frauduleux"
                    detail = refs.first?.ref
                } else {
                    title = "Lien : forme suspecte"
                    let flags = refs.compactMap { V2Wording.urlFlags[$0.ref] }.joined(separator: ", ")
                    detail = [refs.first?.note, flags.isEmpty ? nil : flags].compactMap { $0 }.joined(separator: " — ")
                }
            case "phone_reputation":
                title = d.strong ? "Numéro présent dans une base vérifiée de fraudes" : "Numéro signalé"
                detail = refs.first?.ref
            case "context":
                title = refs.first.flatMap { V2Wording.contextRules[$0.ref] } ?? "Contexte inhabituel"
            case "obfuscation":
                title = "Texte brouillé volontairement"
                detail = "Caractères invisibles, alphabets mélangés ou lettres remplacées."
            case "campaign":
                title = "Ressemble à une campagne déjà observée"
                detail = "Simple ressemblance : un indice, jamais une preuve."
            case "semantic":
                title = "Analyse sémantique locale"
                detail = refs.first.flatMap { V2Wording.categories[$0.ref] }
            case "behavior":
                title = "Insistance ou pression répétée"
            default:
                title = "Autre indice"
            }
            lines.append(V2Report.Evidence(id: "\(index)-\(d.detectorId)", title: title, detail: detail?.isEmpty == true ? nil : detail,
                                           origin: origin(of: d), isStrong: d.strong && d.correlationOnly != true))
        }
        return lines
    }

    // MARK: Sources et fraîcheur

    static func sources(from output: V2Output, remote: V2Report.RemoteState, freshness: V2Freshness, now: Date) -> [V2Report.SourceLine] {
        var lines = [V2Report.SourceLine(id: "local", name: "Analyse locale (règles V2 \(freshness.rulesVersion))", status: "Utilisée", detail: "Exécutée sur l'appareil, sans connexion.")]
        for name in output.requestedSources {
            let status = output.sourceStatus[name] ?? .notConfigured
            var detail: String?
            switch name {
            case .phoneReputation:
                if let expiry = freshness.phoneBaseExpiry { detail = expiry > now ? "Valable jusqu'au \(frenchDate(expiry))" : "Expirée depuis le \(frenchDate(expiry))" }
            case .urlIntel:
                if let expiry = freshness.threatListExpiry { detail = expiry > now ? "Valable jusqu'au \(frenchDate(expiry))" : "Expirée depuis le \(frenchDate(expiry))" }
                else { detail = "Aucune liste de sites frauduleux installée." }
            default: break
            }
            lines.append(V2Report.SourceLine(id: name.rawValue, name: V2Wording.sourceNames[name] ?? name.rawValue, status: V2Wording.sourceState(status), detail: detail))
        }
        switch remote {
        case .notRequested: lines.append(V2Report.SourceLine(id: "remote", name: "Serveur", status: "Non consulté", detail: "Vérification en ligne du texte désactivée."))
        case .merged: lines.append(V2Report.SourceLine(id: "remote", name: "Serveur", status: "Consulté", detail: "Résultat fusionné avec l'analyse locale."))
        case .unavailable: lines.append(V2Report.SourceLine(id: "remote", name: "Serveur", status: "Indisponible", detail: "Vérification distante indisponible : résultat local conservé."))
        case .notDeployed: lines.append(V2Report.SourceLine(id: "remote", name: "Serveur", status: "Non disponible", detail: "Ce service n'est pas encore ouvert : résultat local conservé."))
        }
        return lines
    }

    static func freshnessLines(_ f: V2Freshness, now: Date) -> [String] {
        var lines: [String] = []
        let rulesDate = isoDay(f.rulesDate).map { ", du \($0)" } ?? ""
        lines.append("Règles V2 \(f.rulesVersion)\(rulesDate)\(f.rulesInstalledFromUpdate ? " (mise à jour signée)" : " (incluses dans l'app)")")
        if let version = f.phoneBaseVersion {
            let state = f.phoneBaseExpiry.map { $0 > now ? "valable jusqu'au \(frenchDate($0))" : "expirée le \(frenchDate($0))" } ?? ""
            lines.append("Base de numéros \(version) \(state)".trimmingCharacters(in: .whitespaces))
        } else {
            lines.append("Base de numéros : aucune installée")
        }
        if let version = f.threatListVersion {
            let state = f.threatListExpiry.map { $0 > now ? "valable jusqu'au \(frenchDate($0))" : "expirée le \(frenchDate($0))" } ?? ""
            lines.append("Liste de sites frauduleux \(version) \(state)".trimmingCharacters(in: .whitespaces))
        }
        if let psl = f.publicSuffixListDate { lines.append("Liste des suffixes de sites du \(psl)") }
        return lines
    }

    // MARK: Limites

    static func limitations(from output: V2Output, remote: V2Report.RemoteState, ocr: Bool) -> [String] {
        var lines: [String] = []
        for warning in output.warnings { if let text = V2Wording.warnings[warning] { lines.append(text) } }
        if ocr { lines.append("Le texte provient d'une image : une erreur de lecture peut fausser le résultat.") }
        for d in output.detectors where d.riskContribution == 0 {
            switch d.evidence.first?.kind {
            case "phone_expired": lines.append("Une information sur un numéro était périmée : elle a été ignorée.")
            case "phone_disputed": lines.append("Un numéro est contesté : il n'est pas retenu comme preuve.")
            case "phone_source_unavailable": lines.append("La base de numéros n'était pas disponible.")
            case "intel_ignored": lines.append("Une information sur un lien était périmée, indisponible ou non validée : elle a été ignorée.")
            default: break
            }
        }
        switch remote {
        case .unavailable: lines.append("Vérification distante indisponible : seul le résultat local est affiché.")
        case .notDeployed: lines.append("La vérification distante n'est pas encore ouverte : seul le résultat local est affiché.")
        default: break
        }
        lines.append("Cette analyse est indicative : elle ne garantit pas la détection de toutes les arnaques.")
        var seen = Set<String>()
        return lines.filter { seen.insert($0).inserted }
    }

    // MARK: Compatibilité avec le modèle d'analyse existant

    private static func kind(forCategory category: String?) -> SignalKind {
        switch category {
        case "bank_impersonation": .fakeBanker
        case "parcel_delivery": .delivery
        case "toll_unpaid", "fine_payment": .tollOrFine
        case "refund_lure", "government_impersonation": .administrativeRefund
        case "family_new_number": .changedNumber
        case "remote_access", "tech_support": .remoteAccess
        case "otp_request": .secretCode
        case "unusual_payment": .payment
        case "bank_details_change": .bankDetails
        case "malicious_url": .deceptiveDomain
        case "reported_number": .reportedNumber
        case "obfuscation": .hiddenCharacters
        case "pressure_tactics": .urgency
        case "campaign_correlation": .combined
        default: .unusualWording
        }
    }

    /// Conversion en `AnalysisResult` : l'historique, le partage et l'enregistrement continuent de fonctionner.
    static func analysisResult(output: V2Output, report: V2Report, text: String, inputType: InputType) -> AnalysisResult {
        var signals: [DetectionSignal] = []
        var usedKinds = Set<SignalKind>()
        let lines = report.evidence
        for (detector, line) in zip(output.detectors.filter { $0.riskContribution > 0 }, lines) {
            let kind = kind(forCategory: detector.category)
            guard usedKinds.insert(kind).inserted else { continue }
            signals.append(DetectionSignal(kind: kind, title: line.title, explanation: line.detail ?? line.title,
                                           points: Int(detector.riskContribution.rounded()), ruleID: detector.detectorId))
        }
        let categories = output.categories.map(\.category)
        let actions = V2Wording.actions(for: categories, hasLink: !output.urls.isEmpty, hasPhone: !output.phones.isEmpty)
        return AnalysisResult(inputType: inputType, text: text, score: output.riskScore, signals: signals, actions: actions, v2: report)
    }

    /// Ajoute les plages de numéros au rapport comme CONTEXTE (preuve non forte, aucun effet sur le score).
    /// Une plage n'est jamais un signalement : les libellés du serveur sont neutres et repris tels quels.
    static func addRangeContext(_ ranges: [String: [V2PhoneRange]], version: String?, to report: inout V2Report) {
        guard !ranges.isEmpty else { return }
        for phone in ranges.keys.sorted() {
            for range in ranges[phone] ?? [] {
                report.evidence.append(V2Report.Evidence(
                    id: "range:\(phone):\(range.prefix)", title: range.label,
                    detail: "Information sur la plage de numéros, pas un signalement. Un numéro de cette plage peut être légitime.",
                    origin: "Numéro", isStrong: false))
            }
        }
        if let version { report.freshness.append("Plages de numéros : version \(version)") }
    }
}
