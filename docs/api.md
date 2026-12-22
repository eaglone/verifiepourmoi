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

## Signalement de numéros depuis l'app (`/reports/phone`)

`POST /api/v1/reports/phone` — corps strict (tout autre champ est refusé, il n'existe aucun champ « nom du titulaire ») :

| Champ | Règle |
| --- | --- |
| `phoneNumber` | E.164, ex. `+33612345678` (l'app normalise avant l'envoi). |
| `category` | `commercial_solicitation`, `fake_bank_advisor`, `fake_parcel`, `fake_tech_support`, `government_impersonation`, `investment_scam`, `silent_call`, `fraudulent_sms`, `other_suspicious`. |
| `approximateDate` | `AAAA-MM-JJ`, pas dans le futur, pas plus de 90 jours dans le passé. |
| `comment` | Facultatif, 500 caractères max. Nettoyé, **jamais publié avant modération**, effacé s'il est refusé et au bout de 90 jours. |
| `consent` | Obligatoirement `true`. |
| `installationId` | Identifiant aléatoire généré par l'app (16 à 64 caractères `A-Za-z0-9-`), ni IDFV ni identifiant publicitaire. Le serveur ne garde que son empreinte HMAC. |

Réponses : `202 { status: "pending_verification", id, trackingToken }` (le jeton n'est montré qu'une fois) ; `202 { status: "already_received" }` si la même installation a déjà signalé ce numéro aujourd'hui (UTC) ; `400` (`invalid_request`, `invalid_date`) ; `429 rate_limited`. Un numéro légitime connu donne la même réponse `202` que les autres : le signalement est écarté sans que l'on révèle la liste d'exceptions.

`GET /api/v1/reports/{id}/status` avec `Authorization: Bearer <trackingToken>` : `status` parmi `pending_verification`, `accepted`, `closed` (rejeté ou écarté, sans motif) et `receivedAt`. `404` identique si l'identifiant ou le jeton est faux.

Limites persistantes en base : 6 signalements par heure et 20 par jour et par installation, 200 par jour et par numéro, en plus du limiteur par adresse réseau (10 opérations sensibles par minute).

Un signalement, seul ou répété par la même installation, ne qualifie jamais un numéro de menace : le moteur (`src/reputation/engine.ts`) le classe au plus `reported`. `suspicious` demande au moins 3 installations distinctes et cohérentes ; `verified_threat` demande une décision humaine (`npm run admin -- verify +33…`) ou une source externe validée plus au moins 3 signalements indépendants. Une rafale de nouvelles installations (au moins 8 en une heure, ou au moins 5 installations toutes créées dans les 24 h) marque un numéro `campaign_suspected` et gèle sa promotion jusqu'à décision d'un modérateur. Ces signalements n'apparaissent pas encore dans le document signé : cette étape vient avec les endpoints `phone-reputation/*`.

Modération en ligne de commande : `npm run admin -- pending | accept|reject|discard|approve-comment|reject-comment <id> | verify|unverify|quarantine|release|clear-campaign <+numéro> | except <+numéro> <motif> | unexcept <+numéro>`. Chaque décision est tracée dans `phone_report_moderation` et `phone_reputation_history`.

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

## Limites opérationnelles

Le filtre anti-abus en mémoire limite 120 consultations ou 10 opérations sensibles par minute et par adresse réseau dérivée en HMAC. Ses compteurs sont réinitialisés au redémarrage du processus ; avant plusieurs réplicas, il faudra un stockage partagé persistant. La déduplication quotidienne des signalements utilise une clé HMAC stable propre à cette pile. Les signalements restent en attente et n'alimentent pas automatiquement les réputations.

## Droits des personnes et expiration

Les demandes sont traitées hors API (voir `docs/legal/PROCEDURE_DROITS_RGPD.md`, outil `npm run privacy`). L'expiration automatique (signalements, jetons, indicateurs, demandes closes) s'exécute au démarrage puis toutes les 6 heures, ou via `npm run purge` (`src/retention/policy.ts`, durées proposées dans `docs/legal/POLITIQUE_CONSERVATION.md`). La migration `002_privacy_and_retention.sql` crée `privacy_requests`.

## Réputation des numéros signés (`/phone-reputation/*`)

Canal distinct de `/rules/*` (qui reste inchangé pour l'app actuelle). Seuls les numéros `verified_threat` (décision humaine, ou source validée + ≥ 3 signalements indépendants), non contestés, non en quarantaine, et dont la source autorise la redistribution, sont publiés. `--include-suspicious` est une option explicite de publication.

- `GET /api/v1/phone-reputation/version` : version, `entryCount`, `expiresAt`, `deltaBases`, ETag (304 géré). 503 tant que rien n'est publié.
- `GET /api/v1/phone-reputation/download` : document complet signé.
- `GET /api/v1/phone-reputation/updates?since=AAAA.MM.N` : `up_to_date`, ou `update_available` avec `mode: "delta"` (si `since` est une base connue) ou `mode: "full"`.

Publication (manuelle, la clé privée n'entre jamais dans un conteneur) : `RULES_PRIVATE_KEY_PATH=/chemin/cle.pem npm run publish:phones -- 2026.12.1 [--include-suspicious] [--valid-days=30]  (ou --dry-run, sans clé)`.

`/check/phone` : `status: "malicious"` uniquement pour un numéro vérifié ; sinon `unknown` avec `reputationStatus` (`unknown|suspicious|verified_threat|disputed`), `numberCategory` (ARCEP) et `warning: "caller_id_can_be_spoofed"`.
