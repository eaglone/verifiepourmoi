import Foundation

struct LocalRiskAnalysisService: RiskAnalysisService {
    func analyze(_ text: String, inputType: InputType) async -> AnalysisResult {
        let normalized = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        var signals: [DetectionSignal] = []

        func add(_ kind: SignalKind, _ title: String, _ detail: String, _ points: Int, when condition: Bool) {
            guard condition, !signals.contains(where: { $0.kind == kind }) else { return }
            signals.append(DetectionSignal(kind: kind, title: title, explanation: detail, points: points))
        }
        func has(_ terms: [String]) -> Bool { terms.contains { normalized.contains($0) } }

        let urls = extractURLs(from: text)
        let hasLink = !urls.isEmpty
        let mentionsBank = has(["banque", "bancaire", "conseiller", "compte bancaire"])
        let mentionsDelivery = has(["colis", "livraison", "transporteur", "chronopost", "mondial relay"])
        let mentionsAdministration = has(["impots", "ameli", "caf", "administration", "service public"])

        add(.urgency, "Urgence ou menace", "Le message pousse à agir vite ou menace de conséquences.", 15,
            when: has(["urgent", "immediat", "dans les 24", "sous 24", "dernier rappel", "bloque", "suspendu", "sans delai"]))
        add(.payment, "Paiement rapide demandé", "Une somme à payer rapidement peut servir de prétexte à un faux site.", 18,
            when: has(["payer", "paiement", "regler", "frais de", "€", "euros"]) && has(["maintenant", "rapidement", "lien", "colis", "sous 24", "immediat", "1,99"]))
        add(.bankDetails, "Coordonnées bancaires demandées", "Un message demande des données de carte ou de compte.", 30,
            when: has(["carte bancaire", "numero de carte", "iban", "rib", "cryptogramme", "coordonnees bancaires"]))
        add(.secretCode, "Mot de passe ou code demandé", "Un code de validation ou un mot de passe ne doit pas être transmis par message.", 35,
            when: has(["mot de passe", "code de validation", "code sms", "code recu", "code reçu", "code confidentiel", "identifiant bancaire"]))
        add(.prepaidCard, "Coupon ou carte prépayée", "Les cartes cadeaux et coupons sont souvent demandés pour des paiements difficiles à récupérer.", 30,
            when: has(["carte cadeau", "carte prepayee", "coupon pcs", "transcash", "neosurf"]))
        add(.fakeBanker, "Conseiller bancaire présumé", "Un appel ou message se présentant comme votre banque doit être vérifié avec son numéro officiel.", 27,
            when: mentionsBank && has(["conseiller", "service fraude", "securiser votre compte", "votre banque"]))
        add(.delivery, "Problème de livraison présumé", "Le colis sert de prétexte à une action ou à un paiement.", 20,
            when: mentionsDelivery && has(["frais", "adresse", "echec", "impossible", "payer", "reprogrammer", "lien"]))
        add(.administrativeRefund, "Remboursement administratif présumé", "Un remboursement inattendu peut conduire à une collecte de données.", 24,
            when: mentionsAdministration && has(["remboursement", "rembourser", "trop percu", "indemnisation"]))
        add(.changedNumber, "Proche avec un nouveau numéro", "Cette histoire peut servir à demander de l’argent en se faisant passer pour un proche.", 35,
            when: has(["maman", "papa", "mon enfant", "c'est moi", "c’est moi"]) && has(["nouveau numero", "change de numero", "telephone casse", "telephone perdu"]))
        add(.remoteAccess, "Prise en main à distance", "Installer un outil de contrôle à distance peut donner accès à votre appareil.", 40,
            when: has(["anydesk", "teamviewer", "prise en main", "acces a distance", "application de controle"]))
        add(.shortURL, "Lien raccourci", "Un lien raccourci masque la destination réelle.", 22,
            when: urls.contains { isShortener($0) })
        add(.ipAddress, "Adresse IP dans un lien", "Une adresse numérique à la place d’un domaine mérite une vérification.", 28,
            when: urls.contains { isIPAddress($0) })
        add(.deceptiveDomain, "Domaine trompeur", "Le domaine contient des caractères inhabituels ou peut imiter un nom connu.", 25,
            when: urls.contains { deceptiveHost($0) })
        add(.domainMismatch, "Domaine incohérent", "Le lien ne correspond pas à l’organisme mentionné.", 30,
            when: urls.contains { url in
                let host = url.host?.lowercased() ?? ""
                return (mentionsBank && has(["credit agricole", "crédit agricole"]) && !matches(host, "credit-agricole.fr"))
                    || (has(["ameli", "assurance maladie"]) && !matches(host, "ameli.fr"))
                    || (has(["impots", "impôts"]) && !matches(host, "impots.gouv.fr"))
                    || (has(["laposte", "la poste"]) && !matches(host, "laposte.fr"))
            })
        add(.unusualWording, "Formulation inhabituelle", "Une tournure ou des fautes répétées invitent à vérifier l’origine du message.", 10,
            when: has(["cher client(e)", "veuillez de", "vous etes selectionne", "cliquez ici immediatement", "votre compte sera fermer"]))
        add(.otherMessenger, "Poursuite sur une messagerie", "Déplacer l’échange vers une autre application peut compliquer la vérification.", 13,
            when: has(["whatsapp", "telegram"]) && has(["contactez", "rejoignez", "ecrivez", "continuer", "repondre"]))

        let score = min(100, signals.reduce(0) { $0 + $1.points })
        var actions: [RecommendedAction] = [.contactOfficialNumber, .askRelative]
        if hasLink { actions.insert(.doNotClick, at: 0) }
        if signals.contains(where: { [.secretCode, .bankDetails].contains($0.kind) }) { actions.append(.keepCodesPrivate) }
        if signals.contains(where: { [.fakeBanker, .bankDetails].contains($0.kind) }) { actions.append(.callBank) }
        if signals.contains(where: { $0.kind == .secretCode }) { actions.append(.changePassword) }
        if score >= 20 { actions.append(contentsOf: [.blockSender, .report33700]) }
        return AnalysisResult(inputType: inputType, text: text, score: score, signals: signals, actions: actions)
    }

    private func extractURLs(from text: String) -> [URL] {
        let pattern = #"(?i)https?://[^\s<>]+|\b(?:bit\.ly|tinyurl\.com|t\.co|is\.gd|cutt\.ly)/[^\s<>]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let matchRange = Range(match.range, in: text) else { return nil }
            let value = String(text[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)"))
            return URL(string: value.hasPrefix("http") ? value : "https://" + value)
        }
    }

    private func matches(_ host: String, _ official: String) -> Bool {
        host == official || host.hasSuffix("." + official)
    }

    private func isShortener(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return ["bit.ly", "tinyurl.com", "t.co", "is.gd", "cutt.ly", "ow.ly", "shorturl.at"].contains(host)
    }

    private func isIPAddress(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        return host.range(of: #"^\d{1,3}(?:\.\d{1,3}){3}$"#, options: .regularExpression) != nil
    }

    private func deceptiveHost(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        return host.contains("xn--") || !host.unicodeScalars.allSatisfy { $0.isASCII } || host.contains("а") || host.contains("е")
    }
}
