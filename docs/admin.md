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
| POST | `/admin/numbers/:phone/action` | `{action: verify\|unverify\|quarantine\|release\|clear-campaign}` |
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
