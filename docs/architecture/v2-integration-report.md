# Intégration du moteur V2 — rapport (branche `dev/engine-v2-1.1`)

Version de développement : **1.1 (build 1)**. Le build 1.0 soumis à Apple n'est pas touché. **Ne pas soumettre 1.1 à l'App Review** sans décision explicite ; usage : TestFlight uniquement.

> Aucune détection de toutes les arnaques n'est garantie. Le moteur estime un risque à partir d'indices ; il ne prouve ni l'authenticité ni la fraude.

## 1. Fonctionnalités

| Domaine | État |
|---|---|
| Moteur local hors ligne (port Swift du moteur de référence, règles `rules-v2.json` 2.0.0 embarquées) | Fait |
| Indicateurs : texte, URL, numéros de téléphone (E.164), QR codes d'images (Vision), OCR de captures | Fait |
| Rapport : risque, confiance, preuves réellement détectées, sources, fraîcheur des données, limites, conseils | Fait |
| Fusion local / serveur (risque final = max ; désaccord → confiance minimale + facteur `local_remote_disagree`) | Fait, testée sur réponses simulées |
| Échec réseau : résultat local conservé, « vérification à distance indisponible » | Fait |
| Envoi du texte au serveur : consentement explicite, désactivé par défaut | Fait |
| Mises à jour de règles : SHA-256 + Ed25519, schéma strict, compilation des regex, test de temps, dernière version valide conservée | Vérification faite ; **téléchargement non branché** (aucun document signé publié) |
| Analyse sémantique locale (FoundationModels, iOS 26+, appareil compatible) | Fait ; ne peut qu'ajouter un risque borné (≤ 25), sortie contrainte à un type fermé |
| Modes v2 / v1 / Comparer (Shadow, écarts comptés sans contenu) | Fait (Réglages) |
| Plages de numéros (`phone-ranges`, document signé 2026.12.1 : 268 plages) : téléchargement, vérification Ed25519 + SHA-256, stockage, affichage comme contexte (jamais un signalement, sans effet sur le score) | Fait ; vérifié sur le document réel avec la clé de production |
| Extension de partage et extension d'appels | Inchangées (v1) |

API Apple uniquement : Vision, Foundation Models, CryptoKit, Call Directory, Share extension, filtre SMS.

## 2. Tests (automatiques)

- 288 tests, 0 échec.
- Parité avec le moteur de référence : 294 cas communs et 12 cas de comportement identiques.
- Règles signées : mauvaise clé, document altéré, version plus ancienne, champs inconnus, fichier corrompu, motif dangereux.
- Fusion et service : modes, échec distant, fusion, preuve forte de numéro, absence de formulation « sûr ».
- Couche sémantique : ne baisse jamais le risque ; un échec ne change pas le résultat.

## 3. Performance

Mesurée par `V2PerformanceTests` (chargement des règles, latence sur le corpus, longues suites de chiffres, gros texte). **Non mesurés pour l'instant** : mémoire, énergie, OCR sur iPhone, extensions. À faire avec Instruments sur appareil.

## 4. Écarts avec le backend

- **Écart volontaire** : les suites de plus de 40 chiffres sont tronquées avant la correspondance des signaux (`capDigitRuns`). Raison : la règle `job_earnings` (`\d+[ ,.]?\d*…`) est quasi quadratique sous ICU (3,4 s mesurés) alors qu'elle est rapide sous V8. À corriger côté serveur.
- Aucun autre écart sur les 306 cas rejoués.
- Le point d’accès `/api/v2/analyze` n'est pas déployé en production : la fusion n'a pas été testée contre le vrai serveur.

## 5. Limites et points ouverts

1. Évaluation indépendante du moteur V2 : rappel 83,1 %, faux positifs 4 %, 3/7 régressions critiques ; le serveur déconseille l'activation pour les utilisateurs → TestFlight seulement.
2. Corpus synthétique : la parité n'indique pas la précision réelle.
3. Licence des données de domaines : supposée valide (`licenseOk: true`), à confirmer juridiquement.
4. L'archive ne contient aucun document de règles signé : le flux de mise à jour reste à brancher et à tester de bout en bout.
5. La contribution sémantique dépend du modèle Apple : non testée sur appareil.

## 5 bis. État du serveur de production (sondé le 23 décembre 2026, requêtes GET publiques)

| Route | Réponse |
|---|---|
| `api/v1/health` | 200 `ok` |
| `api/v1/statistics` | 200 : 0 domaine vérifié, 0 numéro vérifié, 0 signalement en attente |
| `api/v1/rules/version`, `phone-reputation/version`, `phone-reputation/updates`, `threats/updates` | 503 `rules_unavailable` (aucun jeu signé publié) |
| `api/v1/reports/phone` (POST, corps vide) | 400 `invalid_request` : la route existe |
| `api/v2/analyze` | 404 : le moteur V2 n'est pas déployé côté serveur |
| `v1/rules/manifest` (utilisée par `RulesUpdater`) | 404 : la mise à jour des règles d'organisations échoue, l'app garde ses règles embarquées |

Mise à jour : un jeu `phone-ranges` 2026.12.1 a ensuite été publié (268 plages : 12 blocs ARCEP, 109 attributions, 147 plages VoIP, valable jusqu'au 22 janvier 2027). Le document contient aussi un type `telemarketing_allocation`, absent de la description initiale : le décodeur de l'app l'accepte. En build Debug, la clé de développement ne vérifie pas ce document (signé avec la clé de production) : la synchronisation n'est donc effective qu'en Release/TestFlight.

Conséquences :
- Aucune base de numéros n'est téléchargeable : l'identification d'un numéro repose sur les règles locales (formats, plages ARCEP) et sur les signalements faits par l'utilisateur.
- Le serveur déployé est plus récent que `Server/CyberProtection` (routes `phone-reputation/*` et `reports/phone` absentes de ce dépôt) : synchroniser le dépôt avec la version déployée.
- Il faut publier un premier jeu signé (`npm run publish -- <version>`, clé Ed25519 hors dépôt) avant tout test de bout en bout de la mise à jour des numéros et des règles V2.

## 6. Tests à faire sur iPhone réel

Appareil compatible Apple Intelligence **et** un appareil sans (la fonction doit rester absente sans erreur).

- [ ] App : message, lien, capture avec texte, capture avec QR seul, capture avec QR + texte.
- [ ] Réglages : modes v2 / v1 / Comparer ; consentement serveur désactivé par défaut.
- [ ] Mode avion : résultat local affiché, mention « vérification à distance indisponible » si le consentement est actif.
- [ ] Filtre SMS : activation et filtrage.
- [ ] Identification d'appels : activation, numéro signalé identifié.
- [ ] Safari / menu de partage : l'extension s'ouvre et affiche son résultat (v1).
- [ ] Texte très long, grands chiffres, Dynamic Type maximal, VoiceOver sur le rapport.
- [ ] Instruments : Time Profiler, Allocations, Energy sur une analyse avec capture.

## 7. Préparation TestFlight

1. Branche `dev/engine-v2-1.1`, version 1.1 (1) dans les 4 cibles.
2. Product › Archive (schéma Release), puis Distribute › TestFlight (App Store Connect, compte de l'équipe).
3. Renseigner les notes de test : « Moteur V2 en évaluation, aucune garantie de détection. »
4. Ne pas associer ce build à une soumission App Review.
