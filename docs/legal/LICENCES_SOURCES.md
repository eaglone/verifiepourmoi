# Licences et sources (registre interne)

Date : 2026-12-21.

| Composant ou source | Usage | Licence / conditions | Statut de vérification |
| --- | --- | --- | --- |
| Public Suffix List (`Resources/public_suffix_list.txt`) | Domaine enregistrable | MPL-2.0 (publicsuffix.org) | À confirmer : conserver l'avis de licence et la provenance de la copie embarquée |
| Frameworks Apple | UI, SwiftData, Vision, CryptoKit | Licence du SDK Apple | OK |
| Node.js, Fastify, pg, PostgreSQL (serveur) | Backend | MIT / MIT / MIT / licence PostgreSQL | Dépendances de test et de build à inventorier (`npm ls --all`, `license-checker`) avant publication |
| URLhaus (abuse.ch) | Possible source de domaines | Conditions d'usage à vérifier ; certains flux ne conviennent pas comme listes de blocage | **Non activée** |
| ThreatFox (abuse.ch) | Possible source | Accès gratuit soumis au fair use ; conditions pour certains usages commerciaux | **Non activée** |
| PhishTank | Possible source | Clé d'application ; conditions à examiner avant redistribution | **Non activée** |
| OpenPhish | Possible source | Flux communautaire limité, conditions du site | **Non activée** |
| Signalements communautaires | Possible source | Aucun | Non ouverts |
| Saisies manuelles de l'éditeur (`source_type = manual`) | Seule source possible aujourd'hui | Propriété de l'éditeur ; chaque entrée est vérifiée, datée, expire | Actif côté serveur |

Règle : une source n'est activée qu'après examen écrit de sa licence, de ses limites de redistribution et de l'usage commercial ; ne jamais visiter les URL importées. Les pages publiques « Sources » et « Licences » (docs/legal/public) doivent être mises à jour à chaque activation.
