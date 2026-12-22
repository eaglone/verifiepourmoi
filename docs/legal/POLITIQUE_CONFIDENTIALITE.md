---
slug: confidentialite
title: Politique de confidentialité
version: 0.1.0
updated: 2026-12-21
public: true
order: 3
---
# Politique de confidentialité

Version 0.1.0, mise à jour le 21 décembre 2026. Projet de texte : à valider avant publication.

## Responsable du traitement

{{dataController.name}} ({{publisher.name}}). Contact : {{dataController.contact}} ou {{contact.email}}. {{dpo.status}} Contact pour vos données personnelles : {{dpo.contact}}.

## Ce qui reste sur votre iPhone

Ces données sont traitées sur l'appareil et ne sont pas envoyées à l'éditeur :

- Les textes que vous collez et ceux extraits de captures d'écran. La reconnaissance de texte est faite sur l'iPhone. La capture elle-même n'est pas enregistrée.
- L'historique : une analyse n'est conservée que si vous l'enregistrez, ou si vous activez l'enregistrement automatique (désactivé par défaut). Elle comprend un extrait de 500 caractères au maximum, le score et les signaux. Vous pouvez l'effacer à tout moment.
- Vos réglages et la trace de l'acceptation des conditions (version et date).
- Les listes de règles et de menaces téléchargées, conservées sous protection de fichiers iOS.

Si vous sauvegardez votre iPhone (iCloud ou ordinateur), ces données peuvent faire partie de la sauvegarde, gérée par Apple et par vous.

## Ce qui est envoyé au serveur, et seulement si vous l'activez

Le réglage « Vérification en ligne » est désactivé par défaut. Tant qu'il est désactivé, l'application n'envoie aucune requête à nos serveurs. Quand vous l'activez :

- l'application télécharge des listes de règles et de menaces signées : cette requête ne contient aucune de vos données d'analyse ;
- pour vérifier la réputation d'un domaine, elle envoie seulement les 4 premiers caractères de l'empreinte cryptographique (SHA-256) du domaine, jamais le message, le lien complet ou le domaine en clair ;
- comme pour tout échange sur Internet, le serveur reçoit techniquement votre adresse IP, l'heure et des en-têtes constants (nom du client « VerifiePourMoi » et langue). Aucun identifiant d'application, de compte ou d'appareil n'est envoyé.

Finalité : fournir ces vérifications et sécuriser le service (limitation d'abus). Base juridique : votre consentement (art. 6.1.a du RGPD), que vous retirez en désactivant le réglage ; pour la sécurité du service, notre intérêt légitime (art. 6.1.f). Destinataires : l'éditeur et l'hébergeur ({{host.name}}), sous-traitant. Localisation des données : {{host.dataLocation}}, dans l'Espace économique européen. L'éditeur ne transfère aucune donnée hors de l'Espace économique européen ; les éventuels sous-traitants de l'hébergeur relèvent de son contrat de traitement des données.

Journaux techniques : le serveur applicatif n'écrit pas de journal des requêtes avec l'adresse IP. Le serveur frontal (HTTPS) enregistre l'heure, la page demandée sans ses paramètres (le préfixe d'empreinte n'y figure donc pas) et une adresse IP tronquée (dernier groupe remplacé par 0). Durée de conservation : {{retention.accessLogs}}. Sauvegardes : {{retention.backups}}.

## Fonctions non proposées aujourd'hui

Cette version ne contient pas : de compte utilisateur, d'abonnement, d'analyse par intelligence artificielle, de transmission de messages à un serveur, ni de signalements communautaires. Si l'une de ces fonctions est ajoutée, cette politique sera mise à jour et votre accord spécifique sera demandé avant toute collecte.

## Tiers

Les expéditeurs de messages et les personnes citées dans un message ne sont pas utilisateurs du service. Leurs données ne sont traitées que sur votre iPhone, au moment de l'analyse. Nous vous invitons à ne pas partager de messages privés complets.

## Vos droits

Vous pouvez demander l'accès, la rectification, l'effacement, la limitation, l'opposition et, lorsqu'elle s'applique, la portabilité de vos données, et retirer votre consentement à tout moment sans effet sur la légalité du traitement passé. Écrivez à {{contact.email}} ; nous répondons dans un délai d'un mois, prolongeable de deux mois en cas de complexité (vous en êtes alors informé). Nous pouvons vous demander des informations strictement nécessaires pour vérifier votre identité. Étant donné que l'application n'a pas de compte, la plupart de vos données se trouvent uniquement sur votre iPhone : la page Gestion de mes données explique comment les consulter, les exporter et les effacer vous-même.

Vous pouvez introduire une réclamation auprès de la CNIL : https://www.cnil.fr/fr/plaintes

## Sécurité

Communications chiffrées en HTTPS, documents de règles signés et vérifiés par l'application, accès restreints au serveur, expiration automatique des données serveur. Aucun système n'étant infaillible, toute violation de données personnelle présentant un risque sera notifiée à la CNIL dans les 72 heures lorsque la loi l'exige, et aux personnes concernées lorsque le risque est élevé.

## Mineurs

Âge minimal d'utilisation : {{minimumAge}}. Pour un enfant de moins de 15 ans, le consentement aux options facultatives (vérification en ligne) doit être donné ou autorisé par un titulaire de l'autorité parentale (art. 8 du RGPD et art. 45 de la loi Informatique et Libertés). Les parents peuvent retirer ce consentement à tout moment en désactivant le réglage ou en nous écrivant. Nous ne demandons aucune donnée sur l'âge : l'option est désactivée par défaut.

## Modifications

Les modifications importantes de cette politique sont signalées dans l'application. Les versions précédentes sont conservées par l'éditeur.
