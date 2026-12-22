# Cyberprotection — service préparé, non déployé

API REST indépendante du serveur `/v1` existant, compatible Node 22. PostgreSQL possède son propre volume et n'expose aucun port hôte. L'API écoute seulement sur `127.0.0.1:3100` côté VPS ; un proxy HTTPS reste nécessaire avant tout usage externe.

## Endpoints

| Route | Entrée | Comportement |
| --- | --- | --- |
| `GET /api/v1/health` | — | Vérifie la connexion à la base. |
| `GET /api/v1/rules/version` | — | Version, empreinte et date du dernier jeu signé publié ; 503 si absent. |
| `GET /api/v1/rules/download` | — | Charge le document signé ; 503 si absent. |
| `GET /api/v1/threats/updates` | `since` facultatif | Indique si une version signée est plus récente ; renvoie le document complet, sans delta pour l'instant. |
| `POST /api/v1/check/domain` | `{ "domain": "example.invalid" }` | Réputation d'un domaine, `unknown` par défaut. |
| `POST /api/v1/check/phone` | `{ "phoneNumber": "+33612345678" }` | Réputation d'un numéro E.164 vérifié, avec avertissement sur l'usurpation. |
| `POST /api/v1/check/message` | `{ "text": "…", "consent": true }` | Point d'extension optionnel ; renvoie `unknown` tant que l'analyse serveur n'est pas activée. Le texte n'est pas enregistré. |
| `POST /api/v1/reports` | `reportType`, `indicator`, `category` | Enregistre un indicateur candidat pour modération ; pour un message, `indicator` est uniquement un SHA-256 hexadécimal. |
| `GET /api/v1/statistics` | — | Comptages réels des entrées vérifiées et signalements en attente. |

Toutes les réponses incluent `apiVersion: "1"`. Les consultations de réputation renvoient `status`, `confidence`, `threatCategory`, `lastSeenAt` et `source` si communicable. `unknown` ne signifie jamais « sûr ».

Le téléchargement de menaces contient uniquement des indicateurs vérifiés et non expirés : domaines sous forme de SHA-256, numéros E.164 et métadonnées. Le JSON canonique du `payload` est signé par Ed25519 ; l'app contrôle la signature, l'empreinte, la version et l'expiration avant de remplacer son cache. La clé privée ne doit jamais être placée dans l'image Docker, le dépôt ni l'application. La clé publique de production n'est pas encore configurée dans l'app : la synchronisation de production échoue donc fermée.

Contrat détaillé : [docs/api.md](docs/api.md).

## Développement

`npm ci`, `npm test`, `npm run typecheck`, `npm run build`. Après validation humaine d'une version et avec une clé Ed25519 hors du dépôt : `RULES_PRIVATE_KEY_PATH=/chemin/prive/key.pem npm run publish -- 2026.12.1`. Les tests SQL utilisent PGlite ; ils ne remplacent pas un test final sur PostgreSQL dans le conteneur dédié. La migration est transactionnelle et refuse une modification d'un fichier SQL déjà appliqué.

## Déploiement

Voir `docs/deployment.md`. Présenter et approuver la configuration avant de lancer `docker compose` sur le VPS.
