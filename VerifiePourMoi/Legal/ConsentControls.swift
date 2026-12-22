import SwiftUI

/// Réglage « Vérification en ligne » : facultatif, désactivé par défaut, activé seulement après une information
/// précise sur les données envoyées. Le retrait est immédiat et sans confirmation.
struct OnlineVerificationToggle: View {
    @AppStorage(ConsentKeys.onlineVerification) private var enabled = false
    @State private var confirming = false

    static let detail = "Vos messages et vos captures ne sont jamais envoyés. L’application télécharge des listes de règles et de menaces signées et, pour un lien, envoie seulement les 4 premiers caractères de l’empreinte de son domaine. Le serveur reçoit aussi techniquement votre adresse IP. Vous pouvez désactiver ce réglage à tout moment."

    var body: some View {
        Toggle("Vérification en ligne", isOn: Binding(
            get: { enabled },
            set: { newValue in
                if newValue { confirming = true } else { enabled = false }
            }
        ))
        .confirmationDialog("Activer la vérification en ligne ?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Activer") { enabled = true }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(Self.detail)
        }
    }
}

/// Enregistrement automatique de l'historique : facultatif, désactivé par défaut.
struct AutomaticSaveToggle: View {
    @AppStorage(ConsentKeys.automaticSave) private var enabled = false

    var body: some View {
        Toggle("Enregistrer automatiquement les analyses", isOn: $enabled)
    }
}
