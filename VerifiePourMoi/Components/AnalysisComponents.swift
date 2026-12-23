import SwiftUI

// Composants visuels partagés entre l'app et l'extension de partage.
// Ils ne dépendent que des modèles d'analyse (pas des écrans juridiques ni de l'historique).

extension RiskLevel {
    /// Couleur associée au niveau de risque.
    var tint: Color {
        switch self {
        case .noObviousSignal: .green
        case .caution: .yellow
        case .verySuspicious: .orange
        case .highRisk: .red
        }
    }

    /// Phrase courte sous le titre du niveau.
    var headline: String {
        switch self {
        case .noObviousSignal: "Rien d’évident, mais restez attentif"
        case .caution: "Quelques indices à vérifier"
        case .verySuspicious: "Ressemble à une tentative de fraude"
        case .highRisk: "Très probablement une fraude"
        }
    }
}

/// Style de `Label` : l'icône garde la couleur, le texte reste dans la couleur système.
/// Un texte jaune, orange, vert ou rouge sur fond clair n'atteint pas un contraste lisible ;
/// l'icône et le libellé portent déjà le sens, la couleur n'en est pas le seul porteur.
struct TintedIconLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(tint)
            configuration.title.foregroundStyle(.primary)
        }
    }
}

extension LabelStyle where Self == TintedIconLabelStyle {
    static func tintedIcon(_ tint: Color) -> TintedIconLabelStyle { TintedIconLabelStyle(tint: tint) }
}

/// Conteneur à fond adaptatif, coins arrondis : base de toutes les cartes de l'écran de résultat.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Anneau de score : le remplissage et la couleur suivent le niveau de risque.
struct ScoreGauge: View {
    let score: Int
    let tint: Color
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 84

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: 10)
            Circle()
                .trim(from: 0, to: CGFloat(max(0, min(100, score))) / 100)
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(score)").font(.title2.weight(.bold).monospacedDigit())
                Text("sur 100").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct RiskLevelCard: View {
    let level: RiskLevel
    let score: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Aux très grandes tailles de texte, la jauge passe au-dessus du texte au lieu de le comprimer.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        layout {
            ScoreGauge(score: score, tint: level.tint)
            VStack(alignment: .leading, spacing: 6) {
                Label(level.title, systemImage: level.symbol)
                    .font(.title3.bold())
                    .labelStyle(.tintedIcon(level.tint))
                Text(level.headline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [level.tint.opacity(0.22), level.tint.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(level.tint.opacity(0.55), lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(level.title). \(level.headline). Score indicatif : \(score) sur 100.")
    }
}

/// Pastille d'icône colorée.
private struct IconBadge: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct DetectionSignalRow: View {
    let signal: DetectionSignal

    /// Gravité d'après le poids de l'indice.
    private var tint: Color {
        switch signal.points {
        case 30...: .red
        case 20...: .orange
        default: .yellow
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(systemName: "exclamationmark.triangle.fill", tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(signal.title).font(.headline)
                Text(signal.explanation).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RecommendedActionRow: View {
    let action: RecommendedAction

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: action.symbol, tint: .accentColor)
            Text(action.title).font(.subheadline)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Contenu complet d'un résultat (niveau, indices, précautions, mention légale).
/// Utilisé par l'écran de résultat de l'app et par l'extension de partage.
struct AnalysisSummaryView: View {
    let result: AnalysisResult

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let report = result.v2 {
                // Moteur V2 : risque, confiance, preuves, sources et limites.
                V2ReportView(report: report)
            } else {
                RiskLevelCard(level: result.level, score: result.score)

                Text(result.explanation)
                    .font(.body)
                Text(ResultDisclaimer.estimate)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if result.v2 == nil, !result.signals.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Éléments détectés").font(.title3.bold())
                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(result.signals) { signal in
                                DetectionSignalRow(signal: signal)
                                if signal.id != result.signals.last?.id { Divider() }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Précautions recommandées").font(.title3.bold())
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(result.actions) { action in
                            RecommendedActionRow(action: action)
                        }
                    }
                }
            }
        }
    }
}

/// Mentions affichées avec chaque résultat. Dispositifs officiels : liens vers des services indépendants de l'application.
nonisolated enum ResultDisclaimer {
    static let estimate = "Cette analyse fournit une estimation du risque à partir des informations disponibles. Elle ne garantit pas l’authenticité du message, du lien ou de son expéditeur."
    static let ifAlreadyReplied = "Si vous avez déjà répondu, cliqué ou communiqué des informations : ne répondez plus, changez les mots de passe concernés, et si des données bancaires sont en jeu, contactez votre banque sans délai."
    static let emergency = "En cas d’urgence ou de danger : 17 ou 112. Ces services officiels sont indépendants de l’application."

    struct OfficialLink: Sendable { let title: String; let url: String }
    static let officialLinks: [OfficialLink] = [
        OfficialLink(title: "Cybermalveillance.gouv.fr : assistance aux victimes", url: "https://www.cybermalveillance.gouv.fr"),
        OfficialLink(title: "33700 : signaler un SMS ou un appel", url: "https://www.33700.fr"),
        OfficialLink(title: "Internet-signalement.gouv.fr : contenu illicite", url: "https://www.internet-signalement.gouv.fr"),
        OfficialLink(title: "Signal Spam : courriel indésirable", url: "https://www.signal-spam.fr"),
        OfficialLink(title: "Service-Public.fr", url: "https://www.service-public.fr"),
    ]
}

#Preview("Risque élevé") {
    ScrollView {
        AnalysisSummaryView(result: AnalysisResult(
            inputType: .message, text: "",
            score: 99,
            signals: [
                DetectionSignal(kind: .senderMismatch, title: "Adresse de l’expéditeur incohérente", explanation: "Le message se présente comme venant d’un organisme connu, mais l’adresse d’envoi est celle d’un autre domaine.", points: 35),
                DetectionSignal(kind: .smallFee, title: "Petite somme demandée pour un colis", explanation: "Un faux suivi de colis réclame souvent quelques euros pour récupérer vos données bancaires.", points: 20),
                DetectionSignal(kind: .cheapDomain, title: "Extension de site peu fiable", explanation: "Cette extension d’adresse est très utilisée par les faux sites.", points: 15),
            ],
            actions: [.doNotClick, .contactOfficialNumber, .blockSender, .report33700]
        ))
        .padding()
    }
    .background(Color(.systemGroupedBackground))
}

struct EmptyHistoryView: View {
    var body: some View {
        ContentUnavailableView(
            "Aucune analyse enregistrée",
            systemImage: "clock",
            description: Text("Les analyses apparaîtront ici seulement si vous acceptez leur enregistrement.")
        )
    }
}

struct ErrorMessageView: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .labelStyle(.tintedIcon(.red))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
