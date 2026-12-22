# Registre des traitements (art. 30 RGPD) — projet

Date : 2026-12-21. Statut : **brouillon fondé sur l'audit du code** (app iOS, service `Server/CyberProtection`). Il ne vaut pas validation juridique. Le registre doit être tenu par le responsable de traitement (À COMPLÉTER AVANT PUBLICATION : identité, voir `Legal/legal-config.json`).

Constat d'audit : l'app n'importe que des frameworks Apple (aucun SDK tiers, aucune analytique, aucune publicité, aucun suivi). Il n'y a ni compte, ni abonnement, ni IA, ni extension, ni App Group. L'app n'appelle ni `/check/phone`, ni `/check/message`, ni `/reports`, ni `/privacy/requests` : ces routes existent côté serveur uniquement.

## A. Traitements exclusivement sur l'iPhone

| N° | Traitement | Finalité | Données | Base | Conservation | Obligatoire ? |
| --- | --- | --- | --- | --- | --- | --- |
| L1 | Analyse locale de texte | Estimer le risque d'un message ou d'un lien | Texte saisi ou collé, liens, numéros présents dans le texte (y compris données de tiers) | Hors champ de l'éditeur : l'éditeur ne reçoit rien ; usage domestique de l'utilisateur | Mémoire, le temps de l'analyse | Fonction principale |
| L2 | OCR local | Extraire le texte d'une capture | Image choisie via le sélecteur système (aucune autorisation photothèque) | Idem L1 | Image non enregistrée ; texte modifiable avant analyse | Facultatif |
| L3 | Historique | Retrouver ses analyses | Extrait ≤ 500 caractères, score, signaux, date | Choix de l'utilisateur (action « Enregistrer » ou réglage, désactivé par défaut) | Jusqu'à effacement par l'utilisateur ou désinstallation | Facultatif |
| L4 | Réglages et acceptation des CGU | Mémoriser préférences, version des CGU acceptée et date | Booléens, version, date | Exécution du service | Jusqu'à désinstallation | Version CGU : obligatoire |
| L5 | Cache de règles et de menaces | Analyse enrichie hors connexion | Listes signées publiques (hachages de domaines, numéros listés) | Sans donnée de l'utilisateur | Jusqu'à remplacement ou désinstallation | Facultatif |

Sécurité locale : protection de fichiers iOS, vérification Ed25519 des listes, aucun journal de contenu (Perf ne mesure que des durées, uniquement en Debug). Sauvegardes iCloud/ordinateur : sous contrôle de l'utilisateur et d'Apple (à mentionner, fait).

## B. Traitements transmis au VPS (seulement si « Vérification en ligne » est activée, désactivée par défaut)

| N° | Traitement | Finalité | Données | Base | Conservation | Destinataires / sous-traitants | Localisation / transferts | Obligatoire ? |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | Téléchargement des listes signées (`/api/v1/rules/download`, `/api/v1/health`, ancien serveur `/v1/rules/*`) | Mettre à jour règles et menaces | Adresse IP, heure, en-têtes constants (`User-Agent: VerifiePourMoi`, `Accept-Language: fr`) | Consentement (réglage) ; sécurité : intérêt légitime | Journaux : À COMPLÉTER AVANT PUBLICATION | Éditeur ; hébergeur (À COMPLÉTER AVANT PUBLICATION) | À COMPLÉTER AVANT PUBLICATION | Facultatif |
| S2 | Réputation d'un domaine (`/v1/domains/lookup`, ancien serveur) | Ajouter un indice de menace | Préfixe de 4 caractères hexadécimaux du SHA-256 du domaine enregistrable + IP, heure | Consentement (réglage) | Idem S1 | Idem S1 | Idem S1 | Facultatif |
| S3 | Journaux du serveur frontal / proxy HTTPS | Sécurité, diagnostic | IP tronquée (dernier octet à 0), heure, URI sans paramètres, code | Intérêt légitime (art. 6.1.f) | 14 rotations quotidiennes (environ 15 jours) ; vérifié sur le VPS le 2026-12-21 pour le journal global, vhost de ce service à créer | Hébergeur | Idem | Technique |
| S4 | Limitation d'abus | Prévenir les abus | HMAC de l'IP avec clé aléatoire par processus, en mémoire ; 120 ou 10 opérations par minute | Intérêt légitime | 60 secondes, effacé au redémarrage | Éditeur | VPS | Technique |
| S5 | Sauvegardes de la base | Reprise après incident | Contenu de la base PostgreSQL | Intérêt légitime | **À COMPLÉTER AVANT PUBLICATION** (aucune sauvegarde définie dans le dépôt) | À COMPLÉTER | À COMPLÉTER | Technique |

Note : l'ancien serveur `/v1` (`/var/www/verifie-pour-moi-server`, SQLite, Fastify) n'est pas dans ce dépôt ; sa journalisation n'a pas été auditée ici (l'audit du 2026-12-21 la décrit comme « réduite » sans détail).

## C. Fonctions du backend non exposées par l'app (à régulariser avant de les activer)

| N° | Traitement | Données | Observations |
| --- | --- | --- | --- |
| C1 | Signalements `/api/v1/reports` | Type, indicateur normalisé (domaine, numéro E.164 ou SHA-256 d'un message), catégorie, date, `reporter_token` = HMAC(IP\|type\|indicateur\|jour) | Statut `pending`, aucune publication automatique. Jeton effacé après 2 jours, signalement expiré (voir POLITIQUE_CONSERVATION). Un numéro est une donnée personnelle ; un domaine peut l'être. Voir art. 10 et 14 dans EVALUATION_AIPD.md. **Ne pas ouvrir dans l'app avant modération, contestation et AIPD.** |
| C2 | Réputation de numéros `/check/phone` | Numéro E.164 + IP | Même analyse. L'app ne l'appelle pas. |
| C3 | `/check/message` | Texte (≤ 10 000 caractères) uniquement avec `consent: true` | Renvoie `unknown`, non enregistré. L'app ne l'appelle pas. Voir secret des correspondances dans EVALUATION_AIPD.md. |
| C4 | Demandes de droits `/api/v1/privacy/requests` | E-mail, type, indicateur éventuel, message libre ≤ 2 000 caractères, empreinte du jeton | Obligatoire pour traiter la demande ; e-mail et message effacés 30 jours après clôture, trace supprimée 12 mois après clôture. |
| C5 | Statistiques `/api/v1/statistics` | Comptes agrégés | Aucune donnée personnelle. |

## D. Traitements absents (vérifiés dans le code)

Comptes, abonnements et achats intégrés, IA (locale ou distante), analytique ou SDK tiers, publicité, suivi (ATT), notifications, extensions Messages / Call Directory / Safari, App Groups, géolocalisation, contacts.

## E. Mesures de sécurité communes

HTTPS imposé par l'API (426 sinon), session iOS éphémère sans cookie ni cache, refus des redirections, délai de 2 s, réponses ≤ 512 Ko, schémas JSON stricts, `bodyLimit` 12 Ko, conteneur en lecture seule sans privilèges, PostgreSQL sans port hôte, port API lié à 127.0.0.1. À vérifier sur le VPS : accès administrateurs (SSH), chiffrement des disques et sauvegardes, pare-feu, mises à jour.
