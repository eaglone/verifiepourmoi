import SwiftUI

/// Affichage du rapport du moteur V2 : risque et confiance séparés, preuves réellement détectées,
/// sources, fraîcheur des données et limites. Aucune formulation ne garantit qu'un contenu est sûr.
struct V2ReportView: View {
    let report: V2Report
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tint: Color {
        switch report.riskLevelKey {
        case "critical": .red
        case "high": .orange
        case "medium": .yellow
        default: .green
        }
    }

    private var symbol: String {
        switch report.riskLevelKey {
        case "critical": "hand.raised.fill"
        case "high": "exclamationmark.shield"
        case "medium": "exclamationmark.triangle"
        default: "checkmark.shield"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            riskCard
            Text(report.decisionTitle).font(.body)
            Text(ResultDisclaimer.estimate).font(.footnote).foregroundStyle(.secondary)

            if !report.evidence.isEmpty { evidenceSection }
            reliabilitySection
            limitationsSection
        }
    }

    private var riskCard: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            ScoreGauge(score: report.riskScore, tint: tint)
            VStack(alignment: .leading, spacing: 6) {
                Label(report.riskTitle, systemImage: symbol).font(.title3.bold()).labelStyle(.tintedIcon(tint))
                Text("Risque : \(report.riskScore) sur 100").font(.subheadline).foregroundStyle(.secondary)
                Label("\(report.confidenceTitle) (\(report.confidencePercent) %)", systemImage: "gauge.with.dots.needle.50percent")
                    .font(.subheadline).labelStyle(.tintedIcon(.blue))
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(tint.opacity(0.55), lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(report.riskTitle). Risque : \(report.riskScore) sur 100. \(report.confidenceTitle), \(report.confidencePercent) pour cent. Le risque et la confiance sont deux mesures distinctes.")
    }

    private var evidenceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Éléments détectés").font(.title3.bold())
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(report.evidence) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(item.title).font(.headline)
                                Spacer(minLength: 8)
                                Text(item.origin).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                            if let detail = item.detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                            if item.isStrong { Label("Source vérifiée", systemImage: "checkmark.seal.fill").font(.caption).labelStyle(.tintedIcon(.green)) }
                        }
                        .accessibilityElement(children: .combine)
                        if item.id != report.evidence.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private var reliabilitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fiabilité de l'analyse").font(.title3.bold())
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(report.confidenceNotes, id: \.self) { note in
                        Label(note, systemImage: "info.circle").font(.subheadline).labelStyle(.tintedIcon(.blue))
                    }
                    ForEach(report.sources) { source in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(source.name) : \(source.status)").font(.subheadline.bold())
                            if let detail = source.detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Divider()
                    ForEach(report.freshness, id: \.self) { line in
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var limitationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Limites de cette analyse").font(.title3.bold())
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report.limitations, id: \.self) { line in
                        Label(line, systemImage: "exclamationmark.circle").font(.footnote).labelStyle(.tintedIcon(.orange))
                    }
                }
            }
        }
    }
}
