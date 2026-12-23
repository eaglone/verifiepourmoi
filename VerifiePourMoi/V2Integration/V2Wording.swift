import Foundation

/// Libellés français du moteur V2. Aucun identifiant technique n'est montré à l'utilisateur :
/// un identifiant inconnu (règles plus récentes que l'app) devient un libellé générique.
nonisolated enum V2Wording {
    static let signals: [String: String] = [
        "urgency_time": "Pression de temps (« urgent », « sous 24 h »…)",
        "threat_consequence": "Menace de conséquences (blocage, poursuites…)",
        "intimidation": "Ton d'intimidation",
        "secrecy": "Demande de garder le secret",
        "safety_notice": "Avertissement de sécurité (« ne communiquez jamais votre code »)",
        "otp_share_request": "Demande de communiquer un code reçu",
        "otp_mention": "Mention d'un code de sécurité",
        "remote_tool": "Outil de prise de contrôle à distance",
        "install_request": "Demande d'installer une application",
        "unusual_payment_channel": "Moyen de paiement inhabituel (carte prépayée, cryptomonnaie…)",
        "payment_ask": "Demande de paiement",
        "fee_demand": "Petits frais réclamés",
        "fraud_alert": "Alerte de fraude annoncée",
        "safe_account": "Déplacement d'argent vers un « compte sécurisé »",
        "credential_request": "Demande d'identifiants ou de données bancaires",
        "click_cta": "Incitation à cliquer",
        "subscription_renewal": "Faux renouvellement ou confirmation d'abonnement",
        "callback_request": "Demande de rappeler un numéro",
        "identity_bank": "Se présente comme une banque",
        "identity_carrier": "Se présente comme un transporteur",
        "parcel_problem": "Problème de colis annoncé",
        "toll_identity": "Se présente comme un péage",
        "toll_unpaid": "Péage impayé annoncé",
        "fine_identity": "Se présente comme l'administration des amendes",
        "fine_pay_demand": "Amende à payer",
        "refund_lure": "Remboursement promis",
        "identity_gov": "Se présente comme une administration",
        "family_new_number": "« Nouveau numéro » d'un proche",
        "family_money_ask": "Demande d'argent d'un proche",
        "tech_infected": "Appareil prétendument infecté",
        "tech_brand": "Se présente comme un support technique",
        "call_us_number": "Numéro d'assistance à appeler",
        "invest_lure": "Offre d'investissement",
        "guaranteed_return": "Rendement garanti",
        "invest_channel": "Investissement proposé par message",
        "bank_detail_change": "Changement de coordonnées bancaires",
        "iban_present": "IBAN mentionné",
        "romance_affection": "Relation affective en ligne",
        "romance_persona": "Profil de séduction",
        "romance_money": "Demande d'argent dans une relation en ligne",
        "channel_move": "Invitation à changer de messagerie",
        "job_lure": "Offre d'emploi",
        "job_earnings": "Gains faciles annoncés",
        "job_task": "Tâches à effectuer à distance",
        "job_upfront_cost": "Frais demandés avant l'emploi",
        "job_channel": "Recrutement par messagerie",
        "marketplace_ctx": "Vente entre particuliers",
        "marketplace_pay_link": "Lien de paiement envoyé par l'acheteur",
        "marketplace_offplatform": "Paiement ou échange hors de la plateforme",
        "marketplace_courier": "Transporteur imposé",
        "prompt_injection": "Tentative de manipuler l'analyse",
        "@url": "Présence d'un lien",
        "@phone_in_text": "Numéro de téléphone dans le message",
        "@qr": "Lien issu d'un QR code",
        "@shortener_url": "Lien raccourci",
        "@brand_url_mismatch": "Le lien ou l'adresse de l'expéditeur ne correspond pas à l'organisme cité",
        "@premium_callback": "Numéro surtaxé à rappeler",
    ]

    static let categories: [String: String] = [
        "bank_impersonation": "Fausse banque",
        "parcel_delivery": "Faux colis ou livraison",
        "toll_unpaid": "Faux péage impayé",
        "fine_payment": "Fausse amende",
        "refund_lure": "Faux remboursement",
        "government_impersonation": "Fausse administration",
        "family_new_number": "Faux proche (nouveau numéro)",
        "tech_support": "Faux support technique",
        "investment": "Faux investissement",
        "bank_details_change": "Changement de coordonnées bancaires",
        "romance": "Arnaque sentimentale",
        "job_offer": "Fausse offre d'emploi",
        "marketplace_p2p": "Arnaque entre particuliers",
        "otp_request": "Demande de code de sécurité",
        "remote_access": "Prise de contrôle à distance",
        "unusual_payment": "Paiement inhabituel",
        "pressure_tactics": "Pression psychologique",
        "manipulation_attempt": "Tentative de manipulation de l'analyse",
        "obfuscation": "Texte brouillé volontairement",
        "malicious_url": "Lien suspect",
        "reported_number": "Numéro signalé",
        "campaign_correlation": "Ressemble à une campagne déjà observée",
        "semantic": "Analyse sémantique locale",
    ]

    static let urlFlags: [String: String] = [
        "userinfo_trick": "adresse déguisée (texte avant un « @ »)",
        "mixed_script_host": "caractères d'alphabets mélangés",
        "whole_script_confusable": "caractères imitant des lettres latines",
        "punycode": "nom de domaine international codé",
        "ip_host": "adresse numérique au lieu d'un nom",
        "numeric_host": "adresse numérique",
        "shortener": "lien raccourci",
        "free_hosting": "hébergement gratuit",
        "suspicious_tld": "extension de site peu courante",
        "brand_in_subdomain": "nom d'organisme dans un sous-domaine",
        "brand_lookalike": "nom proche de celui d'un organisme",
        "brand_in_domain_unofficial": "nom d'organisme dans un site non officiel",
        "many_hyphens": "nom très haché",
        "digit_run": "longue suite de chiffres",
        "very_long_host": "adresse anormalement longue",
        "deep_subdomains": "nombreux sous-domaines",
        "multiple_encoding": "adresse encodée plusieurs fois",
        "unusual_port": "port inhabituel",
        "plain_http": "connexion non chiffrée",
        "unknown_suffix": "extension inconnue",
    ]

    static let contextRules: [String: String] = [
        "brand_url_mismatch": "Le lien ou l'adresse de l'expéditeur ne correspond pas à l'organisme cité",
        "institution_from_mobile": "Une institution vous contacte depuis un mobile personnel",
        "institution_from_foreign_number": "Une institution française vous contacte depuis un numéro étranger",
        "premium_rate_callback": "On vous demande de rappeler un numéro surtaxé",
        "unknown_contact_family_claim": "Un inconnu se présente comme un proche",
        "qr_in_unsolicited_message": "QR code dans un message non sollicité",
        "marketplace_from_unknown": "Demande de vente venant d'un inconnu",
    ]

    static let warnings: [String: String] = [
        "absence_of_signal_is_not_safety": "L'absence de signal détecté ne garantit pas que le contenu soit sûr.",
        "urls_not_opened": "Les liens n'ont pas été ouverts : seule leur forme a été examinée.",
        "input_truncated": "Le texte était très long : seule sa première partie a été analysée.",
        "caller_id_can_be_spoofed": "Un numéro affiché peut être usurpé.",
        "unknown_phone_is_not_safe": "Un numéro absent des listes n'est pas pour autant fiable.",
        "sources_degraded": "Certaines sources n'étaient pas disponibles : la confiance est réduite.",
        "semantic_layer_failed": "L'analyse sémantique locale n'a pas pu s'exécuter.",
        "manipulation_attempt_detected": "Le message contient des consignes visant à influencer l'analyse : elles ont été ignorées.",
    ]

    static let sourceNames: [V2SourceName: String] = [
        .urlIntel: "Réputation des liens",
        .phoneReputation: "Base de numéros signalés",
        .campaigns: "Campagnes connues",
        .semantic: "Analyse sémantique locale",
    ]

    static func sourceState(_ status: V2SourceStatus) -> String {
        switch status {
        case .available: "Disponible"
        case .stale: "Périmée"
        case .unavailable: "Indisponible"
        case .notConfigured: "Non configurée"
        }
    }

    static func level(_ key: String) -> String {
        switch key {
        case "none_detected": "Aucun signal évident"
        case "low": "Quelques indices faibles"
        case "medium": "Prudence"
        case "high": "Très suspect"
        case "critical": "Risque élevé"
        default: "Résultat indicatif"
        }
    }

    static func confidenceTitle(_ value: Double) -> String {
        switch value {
        case ..<0.4: "Confiance faible"
        case ..<0.7: "Confiance moyenne"
        default: "Confiance élevée"
        }
    }

    static func decision(_ recommended: String) -> String {
        switch recommended {
        case "warn": "À surveiller : restez prudent."
        case "verify": "À vérifier avant toute action, par un canal officiel."
        case "identify_call": "Appel à identifier comme suspect."
        case "auto_block_eligible": "Blocage envisageable : la décision vous appartient."
        default: "Aucune action particulière recommandée par l'analyse."
        }
    }

    /// Libellé d'un facteur de confiance ; les identifiants inconnus sont ignorés.
    static func confidenceNote(_ factor: String) -> String? {
        let parts = factor.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts[0] {
        case "strong_verified_evidence": return "Une preuve vérifiée par une source fiable a été trouvée."
        case "text_signal_families": return "Plusieurs types d'indices concordent dans le texte."
        case "independent_layers_agree": return "Des analyses indépendantes (texte, lien, numéro…) concordent."
        case "noisy_input": return "Le texte est bruité ou volontairement déformé."
        case "ocr_input": return "Le texte vient d'une capture d'écran : la lecture peut comporter des erreurs."
        case "input_truncated": return "Le texte était trop long et a été tronqué."
        case "no_signal_is_not_verification": return "Aucun signal ne vaut pas vérification."
        case "remote_unavailable": return "La vérification auprès du serveur n'a pas pu avoir lieu."
        case "local_remote_disagree": return "L'analyse locale et celle du serveur ne concluent pas pareil."
        case "remote_agrees": return "L'analyse du serveur confirme le résultat local."
        case "source_stale", "source_unavailable", "source_not_configured":
            let name = parts.count > 1 ? V2SourceName(rawValue: parts[1]).flatMap { sourceNames[$0] } : nil
            return "Source « \(name ?? "inconnue") » \(parts[0] == "source_stale" ? "périmée" : parts[0] == "source_unavailable" ? "indisponible" : "non configurée")."
        default: return nil
        }
    }

    static func actions(for categories: [String], hasLink: Bool, hasPhone: Bool) -> [RecommendedAction] {
        var actions: [RecommendedAction] = []
        func add(_ a: RecommendedAction) { if !actions.contains(a) { actions.append(a) } }
        if hasLink { add(.doNotClick) }
        for category in categories {
            switch category {
            case "bank_impersonation", "bank_details_change": add(.callBank); add(.keepCodesPrivate); add(.contactOfficialNumber)
            case "otp_request": add(.keepCodesPrivate)
            case "parcel_delivery", "toll_unpaid", "fine_payment", "refund_lure", "government_impersonation": add(.contactOfficialNumber); add(.report33700)
            case "family_new_number": add(.askRelative); add(.contactOfficialNumber)
            case "tech_support", "remote_access": add(.changePassword); add(.contactOfficialNumber)
            case "investment", "romance", "job_offer", "marketplace_p2p", "unusual_payment": add(.askRelative); add(.report33700)
            case "reported_number": add(.blockSender); add(.report33700)
            default: break
            }
        }
        add(.contactOfficialNumber)
        add(.askRelative)
        if !categories.isEmpty { add(.report33700) }
        if hasPhone && !categories.isEmpty { add(.blockSender) }
        return actions
    }
}
