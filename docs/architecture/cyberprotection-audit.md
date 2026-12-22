# Audit initial — cyberprotection

Date : 2026-12-21. Portée : app iOS locale et dépôt `/var/www/verifie-pour-moi-server` du VPS, en lecture seule pour l'audit.

## Existant confirmé

- L'app possède un moteur déterministe local (`RiskEngine`, `LocalRiskAnalysisService`), l'OCR, SwiftData et une interface SwiftUI. L'analyse locale reste disponible sans réseau.
- La vérification en ligne est désactivée par défaut. Quand elle est activée, l'app envoie uniquement un préfixe de quatre caractères du SHA-256 d'un domaine enregistrable. Le cache de réponses est en mémoire, avec TTL de 15 minutes et pause après échec.
- Les listes d'organismes distantes sont vérifiées par signature Ed25519 et empreinte du manifeste avant emploi. Les règles de score restent embarquées. Le serveur ne reçoit pas les textes des messages.
- Le serveur actuel est Fastify + SQLite, avec routes `/v1`, limitation de débit et journalisation réduite. Un catalogue de six scénarios fictifs est présent sous `/v1/scams/catalog`.
- Les tests iOS existants couvrent le moteur, l'OCR, la réputation et les signatures. Leur base de référence était de 147 tests réussis lors de la reprise du projet ; une nouvelle exécution est requise après chaque phase.

## Écarts et contraintes

- Aucune des extensions iOS demandées n'est présente. Aucun App Group n'est configuré.
- Pas de cache persistant de menaces signé, ni de synchronisation incrémentale, ni des services Swift `RemoteRiskAnalysisService`, `ThreatIntelligenceService`, `ThreatCacheService`, `RulesetUpdateService` et `ReportService`.
- Pas d'API `/api/v1` ni de PostgreSQL dédié. La base SQLite existante et son contrat `/v1` doivent rester indépendants pendant la migration.
- Le dépôt serveur n'a actuellement ni `.env` ni fichiers de règles signées. Docker n'est pas installé sur ce VPS au moment de l'audit. Le port 3000 est déjà occupé par un autre processus. Aucun déploiement ne doit être tenté avant présentation de la configuration et accord.
- Le VPS exécute Node 20.20.2 alors que le dépôt serveur actuel exige Node 22. Le nouveau service devra utiliser une image Docker figée et indépendante du Node hôte.
- `ServerConfig` contient volontairement une erreur de compilation Release tant qu'une URL HTTPS de production n'est pas renseignée. Ne pas contourner cette garde avec une URL provisoire.
- Le répertoire Git local et le dépôt serveur contiennent de nombreuses modifications non suivies. Préserver ces fichiers et limiter les changements aux nouveaux composants.

## Décisions d'architecture

1. Créer un service cyberprotection isolé : API Fastify versionnée, PostgreSQL dédié, volume et réseau Docker propres, port hôte lié à `127.0.0.1` et proxy HTTPS séparé. Ne toucher ni aux bases ni aux conteneurs existants.
2. Garder l'analyse locale comme première étape. Les réponses réseau ajoutent des indices ; `unknown` ne devient jamais `safe`. Le texte privé n'est transmis que par une action explicite après aperçu et consentement.
3. Publier les bases de réputation sous forme de versions signées Ed25519. L'app vérifie signature, empreinte, version et taille avant une substitution atomique de son cache local. Une erreur laisse la dernière version validée en place.
4. Les domaines, numéros et signalements ont des statuts distincts (`candidate`, `verified`, `rejected`, `expired`). Un signalement isolé ne publie ni blocage ni verdict confirmé.
5. Préparer les connecteurs de renseignement sous une interface commune ; n'activer une source qu'après vérification de sa licence et de ses limites. Ne jamais visiter les URL suspectes pendant l'import.

## Sources externes à valider avant activation

- [URLhaus](https://urlhaus.abuse.ch/feeds/) précise que certains flux ne conviennent pas comme listes de blocage ; choisir l'API ou le jeu de données adapté et vérifier les conditions d'usage.
- [ThreatFox](https://threatfox.abuse.ch/faq) annonce un accès gratuit soumis au fair use, avec conditions particulières pour certains usages commerciaux.
- [PhishTank](https://phishtank.org/developer_info.php) documente ses téléchargements et la clé d'application pour les récupérations automatiques ; [ses conditions](https://phishtank.org/terms.php) restent à examiner avant redistribution.
- [OpenPhish](https://www.openphish.com/phishing_feeds.html) propose un flux communautaire limité, soumis à [ses conditions](https://www.openphish.com/terms.html). Ne pas l'activer sans confirmer que l'usage prévu est permis.

## Ordre de livraison

- Phase 1 : service et schéma PostgreSQL isolés, API et contrat de synchronisation signée, cache local iOS, tests hors ligne et d'échec.
- Phase 2 : partage iOS et filtre Messages, avec vérification sur un vrai iPhone.
- Phase 3 : Call Directory et Safari, avec activation volontaire et listes d'exceptions.
- Phase 4 : signalements modérés, administration forte et IA optionnelle.
- Phase 5 : cercle de confiance consensuel et dossier App Store.

Chaque phase a son propre plan et son résultat de compilation et de tests. Le déploiement du serveur reste un jalon distinct soumis à l'accord demandé par l'utilisateur.

## État après préparation de la phase 1

Le nouveau service local `Server/CyberProtection` contient le schéma PostgreSQL, les neuf routes `/api/v1`, la publication signée et les tests. L'app contient un cache de menaces signé, revérifié à chaque chargement, et conserve le moteur local comme repli. Aucun de ces éléments n'a été déployé.

Vérification SSH non intrusive du 21 décembre 2026 : Docker et Compose sont désormais disponibles, le port 3100 est libre, un `.env` existe dans le serveur historique, mais pas dans la nouvelle pile. Le shell `root` utilise toujours `/usr/bin/node` 20.20.2 malgré l'indication de mise à jour vers Node 22 ; le conteneur du nouveau service utilise Node 22 et ne dépend pas du Node hôte. Ces constats remplacent les observations d'environnement de l'audit initial ci-dessus.
