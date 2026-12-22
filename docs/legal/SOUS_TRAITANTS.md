# Sous-traitants et destinataires

Date : 2026-12-21. **Aucun prestataire n'est inventé : tout ce qui n'est pas vérifié est marqué.**

| Rôle | Prestataire | Données | Contrat (art. 28) | Localisation | Statut |
| --- | --- | --- | --- | --- | --- |
| Hébergeur du VPS | IONOS SARL, 7 place de la Gare, BP 70109, 57200 Sarreguemines Cedex, RCS Sarreguemines 431 303 775, tél. 0970 808 911 (CGV ionos.fr) ; IP enregistrées au nom d'IONOS SE (RIPE). Entité contractante confirmée par l'éditeur le 2026-12-21 | Tout le contenu du VPS, journaux, sauvegardes | DPA d'IONOS à accepter dans l'espace client et à conserver (À FAIRE) | Allemagne, UE (indication de l'éditeur ; à confirmer dans l'espace client) | Entité et localisation confirmées par l'éditeur ; DPA non vérifié |
| Fournisseur de proxy HTTPS / DNS / CDN | À COMPLÉTER AVANT PUBLICATION (aucun n'apparaît dans le dépôt) | IP, URL | À COMPLÉTER | À COMPLÉTER | Non vérifié |
| Messagerie du contact | À COMPLÉTER AVANT PUBLICATION | E-mails des demandes | À COMPLÉTER | À COMPLÉTER | Non vérifié |
| Apple (App Store, iOS, sauvegardes iCloud) | Apple | Distribution, paiements éventuels, sauvegardes iCloud choisies par l'utilisateur | Conditions Apple Developer Program ; Apple agit pour son compte pour l'App Store | Selon Apple | Hors périmètre de l'app |
| Services d'IA | Aucun | — | — | — | L'app n'utilise pas d'IA |
| SDK tiers | Aucun (imports Apple uniquement, audit 2026-12-21) | — | — | — | Re-vérifier à chaque version |
| Sources de renseignement (URLhaus, ThreatFox, PhishTank, OpenPhish) | Aucune activée | — | Conditions d'usage à vérifier avant activation (voir LICENCES_SOURCES.md) | — | Inactive |

Vérifications à faire sur le VPS avant publication : localisation réelle (pays, datacenter) et transferts hors EEE éventuels (clauses contractuelles types ou décision d'adéquation), contrat de traitement signé, liste des accès administrateurs et authentification (clés SSH, MFA), chiffrement du disque et des sauvegardes, pare-feu, durée des journaux du proxy, procédure de suppression et de restauration.
