import Foundation

/// Listes de termes (déjà normalisés : minuscules, sans accents). Compilées une seule fois.
nonisolated enum Terms {
    static let urgency = TermSet(phrases: [
        "urgent", "immediat", "dans les 24", "sous 24", "sous 48", "dernier rappel", "sans delai",
        "derniere chance", "au plus vite", "dans l'heure", "aujourd'hui meme", "avant ce soir", "des maintenant"
    ])
    static let threat = TermSet(phrases: [
        "suspendu", "suspension", "bloque", "sera ferme", "sera clos", "sera desactive", "sera supprime",
        "poursuite", "sanction", "majoration", "huissier", "saisie", "resiliation", "penalite"
    ])
    static let accountContext = TermSet(phrases: ["compte", "carte", "abonnement", "dossier", "colis", "permis", "contrat", "livraison", "impot"])
    static let payVerbs = TermSet(phrases: ["payer", "payez", "paiement", "regler", "reglez", "reglement", "frais de", "regulariser", "regularisez", "acquitter"])
    static let pressureNow = TermSet(phrases: ["maintenant", "immediat", "sous 24", "sous 48", "rapidement", "dernier rappel", "avant le", "avant ce soir"])
    static let requestVerbs = TermSet(phrases: [
        "communiqu", "envoy", "fournis", "saisi", "renseign", "confirm", "donn", "transmet",
        "mettre a jour", "mettez a jour", "actualis", "verifi", "indiqu", "repondez", "dictez", "partag"
    ])
    /// Formules rassurantes réelles des banques : elles NE sont PAS une demande.
    static let warningAgainstSharing = TermSet(phrases: [
        "ne communiquez jamais", "ne communiquez pas", "ne donnez jamais", "ne partagez jamais",
        "ne divulguez", "ne transmettez jamais", "ne le communiquez", "ne la communiquez"
    ])
    static let bankData = TermSet(
        words: ["iban", "rib", "cvv"],
        phrases: ["carte bancaire", "carte de credit", "numero de carte", "cryptogramme", "coordonnees bancaires", "date d'expiration", "informations bancaires", "identifiants bancaires"]
    )
    static let secretCodes = TermSet(
        words: ["otp", "identifiant", "identifiants"],
        phrases: ["mot de passe", "code de validation", "code sms", "code recu", "code confidentiel", "code secret", "code de securite", "code a usage unique", "code d'authentification", "code de verification", "3d secure", "3dsecure", "code personnel"]
    )
    static let bankWords = TermSet(words: ["banque", "bancaire", "virement", "iban", "rib"], phrases: ["carte bancaire", "votre compte", "conseiller"])
    static let prepaidSpecific = TermSet(words: ["pcs", "transcash", "neosurf", "paysafecard"], phrases: ["coupon pcs", "recharge pcs"])
    static let prepaidGeneric = TermSet(phrases: ["carte cadeau", "cartes cadeaux", "carte prepayee", "carte recharge"])
    static let buyOrCode = TermSet(phrases: ["achet", "code", "photo", "gratt", "numero"])
    static let bankerPhrases = TermSet(phrases: [
        "conseiller bancaire", "service fraude", "service securite", "departement fraude", "votre conseiller",
        "securiser votre compte", "votre banque", "compte securise"
    ])
    static let fraudCue = TermSet(phrases: [
        "fraude", "operation suspecte", "transaction suspecte", "piratage", "pirate", "acces non autorise",
        "connexion suspecte", "securis", "depense inhabituelle", "opposition"
    ])
    static let transfer = TermSet(words: ["virement", "virements", "virer", "vire", "transferer", "transfert"])
    static let newAccount = TermSet(phrases: ["nouvel iban", "nouveau rib", "nouveau compte", "compte securise", "compte sur", "iban ci-dessous", "coordonnees ci-dessous"])
    static let relatives = TermSet(words: ["maman", "papa", "mamie", "papi", "papy"], phrases: ["c'est moi", "cest moi", "mon enfant"])
    static let newNumber = TermSet(phrases: [
        "nouveau numero", "change de numero", "changer de numero", "nouveau portable", "nouveau telephone",
        "telephone casse", "telephone perdu", "telephone en panne", "ancien numero", "ecran casse",
        "perdu mon telephone", "casse mon telephone"
    ])
    static let remote = TermSet(phrases: ["anydesk", "teamviewer", "prise en main", "acces a distance", "controle a distance", "quicksupport", "rustdesk", "airdroid", "telecommande"])
    static let messengers = TermSet(words: ["whatsapp", "telegram"])
    static let messengerPush = TermSet(phrases: ["contactez", "rejoignez", "ecrivez", "continuer", "repondre", "ajoutez", "passez sur", "venez sur", "discutons sur", "parlons sur"])
    static let deliveryWords = TermSet(
        words: ["colis", "livraison", "transporteur", "chronopost", "colissimo", "dhl", "livreur", "expedition"],
        phrases: ["mondial relay", "boite aux lettres", "point relais", "colis prive"]
    )
    static let deliverySecondary = TermSet(phrases: [
        "frais", "adresse", "echec", "impossible", "payer", "reprogrammer", "reporter", "absent", "douane",
        "retenu", "ne rentrait pas", "pas pu", "indication", "indiquez", "en attente", "non livre"
    ])
    static let toll = TermSet(
        words: ["peage", "telepeage", "amende", "contravention", "radar", "infraction", "pv"],
        phrases: ["exces de vitesse", "timbre fiscal", "avis de contravention"]
    )
    static let refund = TermSet(phrases: ["remboursement", "rembourser", "trop percu", "indemnisation", "credit d'impot", "prime exceptionnelle", "aide exceptionnelle"])
    static let action = TermSet(phrases: [
        "cliquez", "connectez", "consultez", "accedez", "verifiez", "confirmez", "regularis", "mettez a jour",
        "suivez", "telechargez", "payez", "remboursement", "dossier", "colis", "amende", "livraison", "ouvrez", "appuyez"
    ])
    static let unusualWording = TermSet(phrases: ["cher client", "cher utilisateur", "cher membre", "veuillez de", "vous etes selectionne", "cliquez ici immediatement", "votre compte sera fermer", "felicitations vous avez gagne"])
    static let vote = TermSet(words: ["vote", "votes", "voter", "votez"])
    static let contest = TermSet(words: ["concours"], phrases: ["bourse", "candidat", "inscrit", "finaliste"])
    /// Petit montant en euros (« 2,90 EUR », « 1.99 € »).
    static let smallAmount = CompiledRegex(#"(?<![0-9.,])\d{1,2}(?:[.,]\d{1,2})? ?(?:eur\b|euros?\b|€)"#)
    static let deadline = CompiledRegex(#"(?<![a-z0-9])avant \d{1,2} ?(?:h|heures?)(?![a-z])"#)
}

/// Conditions partagées entre règles (calculées à la demande, jamais en double dans une même règle).
nonisolated enum Conditions {
    static func codeRequest(_ c: AnalysisContext) -> Bool {
        c.has(Terms.secretCodes) && c.has(Terms.requestVerbs) && !c.has(Terms.warningAgainstSharing)
    }

    static func bankContext(_ c: AnalysisContext) -> Bool {
        c.organizations.contains { $0.kind == .bank } || c.has(Terms.bankWords)
    }

    static func changedNumber(_ c: AnalysisContext) -> Bool {
        c.has(Terms.relatives) && c.has(Terms.newNumber)
    }

    static func urgentTransfer(_ c: AnalysisContext) -> Bool {
        c.has(Terms.transfer) && c.has(Terms.urgency)
            && (bankContext(c) || c.has(Terms.newAccount) || c.has(Terms.fraudCue) || changedNumber(c))
    }

    static func hasDeliveryMention(_ c: AnalysisContext) -> Bool {
        c.has(Terms.deliveryWords) || c.compact.contains("livraison") || c.compact.contains("colis")
    }

    /// Une adresse imite-t-elle un organisme connu sans en être le domaine officiel ?
    static func hasLookalikeLink(_ c: AnalysisContext) -> Bool {
        c.links.contains { link in
            !link.isKnownOfficial && c.catalog.organizations.contains {
                LinkAnalyzer.imitates($0, host: link.host, registrable: link.registrableDomain)
            }
        }
    }
}

nonisolated enum RuleCatalog {
    static let all: [any RiskRule] = [
        ClosureRule(id: "pressure.urgency", kind: .urgency, category: .pressure, strength: .weak, weight: 15,
                    title: "Urgence ou menace", explanation: "Le message pousse à agir vite ou menace de conséquences.") { c in
            c.has(Terms.urgency) || (c.hasUnofficialLink && Terms.deadline.isMatch(in: c.normalized, range: c.fullRange))
        },
        ClosureRule(id: "pressure.threat", kind: .threat, category: .pressure, strength: .moderate, weight: 18,
                    title: "Menace de blocage ou de sanction", explanation: "Une suspension, une saisie ou une pénalité est évoquée pour vous faire agir sans réfléchir.") { c in
            c.has(Terms.threat) && (c.hasUnofficialLink || !c.organizations.isEmpty || c.has(Terms.accountContext))
        },
        ClosureRule(id: "financial.payment", kind: .payment, category: .financial, strength: .moderate, weight: 18,
                    title: "Paiement rapide demandé", explanation: "Une somme à payer rapidement peut servir de prétexte à un faux site.") { c in
            c.has(Terms.payVerbs) && (c.hasUnofficialLink || c.has(Terms.pressureNow)) && !Conditions.urgentTransfer(c)
        },
        ClosureRule(id: "credentials.bankDetails", kind: .bankDetails, category: .credentials, strength: .strong, weight: 30,
                    title: "Coordonnées bancaires demandées", explanation: "Un message demande des données de carte ou de compte.",
                    recommendations: [.keepCodesPrivate, .callBank]) { c in
            c.has(Terms.bankData) && c.has(Terms.requestVerbs) && !c.has(Terms.warningAgainstSharing)
        },
        ClosureRule(id: "credentials.secretCode", kind: .secretCode, category: .credentials, strength: .strong, weight: 35,
                    title: "Mot de passe ou code demandé", explanation: "Un code de validation ou un mot de passe ne doit pas être transmis par message.",
                    recommendations: [.keepCodesPrivate, .changePassword]) { c in
            Conditions.codeRequest(c) && !Conditions.bankContext(c)
        },
        ClosureRule(id: "credentials.bankCode", kind: .bankCode, category: .credentials, strength: .critical, weight: 45,
                    title: "Code ou mot de passe bancaire demandé", explanation: "Aucune banque ne demande un code reçu par SMS ou un mot de passe par message ou par téléphone. C’est la méthode la plus utilisée pour vider un compte.",
                    recommendations: [.keepCodesPrivate, .callBank, .changePassword]) { c in
            Conditions.codeRequest(c) && Conditions.bankContext(c)
        },
        ClosureRule(id: "financial.urgentTransfer", kind: .urgentTransfer, category: .financial, strength: .critical, weight: 50,
                    title: "Virement urgent demandé", explanation: "Une demande de virement pressante, surtout vers un « compte sécurisé », est une technique classique de fraude.",
                    recommendations: [.callBank, .askRelative]) { c in
            Conditions.urgentTransfer(c)
        },
        ClosureRule(id: "financial.prepaid", kind: .prepaidCard, category: .financial, strength: .strong, weight: 30,
                    title: "Coupon ou carte prépayée", explanation: "Les cartes cadeaux et coupons sont souvent demandés pour des paiements difficiles à récupérer.") { c in
            c.has(Terms.prepaidSpecific)
                || (c.has(Terms.prepaidGeneric) && c.has(Terms.buyOrCode) && c.has(Terms.requestVerbs))
        },
        ClosureRule(id: "impersonation.fakeBanker", kind: .fakeBanker, category: .impersonation, strength: .strong, weight: 27,
                    title: "Conseiller bancaire présumé", explanation: "Un appel ou message se présentant comme votre banque doit être vérifié avec son numéro officiel.",
                    recommendations: [.callBank]) { c in
            let bankMention = c.organizations.contains { $0.kind == .bank } || c.has(Terms.bankerPhrases)
            return bankMention && (c.has(Terms.fraudCue) || c.has(Terms.urgency) || c.has(Terms.threat)
                                   || (c.has(Terms.bankerPhrases) && c.has(Terms.requestVerbs)))
        },
        ClosureRule(id: "social.changedNumber", kind: .changedNumber, category: .social, strength: .strong, weight: 35,
                    title: "Proche avec un nouveau numéro", explanation: "Cette histoire peut servir à demander de l’argent en se faisant passer pour un proche.",
                    recommendations: [.askRelative]) { c in
            Conditions.changedNumber(c)
        },
        ClosureRule(id: "impersonation.remoteAccess", kind: .remoteAccess, category: .impersonation, strength: .strong, weight: 40,
                    title: "Prise en main à distance", explanation: "Installer un outil de contrôle à distance peut donner accès à votre appareil.") { c in
            c.has(Terms.remote)
        },
        ClosureRule(id: "social.otherMessenger", kind: .otherMessenger, category: .social, strength: .weak, weight: 13,
                    title: "Poursuite sur une messagerie", explanation: "Déplacer l’échange vers une autre application peut compliquer la vérification.") { c in
            c.has(Terms.messengers) && c.has(Terms.messengerPush)
        },
        ClosureRule(id: "delivery.problem", kind: .delivery, category: .delivery, strength: .moderate, weight: 20,
                    title: "Problème de livraison présumé", explanation: "Le colis sert de prétexte à une action ou à un paiement.") { c in
            Conditions.hasDeliveryMention(c) && (c.hasUnofficialLink || c.has(Terms.deliverySecondary))
        },
        ClosureRule(id: "impersonation.tollOrFine", kind: .tollOrFine, category: .impersonation, strength: .moderate, weight: 24,
                    title: "Péage ou amende présumé", explanation: "Les faux avis de péage ou d’amende demandent un petit paiement sur un faux site.") { c in
            c.has(Terms.toll) && (c.hasUnofficialLink || (c.has(Terms.payVerbs) && (c.has(Terms.urgency) || c.has(Terms.threat))))
        },
        ClosureRule(id: "impersonation.administrativeRefund", kind: .administrativeRefund, category: .impersonation, strength: .moderate, weight: 24,
                    title: "Remboursement administratif présumé", explanation: "Un remboursement inattendu peut conduire à une collecte de données.") { c in
            c.organizations.contains { $0.kind == .administration } && c.has(Terms.refund)
                && (c.hasUnofficialLink || c.has(Terms.requestVerbs))
        },
        ClosureRule(id: "link.shortURL", kind: .shortURL, category: .link, strength: .weak, weight: 22,
                    title: "Lien raccourci", explanation: "Un lien raccourci masque la destination réelle.") { c in
            c.links.contains { $0.isShortener }
        },
        ClosureRule(id: "link.ipAddress", kind: .ipAddress, category: .link, strength: .moderate, weight: 28,
                    title: "Adresse IP dans un lien", explanation: "Une adresse numérique à la place d’un nom de site mérite une vérification.") { c in
            c.links.contains { $0.isIPAddress }
        },
        ClosureRule(id: "link.deceptiveCharacters", kind: .deceptiveDomain, category: .link, strength: .moderate, weight: 28,
                    title: "Adresse avec caractères trompeurs", explanation: "L’adresse contient des caractères inhabituels qui ressemblent à des lettres ordinaires.") { c in
            c.links.contains { $0.hasDeceptiveCharacters }
        },
        ClosureRule(id: "link.hiddenCharacters", kind: .hiddenCharacters, category: .link, strength: .moderate, weight: 15,
                    title: "Caractères invisibles", explanation: "Le message contient des caractères invisibles, parfois utilisés pour tromper la lecture d’un lien.") { c in
            c.hasHiddenCharacters && c.hasLink
        },
        ClosureRule(id: "link.randomDomain", kind: .randomDomain, category: .link, strength: .moderate, weight: 22,
                    title: "Nom de site inhabituel", explanation: "Le nom du site ressemble à une suite de caractères aléatoires, comme sur de nombreux faux sites.") { c in
            c.links.contains { $0.looksRandomlyGenerated }
        },
        ClosureRule(id: "link.lookalike", kind: .lookalikeDomain, category: .link, strength: .strong, weight: 45,
                    title: "Adresse imitant un organisme", explanation: "Le nom d’un organisme connu apparaît dans l’adresse, mais le site n’est pas le sien. Contenir un nom connu ne prouve pas qu’un site est officiel.",
                    recommendations: [.doNotClick]) { c in
            Conditions.hasLookalikeLink(c)
        },
        ClosureRule(id: "link.domainMismatch", kind: .domainMismatch, category: .link, strength: .strong, weight: 28,
                    title: "Adresse incohérente avec l’organisme", explanation: "Le lien ne correspond pas à l’organisme mentionné dans le message.") { c in
            guard !c.organizations.isEmpty, c.has(Terms.action) else { return false }
            let mismatch = c.links.contains { link in
                !c.organizations.contains { $0.owns(host: link.host, registrable: link.registrableDomain) }
            }
            return mismatch && !Conditions.hasLookalikeLink(c)
        },
        ClosureRule(id: "sender.lookalike", kind: .senderLookalike, category: .impersonation, strength: .strong, weight: 45,
                    title: "Expéditeur imitant un organisme", explanation: "L’adresse de l’expéditeur reprend le nom d’un organisme connu, mais n’est pas la sienne.",
                    recommendations: [.doNotClick, .blockSender]) { c in
            c.senders.contains { sender in
                !sender.isKnownOfficial && c.catalog.organizations.contains {
                    LinkAnalyzer.imitates($0, host: sender.host, registrable: sender.registrableDomain)
                }
            }
        },
        ClosureRule(id: "sender.mismatch", kind: .senderMismatch, category: .impersonation, strength: .strong, weight: 35,
                    title: "Adresse de l’expéditeur incohérente", explanation: "Le message se présente comme venant d’un organisme connu, mais l’adresse d’envoi ou de réponse est celle d’un autre domaine.",
                    recommendations: [.doNotClick, .blockSender]) { c in
            guard !c.organizations.isEmpty, !c.senders.isEmpty else { return false }
            let mismatch = c.senders.contains { sender in
                !c.organizations.contains { $0.owns(host: sender.host, registrable: sender.registrableDomain) }
            }
            // Si l'adresse imite l'organisme, la règle « Expéditeur imitant » s'applique à la place.
            let imitates = c.senders.contains { sender in
                !sender.isKnownOfficial && c.catalog.organizations.contains {
                    LinkAnalyzer.imitates($0, host: sender.host, registrable: sender.registrableDomain)
                }
            }
            return mismatch && !imitates
        },
        ClosureRule(id: "financial.smallDeliveryFee", kind: .smallFee, category: .financial, strength: .moderate, weight: 20,
                    title: "Petite somme demandée pour un colis", explanation: "Un faux suivi de colis réclame souvent quelques euros pour récupérer vos données bancaires.") { c in
            Conditions.hasDeliveryMention(c) && c.has(Terms.action)
                && Terms.smallAmount.isMatch(in: c.normalized, range: c.fullRange)
        },
        ClosureRule(id: "social.voteContest", kind: .voteContest, category: .social, strength: .moderate, weight: 30,
                    title: "Demande de vote pour un concours", explanation: "Les faux votes de concours, souvent envoyés par un contact piraté, mènent à un site qui collecte numéro de téléphone ou carte bancaire.",
                    recommendations: [.doNotClick, .askRelative]) { c in
            c.has(Terms.vote) && c.has(Terms.contest) && c.hasUnofficialLink
        },
        ClosureRule(id: "link.cheapTLD", kind: .cheapDomain, category: .link, strength: .weak, weight: 15,
                    title: "Extension de site peu fiable", explanation: "Cette extension d’adresse est très utilisée par les faux sites, car elle coûte presque rien.") { c in
            c.links.contains { link in
                !link.isKnownOfficial && !link.isIPAddress
                    && LinkAnalyzer.cheapTLDs.contains(String(link.registrableDomain.split(separator: ".").last ?? ""))
            }
        },
        ClosureRule(id: "phone.telemarketing", kind: .telemarketingNumber, category: .social, strength: .weak, weight: 20,
                    title: "Numéro de démarchage commercial", explanation: "Ce numéro appartient à une tranche que la loi réserve au démarchage téléphonique. Un appel venant de là est une vente ou une prospection, pas un service officiel.",
                    recommendations: [.blockSender]) { c in
            c.phoneInfos.contains { $0.isTelemarketing }
        },
        ClosureRule(id: "phone.posingFromTelemarketing", kind: .posingFromTelemarketing, category: .impersonation, strength: .strong, weight: 35,
                    title: "Faux organisme depuis un numéro de démarchage", explanation: "Une banque, une administration ou un transporteur n’appelle jamais depuis un numéro réservé au démarchage. Quelqu’un se fait probablement passer pour eux.",
                    recommendations: [.contactOfficialNumber, .blockSender]) { c in
            guard c.phoneInfos.contains(where: { $0.isTelemarketing }) else { return false }
            return !c.organizations.isEmpty || c.has(Terms.bankerPhrases) || c.has(Terms.fraudCue)
        },
        ClosureRule(id: "phone.premium", kind: .premiumNumber, category: .financial, strength: .moderate, weight: 28,
                    title: "Numéro surtaxé", explanation: "Les numéros en 08 9x coûtent cher à rappeler. Les fraudeurs s’en servent pour vous faire payer un appel.") { c in
            c.phoneInfos.contains { $0.isPremium }
        },
        ClosureRule(id: "phone.international", kind: .internationalNumber, category: .social, strength: .weak, weight: 18,
                    title: "Appel étranger à rappeler", explanation: "Une seule sonnerie depuis un numéro étranger inconnu sert souvent à vous faire rappeler un numéro surtaxé. Ne rappelez pas.",
                    recommendations: [.blockSender]) { c in
            c.phoneInfos.contains { $0.isSuspiciousInternational }
        },
        ClosureRule(id: "wording.unusual", kind: .unusualWording, category: .social, strength: .weak, weight: 10,
                    title: "Formulation inhabituelle", explanation: "Une tournure ou des fautes répétées invitent à vérifier l’origine du message.") { c in
            c.has(Terms.unusualWording)
        }
    ]
}
