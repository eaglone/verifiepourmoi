# Évaluation de la nécessité d'une AIPD, secret des correspondances, art. 10 et 14, IA

Date : 2026-12-21. Analyse de travail de développeur, **à faire valider par un juriste / DPO**. Les références ci-dessous sont à relire dans les textes officiels à la date de publication ; la liste CNIL des traitements exigeant une AIPD n'a pas pu être consultée en ligne lors de cette intervention (URL testée : 404) et **doit être vérifiée** (cnil.fr, rubrique AIPD, liste prévue à l'art. 35.4).

## 1. Qualification actuelle

| Périmètre | Traitement de données personnelles par l'éditeur ? | AIPD |
| --- | --- | --- |
| Analyse, OCR, historique locaux | Non pour l'éditeur (aucune donnée reçue). Données de tiers présentes dans les messages traitées sur l'appareil de l'utilisateur à titre personnel | Non requise pour l'éditeur |
| Vérification en ligne (listes, préfixe de 4 caractères) | Oui : IP + préfixe, sur consentement | Probablement non requise : volume limité, pas de profilage, pas de donnée sensible, pas de rapprochement. À confirmer en fonction de la liste CNIL et du nombre d'utilisateurs |
| Demandes de droits | Oui, faible volume | Non |
| API de signalements, réputation de numéros (non exposés par l'app) | Oui si activés : numéros de téléphone, indicateurs liés à des suspicions de fraude | **Probablement requise avant ouverture** (voir 3) |
| Analyse de message côté serveur, IA | Oui si activée | **Requise avant mise en production** (messages privés, tiers non informés, éventuels vulnérables) |

Critères CEPD/CNIL à documenter (au moins deux cumulés indiquent en général une AIPD) : données relatives à des infractions ou suspicions, personnes vulnérables (public senior possible), traitement à grande échelle, croisement de données, usage innovant. **Décision actuelle : pas d'AIPD pour la version locale + vérification en ligne ; AIPD obligatoire à préparer avant l'activation de signalements, de réputation de numéros, d'analyse serveur de messages, d'IA, d'extension Messages ou Call Directory.**

## 2. Secret des correspondances et extension Messages

- Les messages que l'utilisateur colle ou capture lui sont adressés : leur traitement local n'est pas une interception par l'éditeur.
- Un **filtre SMS/MMS via extension Messages (Unwanted Communication Reporting / Message Filter)** a des contraintes propres : l'extension reçoit l'expéditeur et le texte ; la réponse réseau (« query ») envoie des données à un serveur via Apple. Toute transmission du contenu d'un message à un serveur exige une information claire, une action ou un consentement explicite, et une étude des règles sur le secret des correspondances (notamment pénales) et de la confidentialité des communications électroniques ; **le contexte d'un message reçu par un tiers (expéditeur) n'est pas couvert par le consentement du destinataire seul** pour toutes les finalités. À faire valider par un avocat avant la phase 2.
- Règle de conception retenue : aucune extension n'est présente ; pour les extensions futures, analyse locale d'abord, aucune transmission du texte sans action explicite, minimisation (hachage, préfixes), pas de conservation du texte. Le point d'entrée `/check/message` n'enregistre rien et exige `consent: true`.

## 3. Articles 10 et 14 RGPD (listes de numéros et de domaines, signalements)

- **Art. 10** : les données relatives aux infractions et condamnations pénales ne sont traitées que sous le contrôle de l'autorité publique ou dans les cas prévus par le droit. Un numéro ou un domaine marqué « fraude » **peut** relever de ce régime si rattachable à une personne physique. Il faut une analyse juridique avant de publier des numéros de personnes physiques. Mesures de réduction retenues dans le code : un signalement isolé ne produit jamais de verdict ; statut `candidate`/`pending` jamais diffusé ; vérification avant diffusion ; confiance et expiration ; contestation (`contest_entry`) et retrait ; la diffusion de numéros est un « signal de vigilance », jamais une qualification de personne ; mention « un numéro affiché peut être usurpé » ; aucune donnée nominative (nom, adresse) n'est stockée.
- **Art. 14** : les personnes listées ne sont pas informées individuellement. Exception de l'art. 14.5.b (effort disproportionné) envisageable, à condition de publier l'information (politique de confidentialité, page /privacy-choices et canal de contestation) ; à documenter dans l'AIPD.
- **Registre d'accusations** : interdit par conception. Aucune liste publique consultable par parcours ; la diffusion se fait par document signé de hachages de domaines et de numéros E.164 vérifiés, limité à 5 000 entrées chacun, expirant.

## 4. Intelligence artificielle et règlement (UE) 2024/1689 (AI Act)

- Aujourd'hui : **aucune IA** (moteur de règles déterministe, audit du code). L'UI et les textes ne la mentionnent donc pas comme fonctionnalité.
- Calendrier consulté (page de la Commission européenne, 2026-12-21) : interdictions et culture de l'IA depuis le 2 février 2025 ; règles sur les modèles à usage général depuis le 2 août 2025 ; application générale au 2 août 2026 (dont transparence annoncée pour août 2026) ; ajout d'une interdiction le 2 décembre 2026 ; systèmes à haut risque de l'annexe III repoussés au 2 décembre 2027 et annexe I au 2 août 2028 (omnibus entré en vigueur le 27 juillet 2026 selon cette page). **À re-vérifier dans le Journal officiel avant toute décision.**
- Aucune classification n'est attribuée au système sans analyse : si une IA est ajoutée, qualifier le système (système d'IA, rôle de fournisseur ou de déployeur, obligations de transparence applicables, éventuelle classification) avant sa mise en service, informer l'utilisateur (rôle, local ou distant, données envoyées, prestataire, limites) et maintenir une voie de contestation (contact + page /privacy-choices).

## 5. Actions avant mise en production d'un traitement concerné

1. **DPO** : non obligatoire aujourd'hui (art. 37 RGPD : ni autorité publique, ni suivi régulier et systématique à grande échelle, ni traitement à grande échelle de données sensibles ou d'infractions). Décision de l'éditeur du 2026-12-21 : pas de DPO. À réévaluer avant d'ouvrir les signalements, la réputation de numéros ou l'analyse serveur de messages (listes liées à des suspicions de fraude).
2. Rédiger l'AIPD (description, nécessité et proportionnalité, risques, mesures) en suivant les modèles et l'outil de la CNIL.
3. Consulter un juriste sur art. 10 / secret des correspondances.
4. Mettre à jour registre, politique, CGU, App Privacy et PrivacyInfo.xcprivacy.
