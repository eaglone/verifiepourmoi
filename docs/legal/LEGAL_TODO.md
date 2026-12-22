# LEGAL_TODO — suivi du volet juridique

Date : 2026-12-21. **L'existence de ces documents ne vaut pas conformité.** Aucune affirmation de conformité juridique complète n'est faite : elle dépend de la validation des informations réelles et des traitements par un professionnel.

## 1. Éléments bloquant la publication (À COMPLÉTER AVANT PUBLICATION)

`node Legal/build-legal.mjs --check-release` échoue tant que ces points ne sont pas réglés (liste complète produite par la commande) :

- Identité de l'éditeur : **renseignée d'après le Kbis du 6 août 2026** (PREPAVOL SOLUTIONS, SAS, capital 100 €, RCS Toulon 108 192 105, siège 119 boulevard Docteur Amouretti 83000 Toulon, Président Thierry BAUDU, directeur de la publication). Directeur de la publication : Thierry BAUDU, Président (représentant légal d'après le Kbis) ; développeur : Romain BAUDU. SIRET et TVA retirés. DPO : non désigné (non obligatoire aujourd'hui, voir EVALUATION_AIPD.md). Reste : responsable de traitement à faire confirmer (renseigné : la société).
- Adresse de contact : contact.verifiepourmoi@protonmail.com (fournie par vous). Le courrier est adressé au siège.
- Hébergeur : IONOS SARL confirmé, localisation Allemagne (UE) confirmée par l'éditeur. Reste : accepter et conserver le DPA d'IONOS (art. 28).
- Médiateur de la consommation : **non désigné, application gratuite** (décision de l'éditeur du 2026-12-21). À faire valider par un juriste (l'obligation des art. L.611-1 et L.612-1 du Code de la consommation vise les contrats avec des consommateurs ; son application à un service gratuit est discutée) et **obligatoire à désigner avant toute offre payante**.
- Âge minimal **4 ans** (indication de l'éditeur) : en dessous de 15 ans, le consentement aux options facultatives exige l'autorisation parentale (art. 8 RGPD, art. 45 LIL) ; textes rédigés en ce sens, à valider par un juriste. Un enfant de 4 ans comprend difficilement des messages frauduleux : si « 4 » désigne la classification Apple « 4+ », elle ne remplace pas l'âge légal.
- URL de production HTTPS : `ServerConfig.baseURLString` (la compilation Release échoue volontairement tant qu'elle manque) et `site.baseUrl` du fichier de configuration légale.
- Durées de journaux (15 jours) et de sauvegardes (7 jours) : confirmées par l'éditeur le 2026-12-21 ; à reproduire dans le vhost nginx à créer.
- **Sauvegarder la clé privée de signature hors du VPS** (la clé publique est dans l'app depuis le 2026-12-21).
- Pages publiques servies en HTTPS par un proxy sur le VPS ; en production, le serveur répond 503 aux pages tant que le contenu n'est pas publiable (sauf `LEGAL_ALLOW_INCOMPLETE=true`, réservé aux tests).
- Validation des textes (mentions, CGU, politique, limites) par un juriste.

## 2. Écarts de conformité constatés

0. Points du Kbis laissés de côté à votre demande :
   **Kbis** : (a) l'objet déclaré est « la création et l'hébergement de sites internet » : une application de détection d'arnaques ne s'y rattache pas clairement ; demander au juriste ou au greffe s'il faut élargir l'objet social. (b) Le siège est aussi le domicile personnel du Président : il est publié par obligation légale, mais vérifiez que vous acceptez de l'afficher. (c) Le Kbis aura plus de 3 mois à la publication : en demander un récent. (d) Le nom commercial « Vérifie pour moi » est une marque d'exploitation, distincte de la dénomination sociale ; vérifier sa disponibilité (INPI) si ce n'est pas fait.

1. **VPS vérifié en lecture seule le 2026-12-21** (détail : VERIFICATION_VPS.md). L'ancien serveur `/v1` ne journalise pas l'IP (confirmé) ; le journal nginx global tronque l'IP et garde 15 jours.
2. **Pile `/var/www/verifie-pour-moi-backend`** analysée (VERIFICATION_VPS.md) : signalements à texte libre, IP dans `audit_logs`, appels vers des fournisseurs tiers. Locale et vide, mais **à supprimer ou mettre en conformité** (décision à prendre).
3. **Pile déployée en local** (127.0.0.1:3100) le 2026-12-21, mais **aucun vhost HTTPS** (domaine manquant) : aucune page légale n'est accessible publiquement.
4. Corrigés le 2026-12-21 : SSH par clé uniquement, journald plafonné, ports de l'autre pile liés à 127.0.0.1. Sauvegarde chiffrée 7 jours créée (copie hors serveur à décider). Reste : disque non chiffré.
5. Hébergeur déduit (IONOS SE) mais non contractuellement confirmé ; centre de données non établi.
3. L'app envoie encore `User-Agent` et `Accept-Language` constants (documenté) ; aucun identifiant.
4. Anciennes pages de confidentialité de l'app remplacées : elles affirmaient « Ils ne sont envoyés à aucun serveur » sans mentionner l'activation possible de la vérification en ligne ; corrigé. Le réglage « Vérification en ligne » n'avait **aucun contrôle dans l'interface** avant cette intervention ; il est maintenant proposé avec information préalable.
5. Rate limiter en mémoire, clé HMAC de signalement stable propre à la pile : acceptable pour l'instant, à revoir avant plusieurs réplicas (documenté dans docs/api.md).
6. Signalements : pas de modération administrée (outil d'administration forte prévu en phase 4) ; l'API reste ouverte aux dépôts anonymes. **Ne pas exposer l'API de signalements dans l'app ni publier la route avant modération et AIPD.**
7. Réglages indépendants demandés (partage communautaire, statistiques, notifications, protection familiale) : non implémentés car **les fonctions n'existent pas** ; à créer avec la fonction, désactivés par défaut.
8. Test sur appareil réel et VoiceOver/Dynamic Type : composants construits avec styles de texte système et traits d'en-tête ; **non audités sur appareil** (à faire).
9. Dépendances npm à auditer (licences, vulnérabilités) avant mise en production.

## 3. Obligations applicables identifiées (à faire valider)

RGPD (art. 5, 6, 7, 12 à 22, 25, 28, 30, 32, 33, 34, 35, et 10, 14 pour les listes) ; loi Informatique et Libertés ; LCEN art. 6 (mentions, hébergeur) ; Code de la consommation (information précontractuelle, médiation, si offre payante) ; secret des correspondances et confidentialité des communications (extensions Messages, phase 2) ; DSA (statut de professionnel / trader dans App Store Connect) ; AI Act (seulement si IA ajoutée, calendrier à re-vérifier) ; App Review Guidelines (5.1.1, 5.1.2, 1.2, 3.1.2) et exigences de privacy manifest ; accessibilité (RGAA/EAA à évaluer selon la taille de l'éditeur : À COMPLÉTER).

## 4. Validations professionnelles nécessaires

- Avocat ou DPO : textes publics, art. 10 / 14, secret des correspondances, AIPD, calendrier AI Act, clauses CGU (absence de clauses abusives).
- Hébergeur / admin système : localisation, DPA, sauvegardes, accès, journaux.
- Titulaire du compte Apple : App Privacy, statut DSA, notes de revue.
- Test d'accessibilité sur appareil.

## 5. Validations réalisées (techniques)

- `node Legal/build-legal.mjs --verify` : copies app et site identiques.
- Serveur : `npm run typecheck`, `npm test` (14 tests dont expiration, droits, pages légales) et `npm run build`.
- App : compilation et 160 tests unitaires réussis (dont `LegalTests`).
- Non testé : lecture réelle des pages via HTTPS public (pas de déploiement), rendu visuel sur appareil, App Store Connect.

## 6. Commandes utiles

- Régénérer la source commune : `node Legal/build-legal.mjs` (écrit les deux copies identiques).
- Contrôle de cohérence : `node Legal/build-legal.mjs --verify`.
- Contrôle avant publication : `node Legal/build-legal.mjs --check-release`.
