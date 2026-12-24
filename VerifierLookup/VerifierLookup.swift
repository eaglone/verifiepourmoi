//
//  VerifierLookup.swift
//  VerifierLookup
//
//  Identification d'appels en direct (Live Caller ID Lookup) : à chaque appel entrant, iOS interroge le serveur de
//  « Vérifie pour moi » par Private Information Retrieval (le serveur ne sait pas quel numéro appelle) et affiche
//  « Démarchage commercial » si le numéro appartient aux tranches réservées par l'Arcep. Rien n'est chargé sur
//  l'iPhone : c'est ce qui permet de couvrir les 12 millions de numéros que l'annuaire CallKit refuse.
//
//  Le jeton utilisateur est déposé par l'app dans l'App Group (voir LiveLookupSharedStore) ; sans jeton, la requête
//  part avec un jeton vide et le service la refuse.
//

import ExtensionFoundation
import Foundation
import IdentityLookup

@main
struct VerifierLookup: LiveCallerIDLookupProtocol {
    /// Racine du service PIR : le système y ajoute /config, /key et /queries. Apple exige des sous-domaines
    /// (pas de chemin). Ces valeurs doivent être identiques à `NSPIRConfiguration` dans Info.plist.
    private static let serviceURL = URL(string: "https://pir.verifiepourmoi.fr")!
    private static let tokenIssuerURL = URL(string: "https://issuer.verifiepourmoi.fr")!

    var context: LiveCallerIDLookupExtensionContext {
        LiveCallerIDLookupExtensionContext(
            serviceURL: Self.serviceURL,
            // Émetteur de jetons Privacy Pass : sous-domaine distinct, servi par le même service PIR.
            tokenIssuerURL: Self.tokenIssuerURL,
            // Jeton déposé par l'app (App Group). Jamais écrit dans le code ni dans les journaux.
            userTierToken: LiveLookupSharedStore.activeToken() ?? Data())
    }
}
