import Foundation
import Testing
@testable import VerifiePourMoi

/// Cohérence et garde-fous du volet juridique : documents embarqués, formulations interdites, consentements.
struct LegalTests {
    private func content() throws -> LegalContent {
        try #require(LegalContent.shared, "legal-content.json doit être embarqué dans l'application")
    }

    @Test func requiredDocumentsAreBundledOfflineWithVersionAndDate() throws {
        let content = try content()
        for slug in ["mentions-legales", "cgu", "confidentialite", "mes-donnees", "limites", "sources", "licences", "support"] {
            let document = try #require(content.document(slug), "document manquant : \(slug)")
            #expect(document.version.split(separator: ".").count == 3)
            #expect(document.updated.count == 10)
            #expect(document.versionDescription.contains("Version \(document.version)"))
            #expect(!document.body.isEmpty)
        }
    }

    @Test func forbiddenClaimsNeverAppear() throws {
        let forbidden = ["protection garantie à 100", "aucune erreur possible", "message certifié sûr"]
        var texts = try content().documents.map { $0.body.lowercased() }
        texts.append(ResultDisclaimer.estimate.lowercased())
        texts.append(AnalysisResult(inputType: .message, text: "bonjour", score: 0, signals: [], actions: []).explanation.lowercased())
        for text in texts {
            for phrase in forbidden { #expect(!text.contains(phrase)) }
        }
    }

    @Test func mandatoryResultWordingIsExact() {
        #expect(ResultDisclaimer.estimate == "Cette analyse fournit une estimation du risque à partir des informations disponibles. Elle ne garantit pas l’authenticité du message, du lien ou de son expéditeur.")
        let none = AnalysisResult(inputType: .message, text: "bonjour", score: 0, signals: [], actions: [])
        #expect(none.explanation.hasPrefix("Aucun indice évident n’a été détecté. Cela ne signifie pas que le contenu est authentique."))
    }

    @Test func officialLinksAreHTTPS() {
        for link in ResultDisclaimer.officialLinks {
            #expect(URL(string: link.url)?.scheme == "https")
        }
    }

    @Test func independenceFromOfficialBodiesIsStated() throws {
        let legal = try #require(try content().document("mentions-legales"))
        for name in ["Gendarmerie nationale", "Police nationale", "Cybermalveillance.gouv.fr", "ANSSI", "Apple"] {
            #expect(legal.body.contains(name))
        }
        #expect(legal.body.contains("service indépendant"))
    }

    @Test func termsAcceptanceFollowsTheCurrentTermsVersion() throws {
        let content = try content()
        let version = try #require(content.document("cgu")?.version)
        #expect(TermsAcceptance.needsAcceptance(content: content, acceptedVersion: ""))
        #expect(TermsAcceptance.needsAcceptance(content: content, acceptedVersion: "0.0.0"))
        #expect(!TermsAcceptance.needsAcceptance(content: content, acceptedVersion: version))
        #expect(!TermsAcceptance.needsAcceptance(content: nil, acceptedVersion: ""))
    }

    @Test func optionalConsentsAreOffByDefaultAndWithdrawnTogether() throws {
        let suite = "legal-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!OnlinePreferences.isEnabled(defaults))
        #expect(!defaults.bool(forKey: ConsentKeys.automaticSave))
        defaults.set(true, forKey: ConsentKeys.onlineVerification)
        defaults.set(true, forKey: ConsentKeys.automaticSave)
        ConsentKeys.withdrawAll(defaults)
        #expect(!OnlinePreferences.isEnabled(defaults))
        #expect(!defaults.bool(forKey: ConsentKeys.automaticSave))
    }

    @Test func markdownBlocksAndLinks() {
        let blocks = LegalBlock.parse("# Titre\n\nTexte\n- un\n- deux\n## Sous-titre")
        #expect(blocks == [.heading(level: 1, text: "Titre"), .paragraph("Texte"), .bullets(["un", "deux"]), .heading(level: 2, text: "Sous-titre")])
        let linked = LegalBlock.attributed("Voir https://www.cnil.fr/fr/plaintes.")
        #expect(linked.runs.contains { $0.link?.absoluteString == "https://www.cnil.fr/fr/plaintes" })
    }

    @Test func historyExportContainsOnlyStoredFields() throws {
        let item = HistoryExport.Item(date: Date(timeIntervalSince1970: 0), inputType: "message", excerpt: "extrait", score: 10, riskLevel: "noObviousSignal")
        let json = try #require(String(data: HistoryExport.encode([item]), encoding: .utf8))
        #expect(json.contains("extrait") && json.contains("1970-01-01T00:00:00Z"))
    }

    @Test func mailURLIsWellFormed() {
        #expect(MyDataView.mailURL(email: "contact@example.invalid")?.scheme == "mailto")
    }

    @Test func frenchLongDate() {
        #expect(LegalDocument.longDate("2026-12-21") == "21 décembre 2026")
    }
}
