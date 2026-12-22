# Administration (API + CLI)

Pas de page web : deux interfaces, avec les mêmes opérations (`src/admin/service.ts`, `src/moderation/service.ts`).

## Jeton d'API
L'API d'administration n'existe **que** si `CYBER_ADMIN_TOKEN_SHA256` est défini (SHA-256 hexadécimal du jeton ; le jeton lui-même n'est jamais stocké sur le serveur).

```bash
# Générer un jeton (à garder dans un gestionnaire de mots de passe) et calculer son empreinte, sans l'écrire dans l'historique du shell :
TOKEN=$(openssl rand -hex 32); printf '%s' "$TOKEN" | sha256sum | cut -d' ' -f1   # l'empreinte va dans .env
```
Les 10 échecs d'authentification par IP bloquent les essais pendant 15 minutes (429). Réponses `Cache-Control: no-store`. Un en-tête optionnel `X-Admin-Name` identifie l'opérateur dans l'historique (`moderator:api:<nom>`).

## Isolation réseau (obligatoire)
L'API écoute sur 127.0.0.1:3100 : `/admin/*` n'est donc pas joignable depuis Internet tant qu'aucun proxy ne l'expose. Quand le proxy HTTPS sera ajouté (phase 6), il doit renvoyer 404 pour ce chemin :

```nginx
location /admin { return 404; }
```
Accès administrateur : tunnel SSH (`ssh -L 3100:127.0.0.1:3100 vps`) ou CLI sur le serveur.

## Routes
| Méthode | Chemin | Rôle |
|---|---|---|
| GET | `/admin/dashboard` | comptages réels : numéros par statut, quarantaines, campagnes, signalements, contestations, sources (licence, activation, dernière synchro), erreurs 7 jours, version publiée |
| GET | `/admin/sync-history` | 30 dernières synchronisations |
| GET | `/admin/reports/pending` | file de modération (commentaires visibles ici seulement) |
| POST | `/admin/reports/:id/moderate` | `{decision: accept\|reject\|discard\|approve_comment\|reject_comment, reason?}` |
| GET | `/admin/numbers/:phone` | état + 20 derniers changements (sans identifiant d'installation) |
| POST | `/admin/numbers/:phone/action` | `{action: verify\|unverify\|quarantine\|release\|clear-campaign, category?, note?}` ; `category` (une des 9) et `note` (≤ 500 caractères) ne s'appliquent qu'à `verify` |
| PUT / DELETE | `/admin/numbers/:phone/exception` | exception (`{reason}`) / retrait |
| GET / POST | `/admin/disputes` | liste (`?status=all`) / ouverture `{phoneNumber, privacyRequestId?}` |
| POST | `/admin/disputes/:id/resolve` | `{outcome: accepted\|rejected, note}` |
| GET | `/admin/export/phones.csv` | export CSV des numéros **publiables** (`?includeSuspicious=true` en option) |

## Règles
- **Seule une décision humaine (`verify`) ou une source validée plus ≥ 3 signalements indépendants qualifie un numéro de menace** ; un signalement accepté ne suffit jamais.
- **Contestation** : l'ouverture met aussitôt le numéro en `disputed` (retiré du prochain document publié). `accepted` retire la décision humaine et ajoute une exception ; `rejected` reprend l'évaluation normale.
- **Export CSV** : mêmes règles que le document signé (licence redistribuable, ni quarantaine, ni exception, ni contestation ouverte). Aucun commentaire ni identifiant d'installation. Les cellules sont protégées contre l'exécution de formules par un tableur.
- **Sources Tellows, TelCheck, Call Control** : enregistrées **désactivées**, licence non validée, aucun appel réseau. Elles n'importent rien : il faudra un connecteur réel (format/API confirmés par le fournisseur) et la validation du contrat. TelCheck transmettrait à un tiers les numéros que les utilisateurs vérifient : validation RGPD préalable obligatoire.

## CLI (`npm run admin -- [--by <nom>] <commande>`)
`dashboard`, `sync-history [n]`, `number <+num>`, `pending`, `accept|reject|discard|approve-comment|reject-comment <id> [motif]`, `verify|unverify|quarantine|release|clear-campaign|refresh <+num>`, `except <+num> <motif>`, `unexcept <+num>`, `disputes [all]`, `dispute-open <+num>`, `dispute-resolve <id> accepted|rejected <note>`, `export-csv [--include-suspicious] > fichier.csv`.
Dans le conteneur : `docker compose exec api node dist/moderation/cli.js dashboard`.

## Contenu statique
`GET /api/v1/phone-help` : canaux de signalement (33700, Cybermalveillance, portail officiel) et conseils. Aucune API ni export de numéros n'existe pour ces services ; vérifier les adresses avant chaque version de l'app.

## Décision humaine : catégorie et motif
`verify` accepte une **catégorie** (celle publiée dans l'app, une des 9) et un **motif** interne (la source qui justifie la décision). Le motif est stocké avec le numéro et dans l'historique, visible en administration, **jamais publié** ni renvoyé à l'app ; le nom du modérateur non plus. Sans catégorie, la catégorie publiée est `other_suspicious`. `unverify` efface catégorie et motif.

```bash
docker compose exec -T api node dist/moderation/cli.js --by romain verify +33612345678 --category fake_parcel --note "SMS reçu le 20/12 avec faux lien de colis"
```

## Import d'une liste vérifiée
Une ligne par numéro : `numéro ; catégorie ; motif`. La catégorie et le motif sont obligatoires ; les lignes vides et celles qui commencent par `#` sont ignorées ; 500 lignes au maximum. Numéros acceptés : `06 12 34 56 78`, `+33…`, `0033…`, `+44…`. Refusés avec explication : codes courts (3949…), format invalide, catégorie inconnue, motif manquant, doublon.

```bash
# Simulation : n'enregistre rien, liste les lignes refusées
docker compose exec -T api node dist/moderation/cli.js --by romain import-verified < liste.txt
# Application : enregistre chaque décision humaine à votre nom
docker compose exec -T api node dist/moderation/cli.js --by romain import-verified --apply < liste.txt
```
Un numéro vérifié n'est visible de l'app qu'après une **publication signée** (`publish:phones`, après `--dry-run` et confirmation).

## Plages de démarchage
Les préfixes réservés au démarchage commercial (par exemple 0948 et 0949) ne prouvent pas une fraude : une plage n'est jamais qualifiée de frauduleuse. Seul un numéro précis peut être vérifié, avec son motif.
