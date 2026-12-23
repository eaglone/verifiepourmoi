# Identification d'appels en direct (Live Caller ID Lookup)

**État : préparé, non activé.** Rien de ce qui suit n'est exposé aux utilisateurs ni routé en production tant que les étapes « Activation » ne sont pas faites.

## Pourquoi
L'annuaire CallKit (`VerifierCalls`) refuse de charger les 12 millions de numéros de démarchage de l'Arcep. Avec Live Caller ID Lookup, iOS interroge le serveur à chaque appel entrant : aucune liste n'est chargée sur l'iPhone. La requête utilise le chiffrement PIR (le serveur ne sait pas quel numéro est interrogé), les relais Oblivious HTTP d'Apple (l'adresse IP est masquée) et Privacy Pass (l'utilisateur n'est pas identifié).

## Côté app
- Cible `VerifierLookup` (extension « Live Caller ID Lookup », `com.prepavolsolutions.VerifiePourMoi.VerifierLookup`). **Non intégrée à l'app** : elle n'est pas dans « Embed App Extensions », donc elle n'est ni compilée avec l'app ni envoyée à l'App Store.
- Noms des jeux de données demandés par iOS : `com.prepavolsolutions.VerifiePourMoi.VerifierLookup.block` et `….identity`.
- `serviceURL` / `tokenIssuerURL` : `https://verifie.drone-ops-mission.fr/lookup`.
- `userTierToken` : vide pour l'instant (à fournir par l'app, via l'App Group, une fois l'émission des jetons en place).

## Côté serveur (VPS, `/opt/verifie-pir`)
- `src/` : dépôts Apple (`pir-service-example`, `swift-homomorphic-encryption`).
- `build.sh` : compile `PIRService`, `ConstructDatabase`, `PIRProcessDatabase` dans un conteneur Swift (3 CPU / 5 Go maximum). Binaires dans `bin/`.
- `make-datasets.py` : génère `identity.binpb` et `block.binpb` depuis `telemarketing_prefixes` (un numéro par entrée, `+33162000042`…). Streaming, sans dépendance.
- `prefixes.txt` : export des 17 préfixes Arcep.

> L'exemple d'Apple indique lui-même qu'il « ne doit pas être exécuté en production ». Il sert de référence fonctionnelle ; une exploitation réelle demande un durcissement (jetons utilisateurs, limitation de débit, supervision).

## Activation (dans l'ordre)
1. **Apple** : déposer l'adresse du service dans la CloudKit Console > Identity & Trust. Apple valide l'adresse ; sans cela l'extension ne reçoit aucune réponse.
2. **Données** : `make-datasets.py prefixes.txt data/`, puis `PIRProcessDatabase` (une configuration par jeu, voir la documentation d'Apple « Testing Live Caller ID Lookup »). Mesurer d'abord sur une tranche (mémoire et durée) avant les 12,5 millions.
3. **Service** : `PIRService --hostname 127.0.0.1 service-config.json`, derrière nginx sur `/lookup/` (jamais exposé directement).
4. **Jetons** : endpoint d'émission des jetons utilisateurs ; l'app les transmet à l'extension.
5. **App** : intégrer `VerifierLookup` à l'app (Embed App Extensions), activer la capacité si Apple l'exige, soumettre une nouvelle version.
6. **Confidentialité** : mettre à jour la politique (consultation serveur à l'appel, sans numéro lisible par le serveur) avant toute activation.
