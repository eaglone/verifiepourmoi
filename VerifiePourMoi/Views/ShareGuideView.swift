import SwiftUI

/// Mode d'emploi illustré : vérifier un courriel (ou tout message) via une capture d'écran et le bouton Partager.
struct ShareGuideView: View {
    private struct Step: Identifiable {
        let id: Int
        let symbol: String
        let title: String
        let detail: String
    }

    private let steps: [Step] = [
        Step(id: 1, symbol: "camera.viewfinder", title: "Faites une capture d’écran",
             detail: "Ouvrez le courriel, en-tête visible (expéditeur et « Répondre à »), puis appuyez sur le bouton latéral et volume haut."),
        Step(id: 2, symbol: "square.and.arrow.up", title: "Touchez la miniature, puis Partager",
             detail: "La miniature apparaît en bas à gauche de l’écran pendant quelques secondes."),
        Step(id: 3, symbol: "checkmark.shield.fill", title: "Choisissez « Vérifie pour moi »",
             detail: "Le résultat s’affiche tout de suite, sans quitter l’appli. Rien n’est envoyé ni enregistré."),
    ]

    @ScaledMetric(relativeTo: .headline) private var badge: CGFloat = 40

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                Label("Un courriel suspect ?", systemImage: "envelope.badge.shield.half.filled")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 0) {
                                Image(systemName: step.symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: badge, height: badge)
                                    .background(Color.accentColor.gradient, in: Circle())
                                    .accessibilityHidden(true)
                                if step.id != steps.last?.id {
                                    // Fil reliant les étapes.
                                    Capsule()
                                        .fill(Color.accentColor.opacity(0.25))
                                        .frame(width: 3)
                                        .frame(maxHeight: .infinity)
                                        .padding(.vertical, 4)
                                }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(step.id). \(step.title)").font(.subheadline.bold())
                                Text(step.detail).font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(.bottom, step.id == steps.last?.id ? 0 : 16)
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Label("Vous ne la voyez pas ? Dans la feuille de partage, faites défiler la rangée d’applications jusqu’à « Plus », puis activez Vérifie pour moi.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    ScrollView { ShareGuideView().padding() }
        .background(Color(.systemGroupedBackground))
}
