// GÉNÉRÉ depuis vpm-dev-vectors (jeu de test de DEV, clé jetable).
// Copie octet pour octet des fichiers du serveur : ne pas modifier à la main.
import Foundation

enum DevVectors {
    static let vectorsJSON = #"""
{
  "publicKeyRawHex": "112fd4bf3ea601a25d12d0c77fed785d8fc1fd0dfc2b0d6310744e48e087118d",
  "manifest": {
    "canonicalPayload": "{\"generated_on\":\"2026-12-21\",\"latest\":\"2026.12.1\",\"versions\":[{\"sha256\":\"e89789142c299f7f5b90099ddb9b4983c485d4993b35ebc1add73f50935858ec\",\"version\":\"2026.12.1\"}]}",
    "canonicalSha256": "20868b97a9b6d1bd1c89f6b87bb103b69fe02fefe7566086d3a6333773e1d8d7",
    "signature": "RQgu18pNuWG+DOj7h3HF5QkXQAyY2MBX7dK4tuJjteLdZu7Xcr6oSbBcu25C3gdNa6AS35q9CUep0GhWLQScAg==",
    "expectedValid": true
  },
  "2026.12.1": {
    "canonicalPayload": "{\"created_on\":\"2026-12-21\",\"organizations\":[{\"brandTokens\":[\"impots\",\"dgfip\"],\"id\":\"impots-gouv\",\"kind\":\"tax_authority\",\"mentions\":[\"impots.gouv.fr\",\"DGFiP\"],\"officialDomains\":[\"impots.gouv.fr\",\"dgfip.finances.gouv.fr\"]},{\"brandTokens\":[\"laposte\",\"colissimo\"],\"id\":\"la-poste\",\"kind\":\"postal\",\"mentions\":[\"La Poste\",\"Colissimo\"],\"officialDomains\":[\"laposte.fr\",\"colissimo.fr\"]},{\"brandTokens\":[\"cafe\"],\"id\":\"cafe-ete\",\"kind\":\"test\",\"mentions\":[\"Café Été\"],\"officialDomains\":[\"xn--caf-dma.fr\"]}],\"version\":\"2026.12.1\"}",
    "canonicalSha256": "e89789142c299f7f5b90099ddb9b4983c485d4993b35ebc1add73f50935858ec",
    "signature": "UnTsc/tCYQ8Ky9SatTt5ITV5AEEzivAd53akguGcw/y4JNdwFoDwaM69tTMsC78ep7csCOfqO2nwNWg45KcpBg==",
    "expectedValid": true
  },
  "tamperedVersion": {
    "payload": {
      "version": "2026.12.1",
      "created_on": "2026-12-21",
      "organizations": [
        {
          "id": "impots-gouv",
          "kind": "tax_authority",
          "mentions": [
            "impots.gouv.fr",
            "DGFiP"
          ],
          "brandTokens": [
            "impots",
            "dgfip"
          ],
          "officialDomains": [
            "impots.gouv.fr",
            "dgfip.finances.gouv.fr",
            "evil.fr"
          ]
        },
        {
          "id": "la-poste",
          "kind": "postal",
          "mentions": [
            "La Poste",
            "Colissimo"
          ],
          "brandTokens": [
            "laposte",
            "colissimo"
          ],
          "officialDomains": [
            "laposte.fr",
            "colissimo.fr"
          ]
        },
        {
          "id": "cafe-ete",
          "kind": "test",
          "mentions": [
            "Café Été"
          ],
          "brandTokens": [
            "cafe"
          ],
          "officialDomains": [
            "xn--caf-dma.fr"
          ]
        }
      ]
    },
    "signature": "UnTsc/tCYQ8Ky9SatTt5ITV5AEEzivAd53akguGcw/y4JNdwFoDwaM69tTMsC78ep7csCOfqO2nwNWg45KcpBg==",
    "expectedValid": false
  },
  "pow": {
    "domain": "evil-colis.fr",
    "category": "fake_parcel",
    "date": "2026-12-21",
    "sha256Hex_of_domain": "3ef4d309742a30d27eb42a7dc64de3c2265585ce4579b0090440c6889e8b1cf7"
  }
}
"""#

    static let manifestJSON = #"""
{
  "payload": {
    "generated_on": "2026-12-21",
    "latest": "2026.12.1",
    "versions": [
      {
        "version": "2026.12.1",
        "sha256": "e89789142c299f7f5b90099ddb9b4983c485d4993b35ebc1add73f50935858ec"
      }
    ]
  },
  "signature": "RQgu18pNuWG+DOj7h3HF5QkXQAyY2MBX7dK4tuJjteLdZu7Xcr6oSbBcu25C3gdNa6AS35q9CUep0GhWLQScAg=="
}
"""#

    static let versionJSON = #"""
{
  "payload": {
    "version": "2026.12.1",
    "created_on": "2026-12-21",
    "organizations": [
      {
        "id": "impots-gouv",
        "kind": "tax_authority",
        "mentions": [
          "impots.gouv.fr",
          "DGFiP"
        ],
        "brandTokens": [
          "impots",
          "dgfip"
        ],
        "officialDomains": [
          "impots.gouv.fr",
          "dgfip.finances.gouv.fr"
        ]
      },
      {
        "id": "la-poste",
        "kind": "postal",
        "mentions": [
          "La Poste",
          "Colissimo"
        ],
        "brandTokens": [
          "laposte",
          "colissimo"
        ],
        "officialDomains": [
          "laposte.fr",
          "colissimo.fr"
        ]
      },
      {
        "id": "cafe-ete",
        "kind": "test",
        "mentions": [
          "Café Été"
        ],
        "brandTokens": [
          "cafe"
        ],
        "officialDomains": [
          "xn--caf-dma.fr"
        ]
      }
    ]
  },
  "signature": "UnTsc/tCYQ8Ky9SatTt5ITV5AEEzivAd53akguGcw/y4JNdwFoDwaM69tTMsC78ep7csCOfqO2nwNWg45KcpBg=="
}
"""#

    static let publicKeyPEM = #"""
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAES/Uvz6mAaJdEtDHf+14XY/B/Q38Kw1jEHROSOCHEY0=
-----END PUBLIC KEY-----
"""#

}
