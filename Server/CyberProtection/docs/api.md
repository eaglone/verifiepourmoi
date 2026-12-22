# API REST v1

Toutes les réponses JSON portent `apiVersion: "1"`. Les requêtes POST acceptent seulement `Content-Type: application/json`. En production, le proxy doit imposer HTTPS ; l'API renvoie 426 si `X-Forwarded-Proto` n'indique pas `https`. Les erreurs ont la forme `{ "apiVersion": "1", "error": "invalid_request" }` et ne recopient pas les données soumises.

| Route | Corps ou paramètre | Réponse utile |
| --- | --- | --- |
| `GET /api/v1/health` | Aucun | `status: "ok"` ou 503 `status: "unavailable"` si PostgreSQL ne répond pas. |
| `GET /api/v1/rules/version` | Aucun | `version`, `checksum`, `publishedAt` ou 503. |
| `GET /api/v1/rules/download` | Aucun | `version`, `checksum`, `signature`, `payload`, `publishedAt` ou 503. |
| `GET /api/v1/threats/updates` | `since=YYYY.MM.N` facultatif | `status: "up_to_date"` ou `"update_available"` avec le document complet signé. Aucun delta pour l'instant. |
| `POST /api/v1/check/domain` | `{ "domain": "example.org" }` | Réputation du domaine exact, sans chemin ni URL. |
| `POST /api/v1/check/phone` | `{ "phoneNumber": "+33612345678" }` | Réputation d'un E.164 ; un numéro affiché peut être usurpé. |
| `POST /api/v1/check/message` | `{ "text": "…", "consent": true }` | `unknown` et `note: "server_message_analysis_unavailable"` pour l'instant ; aucune conservation du texte. |
| `POST /api/v1/reports` | `{ "reportType": "domain", "indicator": "example.org", "category": "phishing" }` | 202 `pending_moderation`. Types : `domain`, `phone`, `message` ; pour `message`, seul un SHA-256 hexadécimal est accepté. Catégories : `phishing`, `fraud`, `malware`, `other`. |
| `POST /api/v1/privacy/requests` | `requestType`, `contactEmail`, `indicatorType`/`indicator` (obligatoires pour `contest_entry`), `message` facultatif | 201 `id`, `statusToken` (affiché une seule fois), `dueAt` (un mois). Ne confirme jamais l'existence de données. |
| `GET /api/v1/privacy/requests/:id` | En-tête `Authorization: Bearer <statusToken>` | `status`, `receivedAt`, `dueAt`, `closedAt` ; 404 identique si identifiant ou jeton incorrect. |
| `GET /api/v1/legal/versions` | Aucun | Versions et dates des documents publiés (cohérence avec l'app). |
| `GET /legal`, `/terms`, `/privacy`, `/privacy-choices`, `/limits`, `/sources`, `/licenses`, `/support` | Aucun | Pages HTML publiques, générées depuis `legal/legal-content.json` (source commune avec l'app). Répondent 503 en production tant que les informations légales sont incomplètes. |
| `GET /api/v1/statistics` | Aucun | `counts.verifiedDomains`, `counts.verifiedPhoneNumbers`, `counts.pendingReports` issus de PostgreSQL. |

## Réputation

Une entrée vérifiée, non expirée et issue d'une source active donne par exemple :

```json
{"apiVersion":"1","status":"malicious","confidence":95,"threatCategory":"phishing","lastSeenAt":"2026-12-21T12:00:00.000Z","source":"manual"}
```

Si aucune information vérifiée n'existe, la réponse est :

```json
{"apiVersion":"1","status":"unknown","confidence":null,"threatCategory":null,"lastSeenAt":null,"source":null}
```

Le statut `unknown` ne veut jamais dire « sûr ». Pour un téléphone connu, `source` reste `null` et `warning: "caller_id_can_be_spoofed"` est ajouté. La confiance est un entier entre 0 et 100, sans signification de probabilité statistique calibrée.

## Document signé

Le `payload` contient `version`, `generatedAt` et `expiresAt` en secondes Unix, `domains` et `phones`. Chaque domaine est représenté par `hash` SHA-256 en minuscules, `threatType`, `confidence`, `lastSeenAt`. Chaque téléphone porte `phoneNumber` au format E.164 et les mêmes métadonnées. Le serveur signe par Ed25519 les octets du JSON canonique du `payload` et publie leur SHA-256 dans `checksum`. L'app reconstruit ces octets, vérifie signature et empreinte, refuse un document expiré ou une version inférieure, puis conserve le document chiffré par la protection de fichiers iOS.

Les listes sont limitées à 5 000 domaines et 5 000 numéros et à 500 000 octets de payload pour tenir sous la limite de réponse iOS. Un dépassement fait échouer la publication ; il n'est pas tronqué silencieusement.

## Ajouter des numéros signalés

Les numéros publiés viennent de la table `threat_phone_numbers` (statut `verified`, non expirés, confiance ≥ 85). Pour en ajouter, préparez un fichier texte, une ligne par numéro vérifié par l'opérateur :

```
# numéro[,catégorie[,pays]]  (« # » commence un commentaire ; le pays est obligatoire hors +33)
06 12 34 56 78
+33 1 62 12 34 56, phishing
+225 07 12 34 56 79, fraud, CI
```

Puis `npm run import-phones -- numeros.txt [--type fraud] [--confidence 90] [--days 90]`, suivi de `npm run publish -- AAAA.MM.N` pour signer la nouvelle version. L'import normalise les formats français, met à jour un numéro déjà présent, signale chaque ligne refusée (numéro invalide, pays manquant, doublon) et avertit au-delà de 5 000 numéros vérifiés. Il ne contient aucune liste : le contenu est de la responsabilité de l'opérateur, qui doit pouvoir justifier la source de chaque numéro.

L'app télécharge ce document (uniquement si « Vérification en ligne » est activée), le vérifie par signature, puis donne les numéros à l'extension d'identification d'appels. Un numéro affiché peut être usurpé : l'absence d'un numéro dans la liste ne prouve rien.

## Limites opérationnelles

Le filtre anti-abus en mémoire limite 120 consultations ou 10 opérations sensibles par minute et par adresse réseau dérivée en HMAC. Ses compteurs sont réinitialisés au redémarrage du processus ; avant plusieurs réplicas, il faudra un stockage partagé persistant. La déduplication quotidienne des signalements utilise une clé HMAC stable propre à cette pile. Les signalements restent en attente et n'alimentent pas automatiquement les réputations.

## Droits des personnes et expiration

Les demandes sont traitées hors API (voir `docs/legal/PROCEDURE_DROITS_RGPD.md`, outil `npm run privacy`). L'expiration automatique (signalements, jetons, indicateurs, demandes closes) s'exécute au démarrage puis toutes les 6 heures, ou via `npm run purge` (`src/retention/policy.ts`, durées proposées dans `docs/legal/POLITIQUE_CONSERVATION.md`). La migration `002_privacy_and_retention.sql` crée `privacy_requests`.
