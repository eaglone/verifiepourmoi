//
//  VerifierLookup.swift
//  VerifierLookup
//
//  Identification d'appels en direct (Live Caller ID Lookup) : à chaque appel entrant, iOS interroge le serveur de
//  « Vérifie pour moi » par Private Information Retrieval (le serveur ne sait pas quel numéro appelle) et affiche
//  « Démarchage commercial » si le numéro appartient aux tranches réservées par l'Arcep. Rien n'est chargé sur
//  l'iPhone : c'est ce qui permet de couvrir les 12 millions de numéros que l'annuaire CallKit refuse.
//
//  ÉTAT : préparé, NON ACTIVÉ. Cette cible n'est pas encore intégrée à l'app. Pour l'activer :
//  1. Apple doit avoir validé l'adresse du service (CloudKit Console > Identity & Trust).
//  2. Le serveur PIR doit tourner (voir /opt/verifie-pir sur le VPS) et publier les jeux « .block » et « .identity ».
//  3. Un jeton utilisateur doit être fourni (voir `userTierToken`).
//  4. Ajouter cette extension à l'app (Embed App Extensions) et la déclarer dans les réglages.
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
            // Jeton d'authentification de l'utilisateur : à fournir par l'app (partagé via l'App Group) une fois le
            // serveur prêt. Vide tant que l'émission des jetons n'est pas en place : le service refuse alors la requête.
            userTierToken: Data())
    }
}
