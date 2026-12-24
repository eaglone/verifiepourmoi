//
//  LiveLookupCard.swift
//  Carte « Identification en direct » : état de l'extension, ouverture des Réglages, relecture du contexte.
//

import IdentityLookup
import SwiftUI

struct LiveLookupCard: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOffered = false
    @State private var isEnabled = false
    @State private var message: String?

    var body: some View {
        if isOffered {
            card
        } else {
            // Rien n'est affiché sans jeton valide ; on reste à l'écoute pour le calcul initial.
            Color.clear.frame(height: 0).task { await refresh() }
        }
    }

    private var card: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Identification en direct", systemImage: "dot.radiowaves.left.and.right")
                    .font(.headline)
                Text("Reconnaît les numéros de démarchage sans les charger sur l’iPhone, par une recherche chiffrée : le serveur ne sait pas quel numéro vous appelle.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Label(isEnabled ? "Extension activée" : "Extension désactivée",
                      systemImage: isEnabled ? "checkmark.circle.fill" : "xmark.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(isEnabled ? .green : .secondary)

                Button {
                    Task {
                        do { try await LiveCallerIDLookupManager.shared.openSettings() }
                        catch { message = "Impossible d’ouvrir les Réglages." }
                    }
                } label: {
                    Label("Ouvrir les Réglages", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)

                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    /// Recalcule le jeton (relecture du contexte si changé), puis l'état de l'extension.
    private func refresh() async {
        await LiveLookupAvailability.syncToken()
        isOffered = LiveLookupAvailability.resolveToken() != nil
        isEnabled = LiveCallerIDLookupManager.shared.status(
            forExtensionWithIdentifier: LiveLookupAvailability.extensionIdentifier) == .enabled
    }
}
