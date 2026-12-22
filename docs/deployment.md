# Configuration de déploiement à approuver

Ce dossier n'a pas été déployé. Aucun service existant du VPS n'est modifié par sa préparation.

1. Le conteneur utilise Node 22. Vérification du 21 décembre 2026 : le shell SSH `root` affiche encore `/usr/bin/node` en 20.20.2, alors que Docker 29.10.2 et Compose 5.8.1 sont présents. Ce décalage n'empêche pas le conteneur Node 22 de fonctionner ; aucun paquet système ne sera modifié.
2. Utiliser un fichier `.env` **propre à cette nouvelle pile** avec `CYBER_DB_PASSWORD` et `CYBER_REPORT_HMAC_KEY` (64 caractères hexadécimaux aléatoires), permissions limitées. La vérification du 21 décembre 2026 confirme un `.env` dans `/var/www/verifie-pour-moi-server`, mais aucun dans `/var/www/verifie-cyberprotection`. Ne pas recopier le fichier existant ni afficher ses secrets. Aucun secret dans Git.
3. Le port local 3100 était libre à la vérification du 21 décembre 2026. Le port 3000 existant reste inchangé.
4. Configurer un hôte HTTPS distinct dans le proxy existant, avec TLS valide et en-têtes `X-Forwarded-Proto: https` et `X-Forwarded-For` réécrits par le proxy. Le proxy ne doit pas journaliser les corps, URL complètes ou IP des requêtes sensibles.
5. Vérifier le volume PostgreSQL dédié, la sauvegarde chiffrée, les tests de restauration et la rétention des rapports avant activation.
6. Vérifier la clé publique Ed25519 de production à intégrer dans l'app, puis conserver la clé privée dans un emplacement séparé et protégé pour les publications manuelles. Aucun jeu de règles ne sera publié automatiquement.
7. Exécuter `docker compose config`, puis seulement après accord `docker compose up -d --build` et les tests de santé via HTTPS.

Le conteneur API applique les migrations avant de démarrer. Les règles signées ne sont pas publiées automatiquement : sans version valide, les endpoints de téléchargement répondent 503. Le retour arrière consiste à arrêter seulement cette pile Compose et restaurer son volume PostgreSQL dédié si nécessaire ; les autres services ne sont pas concernés.

## Publication de la réputation des numéros

`npm run publish:phones -- --dry-run` (sans clé) puis, hors conteneur, `RULES_PRIVATE_KEY_PATH=... npm run publish:phones -- AAAA.MM.N`. Voir docs/api.md et docs/ios-integration.md.
