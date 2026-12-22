# Conformité App Store

Date : 2026-12-21. **Rien n'a été modifié dans App Store Connect et rien n'a été publié.** Les consignes ci-dessous sont à appliquer par le titulaire du compte après validation.

Guidelines consultées le 2026-12-21 (page developer.apple.com/app-store/review/guidelines ; la page ne porte pas de date de révision, et sa fin (après 5.2.5) n'a pas pu être lue : le passage sur les « traders » DSA est donc **non vérifié ici**). Points confirmés : 5.1.1 (lien vers une politique de confidentialité dans les métadonnées et dans l'app ; consentement, retrait facile du consentement ; minimisation ; suppression de compte seulement si création de compte), 5.1.2 (communiquer tout partage avec des tiers, y compris IA ; pas de réutilisation sans consentement), 1.2 (contenu généré par les utilisateurs : filtrage, signalement, blocage, contact publié — à traiter si les signalements communautaires deviennent visibles par d'autres utilisateurs), 3.1.2 (abonnements : seulement si proposés).

## Fait dans le dépôt

- `PrivacyInfo.xcprivacy` : pas de suivi (`NSPrivacyTracking` faux), aucun domaine de suivi, **`NSPrivacyCollectedDataTypes` vide** (voir ci-dessous), Required Reason API : `UserDefaults` motif `CA92.1` (@AppStorage et `Perf`). Aucun autre Required Reason API détecté par recherche dans le code (horodatages de fichiers, uptime, espace disque, claviers) : **à confirmer par un archivage Xcode (rapport de confidentialité)**.
- Aucune permission iOS déclarée (le sélecteur de photos hors processus n'en demande pas) ; pas d'`NSUsage…Description` à fournir.
- Liens de confidentialité et d'assistance : pages `/privacy` et `/support` (embarquées dans l'app, publiques sur le VPS), URL de production non définie : À COMPLÉTER AVANT PUBLICATION.
- Pas de compte : pas de suppression de compte à proposer (Guideline 5.1.1(v) ne s'applique pas) ; `/account-deletion` volontairement absente. Pas d'abonnement : `/sales-terms` volontairement absente.
- Extensions : aucune dans le projet.

## Déclaration « App Privacy » (à saisir dans App Store Connect par l'éditeur)

Décision à prendre par l'éditeur, à partir de ces faits : lorsque « Vérification en ligne » est active, le serveur reçoit l'IP et un préfixe de hachage de 4 caractères ; les journaux du proxy peuvent conserver l'IP. Apple considère comme « collecté » ce qui est transmis hors de l'appareil et conservé au-delà de ce qui est nécessaire pour servir la requête en temps réel. Deux lectures : (a) « Données non collectées » si l'IP n'est jamais journalisée de façon durable (à prouver sur le VPS, y compris l'ancien serveur `/v1`) ; (b) déclarer « Données d'utilisation / Identifiants » non liés à l'identité, sans suivi. **Tant que la rétention des journaux du proxy est inconnue (LEGAL_TODO), ne pas déclarer « Données non collectées ».** Re-vérifier si signalements, numéros, IA ou extensions sont ajoutés.

## Autres éléments

- DSA (statut de professionnel / trader) : Apple demande aux éditeurs distribuant dans l'UE de déclarer leur statut dans App Store Connect et d'afficher des coordonnées vérifiées. Le détail de l'exigence n'a pas pu être relu ici : **À COMPLÉTER AVANT PUBLICATION** (par le titulaire du compte).
- Classification d'âge et âge minimal : À COMPLÉTER AVANT PUBLICATION (voir LEGAL_TODO).
- Notes de revue : expliquer que l'app est indépendante, sans lien avec l'État ni une banque, et que les résultats sont des estimations. Aucun logo officiel n'est utilisé.
- Mentions marketing interdites : « Protection garantie à 100 % », « Aucune erreur possible », « Message certifié sûr » (testé dans `LegalTests`). Ne jamais présenter l'app comme un service officiel.
