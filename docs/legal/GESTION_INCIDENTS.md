# Gestion des violations de données personnelles

Date : 2026-12-21. Procédure proposée, à valider et à tester par un exercice. Références à relire dans le texte officiel avant publication : RGPD art. 33 et 34 ; démarches CNIL sur cnil.fr (téléservice de notification de violation).

Définition : toute violation de sécurité entraînant, de manière accidentelle ou illicite, la destruction, la perte, l'altération, la divulgation non autorisée ou l'accès à des données personnelles (base PostgreSQL, sauvegardes, journaux du proxy, boîte de contact, clé HMAC `CYBER_REPORT_HMAC_KEY`).

Données concernées par le service : IP dans les journaux du proxy, signalements pseudonymisés, e-mails et messages des demandes de droits, numéros de téléphone listés. Les messages et captures des utilisateurs ne sont pas sur le serveur.

## Étapes

1. **Détection et alerte** : tout membre de l'équipe ou prestataire qui suspecte un incident prévient immédiatement : À COMPLÉTER AVANT PUBLICATION (responsable de l'astreinte). Ouvrir un registre d'incident daté.
2. **Contenir** : isoler le service (`docker compose stop api`), révoquer les accès et secrets concernés (mot de passe base, clé HMAC, clés SSH), conserver les preuves (copies de journaux, sans les modifier).
3. **Qualifier** (dans les 24 h) : nature, données et personnes concernées, nombre approximatif, conséquences probables, risque pour les personnes (aucun / risque / risque élevé).
4. **Documenter** : toute violation, même non notifiée, est inscrite au registre interne (faits, effets, mesures prises, art. 33.5).
5. **Notifier la CNIL** si la violation est susceptible d'engendrer un risque pour les droits et libertés des personnes : sans retard injustifié et, si possible, **72 heures au plus tard après en avoir pris connaissance** (art. 33.1) ; au-delà, joindre les motifs du retard. Information possible par phases (art. 33.4).
6. **Informer les personnes** sans retard injustifié si le risque est **élevé** (art. 34), en termes clairs : nature, contact, conséquences, mesures. Pour une personne non identifiable (pas de compte) : communication publique sur le site (page /support) lorsque c'est le seul moyen.
7. **Prévenir les sous-traitants** : l'hébergeur doit notifier l'éditeur dans les meilleurs délais (clause à exiger dans le contrat).
8. **Clôturer** : analyse des causes, corrections, mise à jour du registre et de l'AIPD.

Contacts : CNIL (téléservice de notification) ; DPO : À COMPLÉTER AVANT PUBLICATION ; hébergeur : À COMPLÉTER AVANT PUBLICATION.
