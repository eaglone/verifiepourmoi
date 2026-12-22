# Cyberprotection Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Préparer un backend PostgreSQL isolé et un chemin de synchronisation fiable, sans remplacer le moteur local ni déployer sur le VPS.

**Architecture:** Un nouveau service Fastify dans un dossier distinct sert l'API `/api/v1` depuis sa propre base PostgreSQL. L'app conserve ses services actuels et ajoute une lecture de cache signé avant toute requête autorisée. Les versions de règles sont vérifiées localement puis appliquées de façon atomique.

**Tech Stack:** Swift 6, SwiftUI, CryptoKit, Foundation, Testing ; TypeScript, Fastify, PostgreSQL, Docker Compose, Ed25519.

**Spec:** [Audit et architecture](../../architecture/cyberprotection-audit.md) ; demande utilisateur du 2026-12-21.

## Global Constraints

- Aucun déploiement, redémarrage, modification de service de production ou de base existante sans présentation de la configuration et accord.
- HTTPS obligatoire en production ; aucun texte de message transmis automatiquement.
- Le score local reste disponible hors connexion et ne baisse jamais à cause d'une réponse distante.
- Un indicateur sans renseignement reçoit le statut `unknown`, jamais `safe`.
- Un signalement communautaire isolé ne produit pas de blocage.

## Review Focus

- Document de mise à jour signé mais corrompu : conserver le cache antérieur.
- API indisponible ou lente : rendre le résultat local sans attendre indéfiniment.
- Domaine en punycode, URL trompeuse ou IP : normalisation stricte avant recherche.
- Numéro mal formé ou usurpé : ne pas le publier comme confirmé.
- Signalement répété par un acteur : rester candidat jusqu'à vérification indépendante.

---

### Task 1: Backend isolé et migrations

**Files:** Nouveau dossier serveur indépendant ; `package.json`, `Dockerfile`, `compose.yaml`, `src/db/migrations/001_init.sql`, `src/db/pool.ts`, tests de migration.

**Interfaces:** Pool PostgreSQL dédié, migrations versionnées et transactionnelles. Tables demandées : `threat_domains`, `threat_phone_numbers`, `community_reports`, `threat_sources`, `ruleset_versions`, avec contraintes d'unicité, index de recherche, dates d'expiration et statuts.

- [ ] Écrire les tests des contraintes d'unicité, des statuts et des migrations répétées.
- [ ] Vérifier que les tests échouent sans schéma.
- [ ] Implémenter migrations et dépôt paramétré, sans SQL construit depuis l'entrée utilisateur.
- [ ] Exécuter typecheck, lint et tests sur une base de développement isolée.

### Task 2: API versionnée et réponses sûres

**Files:** `src/app.ts`, `src/routes/{health,rules,updates,checks,reports,statistics}.ts`, `src/schemas/*.ts`, tests d'injection Fastify.

**Interfaces:** Les neuf endpoints `/api/v1` spécifiés ; réponses JSON versionnées ; `status: unknown` lorsque la base ne contient aucune entrée. `POST /check/message` exige un opt-in explicite et ne persiste pas le texte ; `POST /reports` reste en modération.

- [ ] Écrire des tests d'entrée invalide, d'inconnu, de source communicable et de non-publication d'un rapport isolé.
- [ ] Vérifier l'échec initial.
- [ ] Implémenter validation stricte, plafonds de taille, limitation de débit et journalisation sans contenu sensible.
- [ ] Exécuter les tests d'intégration et générer OpenAPI.

### Task 3: Publication signée et synchronisation

**Files:** `src/services/ruleset-publisher.ts`, `src/routes/updates.ts`, migrations de versions et tests de signature ; côté iOS `Online/ThreatCacheService.swift`, `Online/RulesetUpdateService.swift` et tests Swift Testing.

**Interfaces:** Version, empreinte SHA-256, signature Ed25519, date de publication et lot borné d'indicateurs. Le client vérifie toutes les données avant remplacement atomique de son cache. Aucun résultat distant non signé ne devient une liste de blocage.

- [ ] Tester version corrompue, signature invalide, retour arrière de version et cache ancien conservé.
- [ ] Implémenter publication et stockage du cache.
- [ ] Vérifier les tests serveur et iOS, puis mesurer taille du lot et temps d'analyse locale.

### Task 4: Assemblage iOS hybride

**Files:** `Online/NetworkClient.swift`, `Services/{RemoteRiskAnalysisService,ThreatIntelligenceService,ReportService}.swift`, `Online/OnlinePreferences.swift`, tests de service.

**Interfaces:** Protocoles injectables ; analyse locale immédiate, cache ensuite, serveur seulement si nécessaire et autorisé. Le signalement demande un aperçu et un consentement dans une phase ultérieure, donc aucun envoi automatique dans cette phase.

- [ ] Tester hors ligne, serveur lent, erreur HTTP, annulation et refus de consentement.
- [ ] Implémenter la fusion monotone des indices et les délais réseau bornés.
- [ ] Exécuter BuildProject et tous les tests iOS.

### Task 5: Revue et configuration de déploiement

**Files:** `README.md`, `.env.example`, `docs/deployment.md`, schéma OpenAPI, rapport de phase.

**Interfaces:** Configuration proposée sans secret, séparation réseau/volume/port, sauvegarde PostgreSQL, rétention, TLS et procédure de retour arrière.

- [ ] Vérifier les fichiers modifiés et l'absence de secrets.
- [ ] Refaire build et tests des deux projets.
- [ ] Présenter la configuration, les résultats et les limites ; attendre l'accord avant tout déploiement sur le VPS.
