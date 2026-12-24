//
//  LiveLookupAvailability.swift
//  Décide si l'identification en direct (Live Caller ID Lookup) est proposée, et quel jeton l'extension utilisera.
//

import Foundation
import IdentityLookup

enum LiveLookupAvailability {
    static let extensionIdentifier = "com.prepavolsolutions.VerifiePourMoi.VerifierLookup"

    /// Jeton à utiliser, ou nil : la fonction n'est alors pas proposée.
    /// - Debug : jeton d'essai fourni par Config/LiveLookup.local.xcconfig (ignoré par git) via Info-Debug.plist.
    /// - Release : uniquement le jeton aléatoire de l'appareil, et seulement une fois enregistré côté serveur.
    static func resolveToken() -> Data? {
        #if DEBUG
        if let dev = developmentToken() { return dev }
        #endif
        // TODO(enregistrement) : l'API d'enregistrement du jeton n'existe pas encore (voir docs/live-caller-id-lookup.md,
        // « Contrat d'enregistrement proposé »). Tant que `isDeviceTokenRegistered` reste faux, un build Release ne
        // propose pas la fonction.
        guard LiveLookupSharedStore.isDeviceTokenRegistered else { return nil }
        return LiveLookupSharedStore.deviceToken()
    }

    /// Dépose le jeton résolu dans l'App Group. Si la valeur a changé, demande à iOS de relire le contexte de l'extension.
    static func syncToken() async {
        let changed = LiveLookupSharedStore.setActiveToken(resolveToken())
        guard changed, LiveLookupSharedStore.activeToken() != nil else { return }
        if #available(iOS 18.1, *) {
            try? await LiveCallerIDLookupManager.shared.refreshExtensionContext(forExtensionWithIdentifier: extensionIdentifier)
        }
    }

    #if DEBUG
    /// Valeur de LIVE_LOOKUP_DEV_TOKEN (base64) injectée dans Info-Debug.plist ; vide ou non résolue => nil.
    private static func developmentToken() -> Data? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "LiveLookupDevToken") as? String,
              !text.isEmpty, !text.contains("$("),
              let data = Data(base64Encoded: text), !data.isEmpty else { return nil }
        return data
    }
    #endif
}
