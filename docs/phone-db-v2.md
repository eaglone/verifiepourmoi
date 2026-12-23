# Base de réputation des numéros — version 2 (rapport)

Branche `feat/phone-db-v2` (worktree `/opt/verifie-phone-db`, partie du commit déployé `8d28ade`). **Rien n'est déployé en production** : le déploiement exige la validation de l'administrateur.

## 1. Sources : ce qui est réellement exploitable (vérifié le 2026-12-23)

| Source | Contenu réel | Licence | Fraîcheur | Verdict |
|---|---|---|---|---|
| **ARCEP** (data.gouv.fr, MAJNUM) | plages attribuées aux opérateurs (pas de numéros signalés) | **Licence Ouverte / Open Licence** (réutilisation commerciale permise par la licence) | mise à jour après chaque collège de l'Arcep ; dernière : 18/12/2026 | **Exploitable — déjà intégrée** (20 491 plages). Sert de référentiel de plages, jamais à qualifier un numéro |
| **Oros42/phone-blacklist** | ~22 numéros individuels (dont codes courts 3922, 3291) | **Unlicense** (domaine public) | dernier commit **2015-04-07** | Légalement exploitable mais **sans valeur** : 11 ans, quelques dizaines d'entrées, numéros probablement réattribués. **Non importé** |
| **danroc/begone-fr** | listes de plages (VoIP, démarchage) générées pour l'app Begone | **aucun fichier de licence** (tous droits réservés par défaut) | actif (poussé le 2026-12-21) | **Non importable** sans autorisation écrite de l'auteur. Provenance des données non documentée. Les plages de démarchage sont de toute façon dérivables de l'ARCEP |
| **jeromerobert/nophonespam-fr** | plages (`+3316200____ : opérateur`) pour l'app NoPhoneSpam | **aucun fichier de licence** | dernier commit 2024-12-09 | **Non importable** sans autorisation. L'auteur indique construire ses plages depuis le site de l'ARCEP : donnée de base déjà couverte par notre import ARCEP |
| **33700.fr** (AF2M) | **aucun jeu de données ni API publics** ; les signalements sont transmis aux opérateurs | mentions légales : reproduction des données interdite sans autorisation de l'éditeur (usage privé excepté) | — | **Inexploitable** sans accord de l'AF2M |
| Tellows | — | — | — | **Exclu** (consigne). Aucun lien ni code ne l'utilise ; non vérifiable pour les listes tierces dont la provenance n'est pas documentée |

**Conclusion honnête** : aucune des sources demandées ne fournit aujourd'hui de numéros individuels signalés à la fois récents, documentés et réutilisables commercialement. Les numéros individuels proviendront donc des **signalements communautaires modérés** (app iOS) et d'éventuels **partenaires sous contrat**. Pistes : écrire à danroc et jeromerobert (licence, par ex. MIT/CC0, et provenance) ; contacter l'AF2M (33700) pour un accord de données.

Plages de démarchage : table `telemarketing_prefixes` (12 préfixes : 0162, 0163, 0270, 0271, 0377, 0378, 0424, 0425, 0568, 0569, 0948, 0949 — décision Arcep 2022-1583, en vigueur au 01/01/2023). **Liste relevée sur la page de communiqué de l'Arcep et recoupée par une recherche ; à revalider contre le PDF de la décision** (le texte intégral n'a pas pu être lu). Les plages restent une information réglementaire, séparée des numéros signalés : elles ne créent jamais de réputation (testé).

## 2. Modifications
- **Migration 008 (additive, répétée sur une copie restaurée des données réelles)** : `confidence_pct`, `independent_sources`, `last_verified_at`, `moderation_status`, `spoofing_suspected`, `dispute_status`, `primary_source`, `primary_source_url` sur `phone_reputation` ; `reliability_pct`, `upstream_group`, `source_url` sur `threat_sources` ; `source_url` sur `phone_external_signals` ; tables `telemarketing_prefixes`, `admin_alerts`, `import_reports`. Champs déjà présents : E.164, catégorie, score, nombre de signalements indépendants, dates 1er/dernier signalement, usurpation (`spoofing_risk`, toujours vrai).
- **Catégories de signalement** : 9 historiques + `phishing`, `automated_call`, `identity_theft`. L'app **ne reçoit jamais** les nouvelles : `toPublishedCategory` les ramène aux 9 publiées (phishing→fraudulent_sms, automated_call→commercial_solicitation, identity_theft→other_suspicious).
- **Algorithme** (`src/reputation/engine.ts`) : gravité par catégorie ; fiabilité de la source ; **un seul signal par groupe de filiation** (sources qui se recopient) ; décroissance exponentielle (demi-vie 30 jours, fenêtre 90) ; concordance des catégories ; contestation et campagne qui abaissent la confiance ; `confidence_pct` distinct du score ; un seul signalement ≤ « reported » ; numéro inconnu = « unknown », confiance 0.
- **Worker (toutes les 6 h)** : rapport d'import persistant (`import_reports`), détection d'anomalies (source en échec, source périmée, rejet > 20 %, synchro manquante > 13 h, pic de signalements), alertes dédoublonnées et auto-résolues au retour à la normale, notification par webhook HTTPS **uniquement si** `ADMIN_ALERT_WEBHOOK_URL` est défini (sans donnée personnelle ; retentée en cas d'échec). Les dernières données valides sont conservées en cas d'échec d'une source (déjà garanti).
- **Administration (jamais exposée par nginx)** : `GET /admin/dashboard.html` (numéros enregistrés, nouveaux signalements 24 h/7 j, à modérer, répartition des niveaux de risque, sources actives, dernière synchro, erreurs d'import, demandes de rectification et de suppression, alertes) ; `/admin/alerts`, `/admin/alerts/:id/acknowledge`, `/admin/import-reports`, `/admin/ranges/telemarketing`.
- **Protection anti-abus** (déjà en place, vérifiée) : pseudonymisation HMAC de l'installation, limites 6/h–20/j par installation, 200/j par numéro, un signalement par installation/numéro/jour, détection de campagne (8 installations/h ou ≥ 5 toutes récentes) qui gèle le statut à « reported », quarantaine, modération humaine.

## 3. Compatibilité iOS
Aucune route ni forme de réponse v1 modifiée : test « non-regression » sur `check/phone` (mêmes clés, catégories publiées uniquement) ; tests de formats des signalements ; les 81 tests existants passent (hors 1 échec d'environnement préexistant : la copie iOS du texte légal est absente de ce serveur).

## 4. Tests
- 14 nouveaux tests (`test/phone-db-v2.test.ts`) : algorithme, gravité, filiation, confiance, catégories, non-régression des formats, persistance, séparation numéros/plages, rapports d'import, alertes, anomalies, webhook, administration, échappement HTML.
- Répétition de migration sur une copie restaurée des données réelles : `sh ops/migration-rehearsal.sh <sauvegarde>` → comptes identiques avant/après, retour arrière (`ops/008_down.sql`) et ré-application OK.
- Restauration réelle : `sh ops/restore-test.sh <sauvegarde>` (base temporaire isolée) → 16 tables, 6 migrations, 20 491 plages restaurées.

## 5. Sauvegarde et restauration (procédure)
1. `sh ops/backup.sh` (dump chiffré AES-256, rotation 7 jours, `/var/backups/verifie-cyberprotection/`).
2. `sh ops/restore-test.sh <fichier>` pour prouver que la sauvegarde se restaure.
3. Déploiement (après validation de l'administrateur) : `git checkout feat/phone-db-v2` (ou fusion), `docker compose up -d --build api worker` ; les migrations s'appliquent au démarrage de l'API.
4. Retour arrière : `psql … < ops/008_down.sql` (refuse de s'exécuter si des signalements utilisent déjà les nouvelles catégories) puis redéployer l'ancienne image ; en dernier recours, restauration de la sauvegarde.

## 6. Limites
- Aucun import de numéros individuels n'a été réalisé : aucune source demandée n'est exploitable (voir §1). La base se remplira par signalements et partenaires.
- Après déploiement, les lignes existantes ont `confidence_pct = 0` jusqu'au prochain recalcul (la prochaine synchro recalcule jusqu'à 2 000 numéros).
- Les poids de gravité (0,6–1) et de fiabilité sont des **valeurs initiales non calibrées** sur des données réelles (il n'y en a pas encore).
- `spoofing_suspected` est un indice (signalements « usurpation d'identité »), pas une preuve ; `spoofing_risk` reste toujours vrai.
- `last_verified_at` = dernier recalcul de la réputation (pas une vérification humaine, qui est `moderation_status`).
- Pas d'e-mail d'alerte : webhook uniquement (aucun SMTP configuré).
- Liste des préfixes de démarchage à revalider contre le PDF officiel.
- Le worker en production n'envoie des alertes qu'après déploiement et définition de `ADMIN_ALERT_WEBHOOK_URL`.

## 7. Listes de plages fournies par l'administrateur (Begone et NoPhoneSpam)

Deux fichiers ont été fournis le 2026-12-23 : la liste **Begone** (plist, 147 plages) et la liste **NoPhoneSpam** (page HTML du fichier, 123 plages). Ce sont des **plages de numéros**, pas des numéros signalés : elles sont stockées dans `number_range_flags` (migration 009), séparées des réputations individuelles.

**Contrôle réel contre les 20 491 plages ARCEP de la production (importé en mémoire, rien d'écrit en production) :**
| Liste | Plages lues | Rejetées | Retrouvées dans l'ARCEP | Détail |
|---|---|---|---|---|
| Begone | 147 | 0 | 139 | 12 blocs de démarchage + 135 plages VoIP (OnOff, Ubicentrex) |
| NoPhoneSpam | 123 | 0 | 123 | 109 attributions dans les blocs de démarchage + 14 plages VoIP |
Les 8 plages Begone non retrouvées : 6 blocs de démarchage réservés mais pas encore attribués dans MAJNUM (0163, 0271, 0378, 0425, 0569, 0949) et 2 plages Ubicentrex (+33263020, +3359441) absentes du fichier ARCEP actuel. Aucune plage n'est commune aux deux listes. Les 12 blocs de démarchage de Begone sont **identiques** à la table `telemarketing_prefixes` (recoupement indépendant de la liste de l'ARCEP).

**Règles appliquées :**
- Aucune de ces listes n'a de licence publiée : source créée **désactivée, licence non validée, redistribution interdite** ; chaque plage porte `reuse_status = internal_only`. Rien n'en est publié dans les documents signés ni renvoyé par les endpoints v1.
- Une plage **ne crée aucune réputation et ne modifie aucun score** (testé : même score dans et hors plage). Elle ajoute seulement un contexte (`phone_reputation.range_flag`, `rangeFlags` dans `/admin/numbers/:phone`, compteurs du tableau de bord).
- Une plage VoIP n'est pas une fraude : beaucoup d'usages sont légitimes.
- Les fichiers sources bruts ne sont **pas** commités (tiers, sans licence) ; seul leur SHA-256 est conservé.

**Import après déploiement (non fait en production) :**
```
npm run admin -- import-ranges begone-plist  <fichier> --source begone-fr-lists --url https://github.com/danroc/begone-fr          # simulation
npm run admin -- import-ranges begone-plist  <fichier> --source begone-fr-lists --url https://github.com/danroc/begone-fr --apply
npm run admin -- import-ranges nophonespam   <fichier> --source nophonespam-fr-lists --url https://github.com/jeromerobert/nophonespam-fr --apply
```
Contrôle préalable sans écriture : `npx tsx ops/range-coverage.mts arcep.psv begone:<fichier> nps:<fichier>`.

**À faire de votre côté :** demander une licence aux auteurs (danroc, jeromerobert) avant toute redistribution des plages ou toute utilisation publique ; ces listes ne font que recouper l'ARCEP, que nous exploitons déjà sous Licence Ouverte.

## 8. Diffusion des plages à l'app (décision de l'administrateur du 2026-12-23)

L'administrateur a décidé que les plages doivent alimenter la base servie à l'app. L'app soumise à Apple ne connaît que les formats existants : **aucun endpoint existant n'est modifié** ; les plages sont servies par de NOUVEAUX chemins, utilisables par la prochaine version de l'app :
- `GET /api/v1/phone-ranges/version` et `GET /api/v1/phone-ranges/download` : document signé Ed25519 (`type: "phone-ranges"`, canal `phone_ranges`), ETag/304 comme la réputation des numéros ; 503 tant que rien n'est publié.
- `POST /api/v1/check/range` `{phoneNumber}` → `{rangeIsNotAReport: true, inTelemarketingRange, matches[]}`.

**Ce qui est servi :** les 12 blocs de démarchage (décision Arcep) + les plages des listes tierces **explicitement autorisées** et retrouvées dans les données ARCEP (les 2 plages Ubicentrex absentes de l'ARCEP ne sont jamais servies). Libellés neutres (« Plage réservée au démarchage commercial », « Plage VoIP — opérateur (usage légitime possible) ») : une plage n'est jamais présentée comme une fraude et ne crée aucune réputation.

**Autorisation tracée :** `npm run admin -- authorize-ranges <source> "décision et motif"` (qui, quand, motif en base). Retrait : `revoke-ranges <source>`. Les listes Begone et NoPhoneSpam n'ont pas de licence publiée : la décision engage la responsabilité de l'administrateur ; demander une licence aux auteurs reste recommandé.

**Publication signée (clé privée sur l'hôte, jamais dans un conteneur) :** `sh ops/publish-ranges.sh AAAA.MM.N --dry-run` puis `sh ops/publish-ranges.sh AAAA.MM.N`. Le serveur vérifie la signature avec la clé publique avant d'enregistrer. Retrait d'une version : `DELETE FROM ruleset_versions WHERE channel = 'phone_ranges' AND version = '…'`.

**Migration 010** (additive) : colonnes de décision + canal `phone_ranges`. Retour arrière : `ops/010_down.sql`.
