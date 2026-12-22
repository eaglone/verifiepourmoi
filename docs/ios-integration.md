# Intégration iOS (Xcode) — réputation des numéros

## Principes
- Un numéro absent du document n'est **pas** « sûr » : afficher « inconnu », jamais « fiable ».
- Un numéro `suspicious`/`reported` ne bloque rien automatiquement. Seul `verified_threat` peut déclencher un avertissement fort ; le blocage reste un choix de l'utilisateur.
- L'identifiant d'appel peut être usurpé : afficher l'avertissement `caller_id_can_be_spoofed`.
- Ne jamais envoyer de nom, contact, historique d'appels ou conversation.

## Document signé
Réponse : `{ version, checksum, signature, payload }`.
1. Calculer le JSON canonique de `payload` (clés triées récursivement, sans espaces — voir `canonicalJSON` dans `src/rules/publish.ts`).
2. Vérifier `sha256(canonique) == checksum`.
3. Vérifier la signature Ed25519 (base64) avec la **clé publique embarquée dans l'app**. Rejeter sinon et conserver l'ancienne base.
4. Rejeter si `payload.expiresAt` (secondes Unix) est dépassé : ne plus afficher de réputation périmée, mais ne pas supprimer l'historique local.

### Clé publique Ed25519 (paire créée le 2026-12-21, correspondance privée/publique vérifiée)

```
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAHWlco8FvPYIJ8ch6NbPzJGvka2hgJw4SJy3VXslauSU=
-----END PUBLIC KEY-----
```
- Forme brute (32 octets, base64) pour CryptoKit : `HWlco8FvPYIJ8ch6NbPzJGvka2hgJw4SJy3VXslauSU=`
- Empreinte SHA-256 du SPKI DER : `8083fceaa7f87b234e585cb515d2eff8e8f2d215aa74c1a26878887f8fd5da7f`

À confirmer : si l'app embarque déjà une autre clé publique, choisir laquelle fait foi avant la première publication.

## Mises à jour
`GET /phone-reputation/updates?since=<version locale>` :
- `up_to_date` : rien à faire.
- `mode: "full"` : remplacer toute la base après vérification.
- `mode: "delta"` : vérifier la signature du delta, vérifier `baseVersion == version locale`, supprimer `removed`, puis appliquer `added` et `updated` (remplacement par numéro). Le résultat doit avoir `resultCount` entrées et le même `resultPhonesChecksum` (sha256 du JSON canonique de la liste triée). En cas d'écart : télécharger le document complet.

Ordre de tri (CallKit exige un ordre croissant) : longueur du numéro puis ordre lexicographique, ce qui équivaut à l'ordre numérique en E.164.

## Hors ligne
La base locale reste utilisable jusqu'à `expiresAt` (30 jours par défaut). Les contrôles en ligne (`POST /check/phone`) ne sont qu'un complément.

## Signalement
`POST /api/v1/reports/phone` avec `installationId` (identifiant aléatoire (16–64 caractères `[A-Za-z0-9-]`, ex. UUID) généré à l'installation, stocké dans le Keychain, jamais lié à l'identité), `phoneNumber`, `category` (9 catégories), `approximateDate` (AAAA-MM-JJ, ≤ 90 jours dans le passé), `consent: true` obligatoire, commentaire optionnel (≤ 500 car., modéré avant toute publication). Réponse 202 avec `id` et `trackingToken` (affiché une seule fois). Suivi : `GET /reports/{id}/status` avec `Authorization: Bearer <trackingToken>` → `pending_verification | accepted | closed`. Un signalement seul ne qualifie jamais un numéro.
Limites : 6/h et 20/jour par installation ; 429 → réessayer plus tard.

## Chemins exacts (production)
Base : `https://verifie.drone-ops-mission.fr`. **Tous les chemins commencent par `/api/v1/`** (pas `/v1/`).

| Usage | Méthode et chemin |
|---|---|
| Version publiée | `GET /api/v1/phone-reputation/version` → `{apiVersion, version, checksum, publishedAt, expiresAt, entryCount, deltaBases[]}` |
| Base complète | `GET /api/v1/phone-reputation/download` → `{apiVersion, version, checksum, signature, payload, publishedAt}` |
| Mise à jour | `GET /api/v1/phone-reputation/updates?since=AAAA.MM.N` → `{status:"up_to_date", version}` ou `{status:"update_available", mode:"delta"\|"full", version, baseVersion?, checksum, signature, payload, publishedAt}` |
| Vérifier un numéro | `POST /api/v1/check/phone` `{phoneNumber}` |
| Signaler | `POST /api/v1/reports/phone` |
| Suivi | `GET /api/v1/reports/{id}/status` (Bearer `trackingToken`) |
| Aide statique | `GET /api/v1/phone-help` |

Erreurs : `503 {error:"rules_unavailable"}` tant que rien n'est publié (ne pas l'afficher à l'utilisateur) ; `429 {error:"rate_limited"}` ; `400 {error:"invalid_request"}` ; `304` avec `If-None-Match: "<checksum>"` (guillemets inclus).

Les 9 catégories (identifiants exacts) : `commercial_solicitation`, `fake_bank_advisor`, `fake_parcel`, `fake_tech_support`, `government_impersonation`, `investment_scam`, `silent_call`, `fraudulent_sms`, `other_suspicious`.

## Format du payload
- Complet : `{type:"phone-reputation", kind:"full", version, generatedAt, expiresAt, phones:[{phoneNumber, status, category, confidence, lastSeenAt}]}`. `generatedAt` et `expiresAt` sont des **entiers en secondes Unix**. `status` ∈ `verified_threat` | `suspicious`. `confidence` : entier 0–100. `lastSeenAt` : chaîne ISO 8601 avec millisecondes et `Z`.
- Delta : `{type, kind:"delta", version, baseVersion, generatedAt, expiresAt, added:[…], updated:[…], removed:["+33…"], resultCount, resultPhonesChecksum}`.
- **JSON canonique** : clés triées (ordre des unités de code UTF-16), aucun espace, entiers sans décimale ni exposant, chaînes comme `JSON.stringify` (seuls `"`, `\` et les caractères de contrôle sont échappés, le reste reste en UTF-8 brut), les tableaux gardent leur ordre. Aucun nombre à virgule n'est utilisé dans les payloads.
- **Le client doit re-sérialiser `payload` en JSON canonique** : l'ordre des clés dans la réponse HTTP n'est pas garanti (la base les réordonne), donc ne jamais hacher ni vérifier les octets bruts reçus. Décoder le JSON, puis produire la forme ci-dessus. Les nombres du payload sont tous des entiers sûrs : les décoder en `Int`/`Int64`, jamais en `Double`.

## Vecteur de test
`docs/test-vectors/phone-reputation.json` : clé de **test** (jetable, jamais celle de production), numéros fictifs, réponses exactes du serveur (`fullV1`, `fullV2`, `deltaV1toV2`) et chaîne canonique signée de chacune. Vérifié indépendamment : checksum, signature et reconstruction du delta.
