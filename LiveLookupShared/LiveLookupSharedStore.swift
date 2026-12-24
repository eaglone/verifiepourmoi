//
//  LiveLookupSharedStore.swift
//  Partagé entre l'app et l'extension VerifierLookup (App Group).
//
//  L'app décide quel jeton utiliser et le dépose dans l'App Group ; l'extension ne fait que le relire.
//  Le jeton n'est jamais écrit dans les journaux.
//
//  Encodage : on stocke le jeton en base64 de son `Data`. L'extension le décode (`Data(base64Encoded:)`) pour
//  `userTierToken` ; iOS ré-encode ces octets en base64 dans « Authorization: Bearer … ». Le serveur doit donc avoir
//  dans sa liste de jetons EXACTEMENT la chaîne stockée ici.
//

import Foundation
import Security

enum LiveLookupSharedStore {
    static let groupID = "group.com.prepavolsolutions.VerifiePourMoi"

    private static let activeTokenKey = "liveLookup.activeToken"
    private static let deviceTokenKey = "liveLookup.deviceToken"
    private static let deviceTokenRegisteredKey = "liveLookup.deviceTokenRegistered"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    // MARK: Lecture (extension et app)

    /// Jeton à transmettre au service, ou nil si l'app n'en a pas déposé.
    static func activeToken() -> Data? {
        guard let text = defaults?.string(forKey: activeTokenKey),
              let data = Data(base64Encoded: text), !data.isEmpty else { return nil }
        return data
    }

    // MARK: Écriture (app uniquement)

    /// Dépose (ou retire) le jeton actif. Renvoie true si la valeur a changé.
    @discardableResult
    static func setActiveToken(_ token: Data?) -> Bool {
        let newValue = token?.base64EncodedString()
        let oldValue = defaults?.string(forKey: activeTokenKey)
        guard newValue != oldValue else { return false }
        if let newValue { defaults?.set(newValue, forKey: activeTokenKey) }
        else { defaults?.removeObject(forKey: activeTokenKey) }
        return true
    }

    /// Jeton aléatoire propre à cet appareil, créé au premier lancement (32 octets). Sans lien avec un compte ou un achat.
    static func deviceToken() -> Data? {
        if let text = defaults?.string(forKey: deviceTokenKey), let data = Data(base64Encoded: text), data.count >= 32 {
            return data
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let data = Data(bytes)
        defaults?.set(data.base64EncodedString(), forKey: deviceTokenKey)
        defaults?.set(false, forKey: deviceTokenRegisteredKey)
        return data
    }

    /// Vrai une fois que le serveur a enregistré le jeton de l'appareil (API d'enregistrement : voir la documentation).
    static var isDeviceTokenRegistered: Bool {
        get { defaults?.bool(forKey: deviceTokenRegisteredKey) ?? false }
        set { defaults?.set(newValue, forKey: deviceTokenRegisteredKey) }
    }
}
