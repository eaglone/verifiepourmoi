# Identification d'appels en direct (Live Caller ID Lookup)

**État : préparé, non activé.** Rien de ce qui suit n'est exposé aux utilisateurs ni routé en production tant que les étapes « Activation » ne sont pas faites.

## Pourquoi
L'annuaire CallKit (`VerifierCalls`) refuse de charger les 12 millions de numéros de démarchage de l'Arcep. Avec Live Caller ID Lookup, iOS interroge le serveur à chaque appel entrant : aucune liste n'est chargée sur l'iPhone. La requête utilise le chiffrement PIR (le serveur ne sait pas quel numéro est interrogé), les relais Oblivious HTTP d'Apple (l'adresse IP est masquée) et Privacy Pass (l'utilisateur n'est pas identifié).

## Côté app
- Cible `VerifierLookup` (extension « Live Caller ID Lookup », `com.prepavolsolutions.VerifiePourMoi.VerifierLookup`). **Non intégrée à l'app** : elle n'est pas dans « Embed App Extensions », donc elle n'est ni compilée avec l'app ni envoyée à l'App Store.
- Noms des jeux de données demandés par iOS : `com.prepavolsolutions.VerifiePourMoi.VerifierLookup.block` et `….identity`.
- `serviceURL` / `tokenIssuerURL` : `https://pir.verifiepourmoi.fr` (service) et `https://issuer.verifiepourmoi.fr` (émetteur de jetons).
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

## Décisions et réponses pour le formulaire Apple

**Jeton utilisateur (`userTierToken`) : un jeton aléatoire par appareil.** Généré par l'app au premier lancement, conservé dans l'App Group et transmis à l'extension. Il n'est lié à aucun compte ni achat et n'identifie personne ; le serveur peut le révoquer s'il est abusif. (Non retenu : jeton commun, révocation impossible sans couper tous les utilisateurs ; jeton lié à l'achat, inutile tant que la fonction est gratuite.)

**Journaux du serveur (état au 2026-12-23, vérifié)**
- nginx, format `privacy` : IP anonymisée, date, méthode, chemin sans paramètres, code, taille, referer sans paramètres, User-Agent. Aucun corps de requête. Rotation quotidienne, **14 jours** conservés puis supprimés ; journal d'erreurs nettoyé à la rotation.
- Conteneur de l'API : 3 fichiers de 10 Mo maximum.
- Service PIR : à configurer pour ne journaliser ni jeton ni requête. Les numéros sont chiffrés (PIR), le serveur ne peut pas les lire.

**À fournir avant l'envoi du formulaire**
- Passerelle Oblivious HTTP (deux URL) : [À VÉRIFIER dans la documentation du formulaire].
- Enregistrements DNS TXT demandés par Apple : [À COMPLÉTER].
- Numéro fictif **+1 408 555 1212** à ajouter dans le jeu de données de test.
- Jeton de test Privacy Pass : émis par le serveur PIR une fois compilé et lancé.
- Volumes estimés (utilisateurs, appels par jour, taille des requêtes) : [À COMPLÉTER par l'éditeur ; aucune statistique d'usage disponible].

## Mesures sur le VPS (2026-12-23)
Outils compilés (`/opt/verifie-pir/bin`, exécutés via `pir-run.sh` dans un conteneur Swift plafonné). Essai sur 17 000 numéros (1 000 par tranche) :
- `identity.binpb` : 770 Ko → base traitée : **9,7 Mo** (facteur ≈ 12,6 ; ≈ 570 octets par numéro).
- Traitement : 18 s, pic mémoire 62 Mo. Service lancé sur `127.0.0.1:8085` (conteneur `verifie-pir-test`, 35 Mo) : répond **401 sans jeton** (authentification active).

**Extrapolation aux 12,5 millions de numéros (non mesurée, à confirmer)** : base traitée ≈ 7 Go, traitement ≈ 3 à 4 heures. Le service charge les bases en mémoire : le VPS actuel (7 Go, partagé avec la production) **ne convient pas** tel quel. Pistes : serveur dédié avec davantage de mémoire, tailles de partitions à ajuster, ou jeu de données réduit aux tranches les plus utiles.

## Circuit de validation en place (2026-12-24)
- Base : **1 tranche (+33162, 1 000 000 numéros) + le numéro fictif +1 408 555 1212**, 10 partitions de 100 000, 583 Mo. Traitement : 131 s, pic 1,7 Go (conteneur plafonné à 2 Go). **À ne pas dépasser sur ce VPS** : le traitement charge toute l'entrée en mémoire (4 tranches ont saturé le serveur et ont dû être arrêtées).
- Service : conteneur `verifie-pir` (660 Mo, plafonné à 1,5 Go), `127.0.0.1:8085`, redémarrage automatique. Jeton aléatoire dans `/opt/verifie-pir/prod/service-config.json` (droits 600).
- nginx : `location ^~ /lookup/` ajoutée à `verifie.drone-ops-mission.fr` (sauvegarde : `…conf.bak-pir-*`), sans journal d'accès. Sans jeton : **401** (testé via HTTPS).
- Taille de partition : 100 000 par partition traite 7× plus vite que 5 000, pour la même taille de base (≈ 580 octets par numéro). Les préréglages à plus grand module (`logt_13/16/17`) échouent sans paramètres supplémentaires : piste abandonnée.
- Pour tous les numéros (12,5 M, ≈ 7 Go) : serveur dédié (≥ 16 Go).

## Domaine et passerelle OHTTP (2026-12-24)

Apple exige des sous-domaines (pas de chemins). Domaine `verifiepourmoi.fr` (IONOS), A → IP du VPS, TXT sur `pir` :
`apple-live-caller-id-lookup=com.prepavolsolutions.VerifiePourMoi.VerifierLookup`.

| Rôle | URL | Backend |
|---|---|---|
| Service PIR | `https://pir.verifiepourmoi.fr` | conteneur `verifie-pir`, 127.0.0.1:8085 |
| Émetteur Privacy Pass | `https://issuer.verifiepourmoi.fr` | même service (routes `/.well-known/private-token-issuer-directory`, `/issue`) |
| Passerelle OHTTP | `https://gateway.verifiepourmoi.fr` | conteneur `verifie-ohttp` (Cloudflare privacy-gateway-server-go), 127.0.0.1:8087 |

- Pour Apple : configuration de la passerelle `…/ohttp-keys`, ressource de la passerelle `…/gateway`.
- Passerelle : graine secrète dans `/opt/verifie-ohttp/gateway.env` (chmod 600, hors dépôt) ; cible autorisée : `pir.verifiepourmoi.fr` seulement.
- Certificats Let's Encrypt (renouvellement automatique), HTTP/2 vérifié, aucun journal d'accès sur ces trois sites.
- Jeu de données régénéré avec l'identité de test Apple (+14085551212, « Johnny Appleseed ») : `/opt/verifie-pir/rebuild-identity.sh`
  construit dans `prod-new/` sans toucher au service ; sauvegarde de l'ancien jeu dans `prod-backup-miniuser/`.
- `NSPIRConfiguration` déclaré dans `VerifierLookup/Info.plist` ; URLs identiques dans `VerifierLookup.swift`.

Reste à faire : jeton Bearer de validation, émission du jeton par appareil (`userTierToken`), clé de l'émetteur
Privacy Pass persistante (régénérée à chaque redémarrage du service), estimations de trafic, test de bout en bout sur
iPhone (installation depuis Xcode : pas de relais Apple, chemins autorisés), puis formulaire CloudKit Console.

## Test de bout en bout réussi (2026-12-24) : leçons

Un appel du +33 772297700 (numéro de test, absent des contacts) affiche « Test Vérifie pour moi » sur un iPhone installé depuis Xcode (sans relais Apple). Pièges rencontrés, dans l'ordre :

1. **nginx : `open() /var/lib/nginx/body/... failed (13: Permission denied)` → 500.** Le dossier tampon appartenait à `nobody` alors que les processus tournent sous `www-data`. Seules les grosses requêtes (clé d'évaluation `/key`, requêtes `.identity` ≈ 700 Ko) dépassent le tampon mémoire : les petites passaient, ce qui masquait la panne. Correctif : `chown www-data:root /var/lib/nginx/body`. Garder `client_max_body_size 10m` sur les sous-domaines pir ET issuer.
2. **iOS 27.3 exige un nombre de fragments égal à une puissance de deux (≤ 65 536).** `nombre de fragments = floor(entrées / entryCountPerShard)` : choisir `entryCountPerShard` pour tomber exactement sur 16 (62 500 pour ~1 M d'entrées de test).
3. **L'identifiant de configuration (`configID`) est `sha256(config PIR)`** : nombre de fragments + paramètres de chiffrement. Il ne dépend PAS du contenu de la base. Changer le contenu sans changer ces paramètres ne casse rien ; changer le nombre de fragments donne un nouvel identifiant.
4. **L'iPhone met la configuration en cache et ne la redemande pas après un `410 Gone`** (ni avec « Actualiser », ni en désactivant l'extension, ni avec une autre URL de service). Il ne contacte `/config` que lorsque son cache expire. Conséquence : **ne jamais changer le nombre de fragments ni les paramètres d'une base en service** ; remplacer le contenu à paramètres constants. Pour les essais, remettre le serveur dans l'état que l'iPhone connaît plutôt que d'attendre.
5. Chaque « Actualiser » = 20 émissions de jetons (`/issue`) et aucun `/config`. Le jeu `.block` répond encore 410 avec l'identifiant mis en cache avant la reconstruction de 08:48 (non résolu ; le libellé `.identity` fonctionne).
6. Le journal iPhone utile : Console.app, filtre `ciphermld` (erreurs `requestData(byKeywords:…)` et `Failed to query`).

### État provisoire du test (à défaire)
- Adresses de l'extension : définitives (service `pir.`, émetteur `issuer.`), remises après le test réussi.
- Numéro de test +33 772297700 dans `extra-test-numbers.txt` côté serveur.
- Extension intégrée à l'app uniquement dans le build de test (non publiée avant l'accord d'Apple).

## Jeton utilisateur : essai (Debug) et production (2026-12-24)

**Encodage** : l'extension fournit `userTierToken: Data` ; iOS envoie `Authorization: Bearer <base64(Data)>`
(l'exemple Apple utilise `Data(base64Encoded: "BBBB")`). On stocke donc le jeton en base64 de son `Data` : la chaîne
stockée est exactement celle que le serveur doit avoir dans `tokens` (`service-config.json`). Le jeton d'essai
« 48 caractères hex » devient `base64(utf8(hex))` ; c'est la 2ᵉ entrée de `tokens` côté serveur.

**Essai (Debug uniquement)** : `Config/LiveLookup.local.xcconfig` (ignoré par git, modèle :
`Config/LiveLookup.local.example.xcconfig`) définit `LIVE_LOOKUP_DEV_TOKEN`. Le projet rattache `Config/Debug.xcconfig`
à la configuration Debug seulement ; `Config/Info-Debug.plist` le recopie dans la clé `LiveLookupDevToken` de l'app.
Absent du code, des journaux, de Info-Release.plist, donc d'un build Release. L'app le dépose dans l'App Group.

**Production** : jeton aléatoire de 32 octets créé au premier lancement (`LiveLookupSharedStore.deviceToken()`), stocké
dans l'App Group, sans lien avec un compte ou un achat. Tant qu'il n'est pas enregistré côté serveur
(`isDeviceTokenRegistered`), un build Release ne propose pas la fonction.

### Contrat d'enregistrement proposé (NON implémenté, aucune URL fixée)
- `POST <à définir>/register` — corps JSON `{ "token": "<base64>", "app_version": "x.y" }`, sur le service PIR ou un
  sous-domaine dédié (à décider). Réponse `204` si enregistré (idempotent), `429` si trop de demandes.
- Contrôle d'abus : App Attest (`DCAppAttestService`) ou limitation par IP ; pas d'identifiant de compte.
- Le serveur ajoute le jeton à sa liste de jetons acceptés (avec expiration) ; l'app passe `isDeviceTokenRegistered`
  à vrai après `204`, ce qui fait apparaître la fonction. Repère dans le code : `TODO(enregistrement)` dans
  `VerifiePourMoi/Engine/LiveLookupAvailability.swift`.
