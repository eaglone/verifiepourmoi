import Foundation
import os

nonisolated enum OrganizationKind: Sendable {
    case bank, delivery, administration, toll
    /// Organisme sans rôle particulier dans les règles (ex. jeu de test du serveur).
    case other
}

/// Organisme que les fraudeurs imitent souvent.
/// Le nom d'une marque dans une adresse n'est JAMAIS une preuve d'authenticité :
/// seul le domaine enregistrable exact (`officialDomains`) est considéré comme cohérent.
nonisolated struct Organization: Sendable {
    let id: String
    let kind: OrganizationKind
    /// Façons de nommer l'organisme dans un message (déjà normalisées).
    let mentions: TermSet
    /// Fragments de marque qui, dans une adresse non officielle, révèlent une imitation.
    let brandTokens: [String]
    /// Domaines officiels : domaines enregistrables, ou noms d'hôte complets (leurs sous-domaines sont inclus).
    let officialDomains: Set<String>

    /// Cette adresse appartient-elle à l'organisme ? Le nom d'une marque dans l'adresse ne suffit jamais :
    /// seul un domaine officiel exact (ou un de ses sous-domaines) est reconnu.
    func owns(host: String, registrable: String) -> Bool {
        if officialDomains.contains(registrable) { return true }
        return officialDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

nonisolated enum Organizations {
    static let all: [Organization] = [
        Organization(id: "impots", kind: .administration,
                     mentions: TermSet(words: ["impots", "dgfip"], phrases: ["finances publiques", "service des impots"]),
                     brandTokens: ["impots", "dgfip"], officialDomains: ["impots.gouv.fr", "finances.gouv.fr"]),
        Organization(id: "ameli", kind: .administration,
                     mentions: TermSet(words: ["ameli", "cpam"], phrases: ["assurance maladie"]),
                     brandTokens: ["ameli", "cpam", "assurancemaladie"], officialDomains: ["ameli.fr", "assurance-maladie.fr"]),
        Organization(id: "caf", kind: .administration,
                     mentions: TermSet(words: ["caf"], phrases: ["allocations familiales"]),
                     brandTokens: ["caf"], officialDomains: ["caf.fr", "mon-enfant.fr"]),
        Organization(id: "servicepublic", kind: .administration,
                     mentions: TermSet(phrases: ["service public", "service-public"]),
                     brandTokens: ["servicepublic"], officialDomains: ["service-public.fr"]),
        Organization(id: "antai", kind: .administration,
                     mentions: TermSet(words: ["antai"], phrases: ["amendes.gouv", "amende forfaitaire", "avis de contravention"]),
                     brandTokens: ["antai", "amendes"], officialDomains: ["antai.gouv.fr", "amendes.gouv.fr", "service-public.fr"]),
        Organization(id: "laposte", kind: .delivery,
                     mentions: TermSet(words: ["colissimo", "laposte"], phrases: ["la poste"]),
                     brandTokens: ["laposte", "colissimo"], officialDomains: ["laposte.fr", "colissimo.fr"]),
        Organization(id: "chronopost", kind: .delivery,
                     mentions: TermSet(words: ["chronopost"]),
                     brandTokens: ["chronopost"], officialDomains: ["chronopost.fr"]),
        Organization(id: "mondialrelay", kind: .delivery,
                     mentions: TermSet(phrases: ["mondial relay", "mondialrelay"]),
                     brandTokens: ["mondialrelay"], officialDomains: ["mondialrelay.fr"]),
        Organization(id: "dhl", kind: .delivery,
                     mentions: TermSet(words: ["dhl"]),
                     brandTokens: ["dhl"], officialDomains: ["dhl.com", "dhl.fr"]),
        Organization(id: "colisprive", kind: .delivery,
                     mentions: TermSet(phrases: ["colis prive", "colisprive"]),
                     brandTokens: ["colisprive"], officialDomains: ["colisprive.com", "colisprive.fr"]),
        Organization(id: "creditagricole", kind: .bank,
                     mentions: TermSet(phrases: ["credit agricole", "credit-agricole"]),
                     brandTokens: ["creditagricole"], officialDomains: ["credit-agricole.fr", "credit-agricole.com"]),
        Organization(id: "bnp", kind: .bank,
                     mentions: TermSet(words: ["bnp"], phrases: ["bnp paribas"]),
                     brandTokens: ["bnpparibas", "bnp"], officialDomains: ["bnpparibas.com", "bnpparibas.net", "mabanque.bnpparibas"]),
        Organization(id: "societegenerale", kind: .bank,
                     mentions: TermSet(phrases: ["societe generale"]),
                     brandTokens: ["societegenerale"], officialDomains: ["societegenerale.fr", "societegenerale.com", "sg.fr"]),
        Organization(id: "labanquepostale", kind: .bank,
                     mentions: TermSet(phrases: ["banque postale"]),
                     brandTokens: ["labanquepostale", "banquepostale"], officialDomains: ["labanquepostale.fr"]),
        Organization(id: "caisseepargne", kind: .bank,
                     mentions: TermSet(phrases: ["caisse d'epargne", "caisse epargne"]),
                     brandTokens: ["caisseepargne", "caisse-epargne"], officialDomains: ["caisse-epargne.fr"]),
        Organization(id: "creditmutuel", kind: .bank,
                     mentions: TermSet(phrases: ["credit mutuel"]),
                     brandTokens: ["creditmutuel"], officialDomains: ["creditmutuel.fr"]),
        Organization(id: "lcl", kind: .bank,
                     mentions: TermSet(words: ["lcl"]),
                     brandTokens: ["lcl"], officialDomains: ["lcl.fr"]),
        Organization(id: "boursorama", kind: .bank,
                     mentions: TermSet(words: ["boursorama", "boursobank"]),
                     brandTokens: ["boursorama", "boursobank"], officialDomains: ["boursorama.com", "boursobank.com"]),
        Organization(id: "peage", kind: .toll,
                     mentions: TermSet(words: ["telepeage", "peage", "sanef", "ulys"], phrases: ["vinci autoroutes", "liber-t"]),
                     brandTokens: ["telepeage", "peage", "sanef", "ulys", "vinciautoroutes"],
                     officialDomains: ["vinci-autoroutes.com", "sanef.com", "ulys.com", "aprr.fr", "autoroutes.fr"])
    ]

}

/// Ensemble d'organismes utilisé par une analyse : règles embarquées, éventuellement complétées
/// par une liste signée et vérifiée envoyée par le serveur.
nonisolated struct OrganizationCatalog: Sendable {
    /// Version des règles (« 2026.12.1 »). Celle des règles embarquées est la plus ancienne possible.
    let version: String
    let organizations: [Organization]
    private let officialDomains: Set<String>

    init(version: String, organizations: [Organization]) {
        self.version = version
        self.organizations = organizations
        self.officialDomains = Set(organizations.flatMap(\.officialDomains))
    }

    static let embedded = OrganizationCatalog(version: "2026.12.0", organizations: Organizations.all)

    /// Un domaine est « officiel » s'il appartient à au moins un organisme connu.
    func isOfficial(host: String, registrable: String) -> Bool {
        if officialDomains.contains(registrable) { return true }
        return officialDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Les organismes du serveur remplacent ceux de même identifiant ; les organismes embarqués
    /// absents de la liste du serveur sont conservés (une liste serveur incomplète ne fait jamais
    /// perdre de couverture).
    func merging(serverOrganizations: [Organization], version: String) -> OrganizationCatalog {
        let serverIDs = Set(serverOrganizations.map(\.id))
        let kept = organizations.filter { !serverIDs.contains($0.id) }
        return OrganizationCatalog(version: version, organizations: kept + serverOrganizations)
    }
}

/// Catalogue courant, lisible depuis n'importe quel thread, remplaçable après une mise à jour vérifiée.
nonisolated final class OrganizationCatalogStore: Sendable {
    static let shared = OrganizationCatalogStore()

    private let storage: OSAllocatedUnfairLock<OrganizationCatalog>

    init(initial: OrganizationCatalog = .embedded) {
        storage = OSAllocatedUnfairLock(initialState: initial)
    }

    var current: OrganizationCatalog { storage.withLock { $0 } }

    func replace(with catalog: OrganizationCatalog) {
        storage.withLock { $0 = catalog }
    }
}
