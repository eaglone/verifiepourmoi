# Procédure d'exercice des droits

Date : 2026-12-21. Références à relire dans les textes officiels : RGPD art. 12 à 22 ; loi Informatique et Libertés.

## Canaux

- Courriel : À COMPLÉTER AVANT PUBLICATION (adresse de contact, voir Legal/legal-config.json).
- Formulaire public `/privacy-choices` → `POST /api/v1/privacy/requests`. Le serveur remet un identifiant et un jeton de suivi (affiché une fois ; seule son empreinte SHA-256 est conservée) et fixe l'échéance à **un mois**. Suivi : `GET /api/v1/privacy/requests/:id` avec `Authorization: Bearer <jeton>` (réponse 404 identique si l'identifiant ou le jeton est faux). L'API ne confirme jamais qu'une donnée est détenue.
- Courrier postal : À COMPLÉTER AVANT PUBLICATION.

## Délais

Réponse sans retard injustifié et au plus tard **un mois** après réception ; prolongation de deux mois possible si la demande est complexe ou nombreuse, avec information du demandeur dans le premier mois (art. 12.3). Refus motivé avec mention du recours CNIL et juridictionnel.

## Vérification d'identité proportionnée

Il n'y a pas de compte. Principe : demander le minimum.

- Demande de contestation d'un domaine ou numéro public : aucune pièce d'identité ; vérifier la cohérence (par exemple contrôle du domaine, ou réponse depuis une adresse liée au domaine) puis réexaminer l'entrée. Si l'erreur est établie, retrait immédiat.
- Demande d'accès ou d'effacement : le serveur ne conserve pas de donnée rattachable à une personne identifiée (jeton de signalement non réversible, aucun compte). Répondre que, sauf élément fourni par le demandeur (par exemple un numéro de téléphone cité dans une liste), aucune donnée ne peut être associée à lui ; expliquer comment gérer les données locales (écran « Mes données personnelles »).
- Ne demander une pièce d'identité qu'en dernier recours, uniquement si un doute raisonnable subsiste et si l'accès risque de révéler des données d'un tiers ; ne conserver ni copie ni plus longtemps que nécessaire.
- Mandataire : vérifier le mandat.

## Exécution (outils d'exploitation, hors HTTP)

- Lister les demandes ouvertes : `npm run privacy -- list` (conteneur : `docker compose exec api node dist/privacy/admin-cli.js list`).
- Effacer ou contester un indicateur : `… erase domain <domaine>` ou `… erase phone <+E164>` : supprime les signalements correspondants et retire l'entrée des listes (statut « rejected », non diffusée immédiatement ; prochaine version signée sans l'entrée à publier).
- Clôturer : `… close <id> completed|refused`.
- Publier une nouvelle version signée des listes pour que le retrait atteigne les appareils (`npm run publish -- <version>`), les anciennes listes expirant via `expiresAt`.
- Portabilité : l'historique local s'exporte dans l'app (JSON). Côté serveur il n'existe pas de jeu de données fourni par la personne, hors la demande elle-même.
- Retrait du consentement : immédiat dans l'app (désactiver les réglages) ; aucun compte à clôturer.

## Suivi

Registre des demandes : table `privacy_requests` (type, dates, statut). E-mail et message effacés 30 jours après clôture. Délai de vérification à surveiller chaque semaine (`due_at`).
