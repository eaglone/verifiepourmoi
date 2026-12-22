# Politique de conservation

Date : 2026-12-21. Les durées ci-dessous sont des **propositions de travail à valider** par l'éditeur (et son conseil) : elles sont implémentées dans `Server/CyberProtection/src/retention/policy.ts` et testées (`test/privacy-legal.test.ts`). Toute modification impose de mettre à jour ce document, le registre et la politique de confidentialité.

| Donnée | Durée | Mécanisme |
| --- | --- | --- |
| Jeton de déduplication d'un signalement (`reporter_token`) | 2 jours (la déduplication est quotidienne) | Mise à NULL automatique |
| Signalement en attente de modération | 90 jours | Suppression automatique |
| Signalement rejeté | 30 jours | Suppression automatique |
| Signalement approuvé | 365 jours | Suppression automatique |
| Domaine ou numéro vérifié dont la date d'expiration est atteinte | Passe à « expiré » (non diffusé) puis suppression 30 jours après l'expiration | Automatique |
| Domaine ou numéro rejeté / retiré (contestation) | Suppression 30 jours après son expiration | Automatique ; retrait immédiat de la diffusion |
| Demande d'exercice de droits | E-mail et message effacés 30 jours après clôture ; trace (type, dates, statut) supprimée 365 jours après clôture | Automatique |
| Compteurs anti-abus | 60 s, en mémoire | Redémarrage |
| Journaux du serveur frontal (IP tronquée, heure, URI sans paramètres) | 15 jours environ (logrotate quotidien, 14 archives), vérifié le 2026-12-21 | Configuration nginx existante ; à reproduire pour le vhost de ce service |
| Sauvegardes de la base | 7 jours, chiffrées (AES-256, clé hors du dossier de sauvegarde), même serveur : une suppression demandée est donc effective dans les sauvegardes au plus tard 7 jours plus tard | Cron quotidien 03:40, `ops/backup.sh`, restauration testée le 2026-12-21 |
| Historique, réglages, cache sur l'iPhone | Jusqu'à effacement ou désinstallation | Écran « Mes données personnelles » |

Planification : l'expiration s'exécute au démarrage du serveur puis toutes les 6 heures ; exécution manuelle : `npm run purge` (`docker compose exec api node dist/retention/purge-cli.js`). À surveiller : une purge en échec journalise `retention_failed` sans donnée personnelle.

Preuve de suppression : le résultat de la purge est un compte (JSON), sans identifiant.
