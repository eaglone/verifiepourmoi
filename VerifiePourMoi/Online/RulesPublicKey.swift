import CryptoKit
import Foundation

/// Clé publique Ed25519 qui authentifie les mises à jour de règles.
/// C'EST LE SEUL ENDROIT À MODIFIER pour changer de clé.
nonisolated enum RulesPublicKey {
    #if DEBUG
    /// ⚠️ CLÉ DE DÉVELOPPEMENT JETABLE (jeu vpm-dev-vectors). Compilée uniquement en Debug :
    /// elle n'existe pas dans une version Release/App Store.
    static let pem = """
    -----BEGIN PUBLIC KEY-----
    MCowBQYDK2VwAyEAES/Uvz6mAaJdEtDHf+14XY/B/Q38Kw1jEHROSOCHEY0=
    -----END PUBLIC KEY-----
    """
    #else
    /// Clé publique de production (générée sur le VPS le 2026-12-21 ; la clé privée reste dans
    /// /root/.verifie-rules-signing/rules-private.pem et n'est jamais dans le dépôt ni dans l'app).
    /// Pour changer de clé : remplacer ce PEM, signer à nouveau les listes, publier une nouvelle version de l'app.
    static let pem = """
    -----BEGIN PUBLIC KEY-----
    MCowBQYDK2VwAyEAHWlco8FvPYIJ8ch6NbPzJGvka2hgJw4SJy3VXslauSU=
    -----END PUBLIC KEY-----
    """
    #endif

    static func load() throws -> Curve25519.Signing.PublicKey {
        try PublicKeyDecoder.ed25519Key(fromPEM: pem)
    }
}
