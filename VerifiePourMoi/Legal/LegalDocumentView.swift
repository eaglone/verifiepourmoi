import SwiftUI

/// Bloc d'un document : le Markdown des textes juridiques est volontairement limité à des titres, listes et paragraphes.
nonisolated enum LegalBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullets([String])

    static func parse(_ markdown: String) -> [LegalBlock] {
        var blocks: [LegalBlock] = []
        var bullets: [String] = []
        func flush() {
            if !bullets.isEmpty { blocks.append(.bullets(bullets)); bullets = [] }
        }
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            if text.hasPrefix("- ") { bullets.append(String(text.dropFirst(2))); continue }
            flush()
            if text.hasPrefix("## ") { blocks.append(.heading(level: 2, text: String(text.dropFirst(3)))) }
            else if text.hasPrefix("# ") { blocks.append(.heading(level: 1, text: String(text.dropFirst(2)))) }
            else if !text.trimmingCharacters(in: .whitespaces).isEmpty { blocks.append(.paragraph(text)) }
        }
        flush()
        return blocks
    }

    /// Texte enrichi (gras, liens). Les adresses https nues deviennent des liens ; les autres schémas sont ignorés.
    static func attributed(_ text: String) -> AttributedString {
        var result = (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
        let plain = String(result.characters)
        let pattern = #"https://[^\s<)]+[^\s<).,;]"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for match in regex.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
                guard let plainRange = Range(match.range, in: plain),
                      let range = Range(match.range, in: result),
                      let url = URL(string: String(plain[plainRange])) else { continue }
                result[range].link = url
            }
        }
        return result
    }
}

/// Affiche un document juridique. Polices de style système (Dynamic Type), titres exposés à VoiceOver.
struct LegalDocumentView: View {
    let document: LegalDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(LegalBlock.parse(document.body).enumerated()), id: \.offset) { _, block in
                    switch block {
                    case let .heading(level, text):
                        Text(text)
                            .font(level == 1 ? .title.bold() : .title3.bold())
                            .padding(.top, level == 1 ? 0 : 8)
                            .accessibilityAddTraits(.isHeader)
                    case let .paragraph(text):
                        Text(LegalBlock.attributed(text))
                    case let .bullets(items):
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").accessibilityHidden(true)
                                    Text(LegalBlock.attributed(item))
                                }
                            }
                        }
                    }
                }
                Divider()
                Text(document.versionDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
