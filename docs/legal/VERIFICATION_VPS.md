# Vérification du VPS (lecture seule, 2026-12-21)

Méthode : connexion SSH `root` (alias présent dans la configuration locale), commandes de lecture uniquement. Aucun secret lu (seuls les **noms** de variables d'environnement ont été listés), aucun contenu de journal ou de base lu (seulement tailles, dates, noms de tables et nombres de lignes). Rien n'a été modifié sur le serveur. Sondage de ports depuis l'extérieur : connexions TCP simples.

## Faits vérifiés

| Sujet | Constat |
| --- | --- |
| Système | Ubuntu 24.04.5 LTS, machine virtuelle QEMU. Le VPS héberge aussi d'autres projets (drone-ops, sdsa, openalice, crypto-bot) : hors périmètre, mais **mutualisés** avec ce service (mêmes administrateurs, mêmes sauvegardes, même disque). |
| Hébergeur | Enregistrement RIPE de l'adresse : `IONOS SE` (org-name, pays DE), netname `fr-nbz-ionos-cloud-nbz` (pays FR). **L'hébergeur est déduit, non prouvé par un contrat ; le pays du centre de données n'est pas établi** (le pays de l'enregistrement n'est pas la localisation physique). Adresse et téléphone de l'hébergeur : non vérifiés. |
| Proxy HTTPS | nginx actif sur 80/443/9443. **Aucun vhost pour ce service** (seul le site par défaut répond sur le port 80) : aucune page légale n'est donc publiquement accessible aujourd'hui. |
| Journaux nginx (journal global) | Format `privacy` : adresse IP tronquée (dernier octet à 0 ; IPv6 réduite à /48), URI sans paramètres, référent sans paramètres. Rotation quotidienne, 14 archives compressées (environ 15 jours). Les vhosts d'autres projets utilisent le format standard (IP complète) : **ne pas réutiliser ces blocs** pour ce service. |
| Ancien serveur `/var/www/verifie-pour-moi-server` (Fastify + SQLite, liaison 127.0.0.1:3000) | `logger: false`, journaux maison sans IP (méthode, route, code, durée, via `safe-logging.ts`), limiteur et déduplication **en mémoire** avec clé HMAC aléatoire (clé quotidienne pour les signalements), journaux Docker 1 Mo × 2. Routes : `/v1/rules/*`, `/v1/domains/lookup?prefix=`, `/v1/scams/catalog`, `POST /v1/reports` (domaine seul, preuve de travail ; seuls le hachage du domaine, la catégorie et la date sont enregistrés, sans IP). Cela confirme la déclaration « le serveur applicatif n'écrit pas de journal avec l'IP » pour ce serveur. |
| **Autre pile `/var/www/verifie-pour-moi-backend` (non documentée, absente de ce dépôt)** | Créée le 2026-12-21 vers 12:53–13:30 ; 3 conteneurs actifs : backend (port hôte 4500), PostgreSQL 16 (5433), Redis 7 (6380). Les ports sont **publiés sur toutes les interfaces** dans `docker-compose.yml`, Redis sans mot de passe visible dans le compose, utilisateur PostgreSQL générique. Depuis l'extérieur, les ports 4500, 5433 et 6380 sont apparus **fermés ou filtrés** (test de connexion TCP depuis un poste externe), mais cela dépend de la configuration pare-feu/Docker et ne doit pas être considéré comme une protection. Tables : `audit_logs`, `community_reports`, `threat_domains`, `threat_phone_numbers`, `threat_urls`, toutes à 0 ligne. Le contenu prévu de `audit_logs` (IP ? identifiants ?) est **inconnu**. |
| Pile `Server/CyberProtection` (ce dépôt) | Non déployée. Le port 3100 est libre. |
| SSH | `PermitRootLogin yes`, `PasswordAuthentication yes`, authentification par clé activée, 6 clés autorisées. fail2ban et unattended-upgrades installés. |
| Pare-feu | UFW actif, politique d'entrée DROP ; autorisés : 22, 80, 443, 9443. |
| Chiffrement du disque | Aucun volume chiffré visible (partition ext4 simple). Le chiffrement au repos n'est pas assuré au niveau système. |
| Sauvegardes | Des sauvegardes existent pour d'autres projets (cron et timers drone-ops, sdsa). **Aucune sauvegarde configurée pour les services « Vérifie pour moi »** : pas de reprise après incident, mais aussi rien à purger dans des sauvegardes. |
| Journald | Aucun plafond configuré (valeur par défaut), 3,3 Go utilisés. Les sorties de services du VPS peuvent y figurer : **à vérifier** pour ce service avant déploiement. |

## Conséquences sur les documents

- Politique de confidentialité : journaux frontaux décrits avec IP tronquée et conservation de 15 jours au plus ; sauvegardes : aucune. Ces valeurs décrivent la configuration **actuelle du journal global** ; elles restent « non confirmées » tant que le vhost de ce service n'existe pas et n'utilise pas le format `privacy`.
- Hébergeur : `IONOS SE` renseigné comme **hypothèse à confirmer** ; adresse, téléphone et localisation restent à compléter.

## Actions recommandées (non exécutées)

1. Documenter ou supprimer la pile `verifie-pour-moi-backend` ; si conservée, lier les ports à `127.0.0.1`, mettre un mot de passe Redis, des identifiants PostgreSQL forts, et décrire `audit_logs` dans le registre.
2. Créer le vhost HTTPS de ce service avec `access_log … privacy`, sans `$request_uri` complet ni `$args`.
3. SSH : désactiver l'authentification par mot de passe et la connexion root directe ; revoir les 6 clés.
4. Définir une sauvegarde chiffrée pour ce service avec rotation alignée sur POLITIQUE_CONSERVATION.md, ou documenter son absence.
5. Plafonner journald et vérifier ce que les conteneurs y écrivent.
6. Obtenir l'avenant de sous-traitance (art. 28) et la localisation du centre de données auprès de l'hébergeur.

## Modifications appliquées le 2026-12-21 (sur votre demande)

| Changement | Détail | Retour arrière |
| --- | --- | --- |
| SSH par clé uniquement | `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin prohibit-password` (fichier `/etc/ssh/sshd_config.d/00-hardening.conf` et lignes du fichier principal). Aucune connexion par mot de passe dans les journaux. Accès par clé vérifié après rechargement, mot de passe refusé. | Sauvegardes `/root/sshd_config.bak-20261221` et `/root/sshd_config.d.bak-20261221` |
| journald plafonné | `/etc/systemd/journald.conf.d/00-limits.conf` : 1 Go et 1 mois. Les journaux système sont passés de 3,3 Go à 570 Mo (anciennes entrées supprimées, tous projets confondus). | Supprimer le fichier et redémarrer systemd-journald (les entrées supprimées ne reviennent pas) |
| Pile `verifie-pour-moi-backend` | Ports 4500, 5433 et 6380 liés à `127.0.0.1` (conteneurs recréés, volume conservé). Fermés depuis l'extérieur. | `docker-compose.yml.bak-20261221` |
| Déploiement `Server/CyberProtection` | Dossier `/opt/verifie-cyberprotection`, projet Docker `verifie-cyberprotection` (PostgreSQL 17 + API Node 22), API sur `127.0.0.1:3100` uniquement, `.env` généré sur le serveur (droits 600, secrets jamais affichés), journaux Docker limités à 3 × 10 Mo, migrations 001 et 002 appliquées. Contrôles : health OK, HTTPS exigé (426 sans en-tête), demande de droits créée et suivie, purge manuelle OK, pages légales 503 tant que le contenu est incomplet (comportement voulu). | `cd /opt/verifie-cyberprotection && docker compose down -v` |
| Non fait | Aucun vhost nginx ni certificat (aucun domaine fourni) ; aucune sauvegarde ; aucune clé de signature publiée (routes de règles en 503) ; disque non chiffré. | — |

## Compléments du 2026-12-21 (suite)

- **Sauvegarde** de la pile CyberProtection : `ops/backup.sh`, cron quotidien à 03:40, dump compressé et chiffré AES-256 (clé `/root/.verifie-backup.pass`, droits 600), dossier `/var/backups/verifie-cyberprotection` (700), rotation 7 jours, déchiffrement et lecture du schéma testés. Limite : même serveur, donc pas de protection contre la perte du VPS ; **copie hors serveur à décider**.
- **Clé de signature Ed25519 de production** générée dans `/root/.verifie-rules-signing/` (privée en 600, jamais copiée ailleurs). La clé publique est intégrée à la compilation Release de l'app. **À faire : sauvegarder la clé privée hors du VPS, dans un coffre**. Perdue, il faudra publier une nouvelle version de l'app. Aucune version de règles n'est encore publiée (les routes de règles répondent 503).
- **Modèle nginx** prêt : `Server/CyberProtection/deploy/nginx-verifie.conf.template`, non installé (domaine manquant).
- **Dépendances npm** : `npm audit` : 0 vulnérabilité ; 61 paquets de production sous licences MIT (53), ISC (4), BSD-3-Clause (4).

## Pile `verifie-pour-moi-backend` : analyse (lecture seule)

Code : Fastify avec routes de signalements et de menaces, services d'analyse et d'import. **Non conforme à nos engagements si elle devenait publique** :
- `POST` de signalements avec `content` libre (types `url`, `domain`, `phone`, `message`) et `reporter_id` facultatif : des messages privés ou des identifiants pourraient être stockés (violation du principe de minimisation).
- Table `audit_logs` avec `ip_address` et `user_id`.
- Fournisseurs externes dans le code (URLhaus, PhishTank) : des URL seraient envoyées à des tiers et leurs conditions d'usage n'ont pas été examinées ; des clés d'API ThreatFox et PhishTank sont déclarées dans son `.env`.
- Journalisation Fastify par défaut (pino) probable.
État : joignable uniquement en local depuis aujourd'hui, tables vides, aucun worker planifié, aucun accès depuis l'app ni nginx. **Recommandation : l'arrêter puis la supprimer, ou la mettre en conformité avant toute exposition ; ne pas la lier à l'app.** Non supprimée sans votre accord.

- Localisation des données : « Europe » selon votre indication ; le pays exact du centre de données n'est pas vérifié (non visible depuis le serveur). À préciser dans l'espace client IONOS.
