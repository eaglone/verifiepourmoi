# ThreatIntelligenceWorker

Service `worker` de `compose.yaml` (même image que l'API, commande `node dist/worker/main.js`). **Non déployé** tant qu'un `docker compose up -d --build` n'a pas été approuvé.

## Planification

Exécution à **00h00, 06h00, 12h00 et 18h00, heure de Paris** (`Europe/Paris`), changements d'heure compris : l'écart est de 5 h ou 7 h les deux nuits de bascule, les heures murales restent les mêmes (`src/worker/scheduler.ts`, testé sur deux années complètes). Si le conteneur était arrêté lors d'un créneau, le créneau manqué est rattrapé au démarrage. Une exécution en erreur est consignée et n'arrête jamais la boucle.

Exclusion mutuelle : verrou consultatif PostgreSQL sur une connexion dédiée. Deux synchronisations simultanées sont impossibles ; la seconde est tracée (`source_sync_history`, `error_code = 'locked'`). Si le processus meurt, PostgreSQL libère le verrou.

Synchronisation manuelle : `docker compose run --rm worker node dist/worker/main.js --once` (code de sortie 1 si une source échoue). Elle ignore le délai propre à chaque source.

## À chaque exécution

1. Vérification de la disponibilité de chaque source **autorisée** : une source désactivée (`enabled`), non active ou sans licence validée (`license_validated`) n'est jamais interrogée.
2. Respect de la fréquence propre à la source (`refresh_interval_hours`, 24 h pour l'ARCEP, dont le jeu est mis à jour chaque semaine) : pas de téléchargement hors échéance.
3. Requête conditionnelle (`If-None-Match`), puis comparaison de l'empreinte SHA-256 du contenu : un fichier inchangé n'est ni relu ni réécrit.
4. Validation du format (en-tête attendu, longueur, alignement des tranches), normalisation E.164, suppression des doublons, comptage des lignes rejetées par motif.
5. Écriture **dans une seule transaction** ; garde-fou : un fichier tronqué (moins de 1 000 tranches ou moins de 80 % de la base actuelle) est refusé et la dernière base valide est conservée.
6. Recalcul des scores de réputation (décroissance temporelle) et expiration des données obsolètes (`runPhoneRetention`).
7. Rapport : une ligne par source et une ligne globale dans `source_sync_history` (`outcome`, lignes lues / rejetées / écrites, `error_code` sans détail ni secret), et un journal JSON sur la sortie standard.

La préparation de la mise à jour iOS signée n'est **pas** automatique : la clé privée Ed25519 ne doit jamais entrer dans un conteneur. Le champ `iosUpdatePrepared` du rapport vaut toujours `false` ; cette étape est la phase de publication.

## Source ARCEP (`arcep-numbering`)

Jeu « Ressources en numérotation téléphonique » (Licence Ouverte), ressource `[MAJNUM]`, résolue par l'API data.gouv.fr avec repli sur `https://extranet.arcep.fr/uploads/MAJNUM.csv`. Seuls les hôtes `extranet.arcep.fr`, `www.data.gouv.fr` et `static.data.gouv.fr` en HTTPS sont suivis, sans redirection.

Contenu : tranches attribuées aux opérateurs (code opérateur ARCEP, catégorie déduite du plan de numérotation : `geographic`, `mobile`, `non_geographic`, `special_service`). Table `phone_number_ranges`. **Ces données ne contiennent aucune information de fiabilité et ne servent jamais à qualifier un numéro de frauduleux.** `lookupRange()` ne renvoie que la catégorie et l'opérateur.

Lignes rejetées volontairement (mesuré sur le fichier du 18 décembre 2026 : 20 491 tranches acceptées sur 20 784) : numéros courts sans forme E.164 (242), formats de 13 à 14 chiffres (47), préfixes d'outre-mer dont l'indicatif n'est pas établi, `0598` et `0708` (4). Les indicatifs d'outre-mer (+262, +508, +590, +594, +596) sont déduits d'une table explicite recoupée avec la colonne territoire ; toute incohérence est rejetée plutôt que devinée.

## Exploitation

- Accès sortant nécessaire vers `www.data.gouv.fr` et `extranet.arcep.fr`. Le service n'a ni port publié, ni clé de signature, ni `CYBER_REPORT_HMAC_KEY`.
- Le worker démarre après l'API (qui applique les migrations 003 à 005). Si les tables manquent, l'exécution échoue proprement et le créneau suivant réessaie.
- Désactiver une source : `UPDATE threat_sources SET enabled = FALSE WHERE name = 'arcep-numbering'` ; le worker ne la réactive pas.
- Tellows, TelCheck, Call Control : non implémentés dans cette version (licences non validées).
