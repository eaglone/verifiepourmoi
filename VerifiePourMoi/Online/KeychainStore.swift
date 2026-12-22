import Foundation
import Security

/// Stockage de petits secrets. Protocole pour pouvoir utiliser un faux en mémoire dans les tests.
nonisolated protocol SecretStore: Sendable {
    func string(for account: String) -> String?
    func set(_ value: String, for account: String) throws
    func remove(_ account: String)
}

nonisolated struct KeychainError: Error, Equatable { let status: Int32 }

/// Trousseau iOS : élément lisible après le premier déverrouillage, jamais synchronisé ni sauvegardé
/// vers un autre appareil. Rien n'est journalisé.
nonisolated struct KeychainStore: SecretStore {
    let service: String

    init(service: String = (Bundle.main.bundleIdentifier ?? "VerifiePourMoi") + ".secrets") {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func string(for account: String) -> String? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func set(_ value: String, for account: String) throws {
        let data = Data(value.utf8)
        let update = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var add = query(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

/// Faux en mémoire pour les tests.
nonisolated final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    init() {}
    func string(for account: String) -> String? { lock.withLock { values[account] } }
    func set(_ value: String, for account: String) throws { lock.withLock { values[account] = value } }
    func remove(_ account: String) { lock.withLock { values[account] = nil } }
}
