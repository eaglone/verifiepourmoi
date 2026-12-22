import Foundation
import Testing
@testable import VerifiePourMoi

/// Tests du moteur de risque : règles indépendantes, domaines, score et cas limites.
struct RiskEngineTests {
    private let engine = RiskEngine()

    private func analyze(_ text: String, _ type: InputType = .message) throws -> AnalysisResult {
        try engine.analyze(text, inputType: type)
    }

    private func kinds(_ result: AnalysisResult) -> Set<SignalKind> { Set(result.signals.map(\.kind)) }

    // MARK: Normalisation et extraction

    @Test func normalizesLongText() {
        let source = String(repeating: "  ÉCOLE   Très   Urgente — À régler !\n\n", count: 500)
        let normalized = TextNormalizer.normalize(source)
        #expect(normalized.count < source.count)
        #expect(!normalized.contains("  "))
        #expect(!normalized.contains("É") && !normalized.contains("é") && !normalized.contains("À"))
        #expect(normalized.hasPrefix("ecole tres urgente"))
    }

    @Test func extractsSeveralLinks() {
        let context = ContextBuilder.build(
            text: "Voir https://a.example.com/x, puis http://b.example.org/y et www.c.example.net/page. Merci.",
            inputType: .message)
        #expect(context.links.count == 3)
        #expect(Set(context.links.map(\.registrableDomain)) == ["example.com", "example.org", "example.net"])
    }

    @Test func extractsPhoneNumbers() {
        let context = ContextBuilder.build(text: "Rappelez le 06 12 34 56 78 ou le +33 1 23 45 67 89.", inputType: .message)
        #expect(context.phoneNumbers.count == 2)
    }

    // MARK: Domaines

    @Test func registrableDomainIsComputedCorrectly() throws {
        let real = try #require(LinkAnalyzer.parse("https://www.impots.gouv.fr/accueil"))
        #expect(real.registrableDomain == "impots.gouv.fr")
        #expect(real.isKnownOfficial)

        let fake = try #require(LinkAnalyzer.parse("https://impots.gouv.fr.exemple.net/connexion"))
        #expect(fake.registrableDomain == "exemple.net")
        #expect(!fake.isKnownOfficial)
    }

    @Test func deceptiveSubdomainIsFlagged() throws {
        let result = try analyze("Impôts : connectez-vous sur https://impots.gouv.fr.exemple.net/connexion")
        #expect(kinds(result).contains(.lookalikeDomain))
    }

    @Test func brandNameInDomainIsNotOfficial() throws {
        let result = try analyze("https://remboursement-impots-securise.net", .url)
        #expect(kinds(result).contains(.lookalikeDomain))
        #expect(result.level != .noObviousSignal)
    }

    @Test func officialDomainIsNotFlagged() throws {
        let result = try analyze("Votre avis d'impôt est disponible sur https://www.impots.gouv.fr")
        #expect(!kinds(result).contains(.lookalikeDomain))
        #expect(!kinds(result).contains(.domainMismatch))
    }

    @Test func shortenedURLRaisesVigilanceButIsNotHighRisk() throws {
        let result = try analyze("Urgent, regardez ça https://bit.ly/abc123 sans délai, rejoignez-moi sur WhatsApp")
        #expect(kinds(result).contains(.shortURL))
        #expect(result.level != .highRisk)
        #expect(result.score <= 39)
    }

    @Test func suspiciousUnicodeInDomain() throws {
        let result = try analyze("Connectez-vous : https://exemple-b\u{0430}nque.com/login")
        #expect(kinds(result).contains(.deceptiveDomain))
    }

    @Test func hiddenCharactersNearLink() throws {
        let result = try analyze("Cliquez https://exemple.com/a\u{200B}b pour voir")
        #expect(kinds(result).contains(.hiddenCharacters))
    }

    @Test func ipAddressDomain() throws {
        let result = try analyze("http://192.168.10.5/login", .url)
        #expect(kinds(result).contains(.ipAddress))
    }

    // MARK: Scénarios d'arnaque

    @Test func fakeBankerAskingForSMSCode() throws {
        let result = try analyze("Bonjour, ici le service fraude de votre banque. Pour annuler l'opération, communiquez le code reçu par SMS.")
        #expect(kinds(result).isSuperset(of: [.fakeBanker, .bankCode]))
        #expect(result.level == .highRisk)
        #expect(result.score >= 75)
    }

    @Test func parcelScamWithSplitWordAndRandomDomain() throws {
        let result = try analyze("Bonjour, faites moi parvenir une indication concernant votre livr aison  ca ne rentrait pas dans la boite, https://hni8u5p.com/41dow8zi avant 13h si possible")
        #expect(kinds(result).isSuperset(of: [.delivery, .randomDomain]))
        #expect(result.score >= 45)
    }

    @Test func fakeChildWithUrgentTransfer() throws {
        let result = try analyze("Salut papa, c'est moi, j'ai un nouveau numéro, mon téléphone est tombé. Peux-tu faire un virement urgent ?")
        #expect(kinds(result).isSuperset(of: [.changedNumber, .urgentTransfer]))
        #expect(result.level == .highRisk)
    }

    @Test func fakeTaxRefund() throws {
        let result = try analyze("Impots.gouv : vous avez droit à un remboursement de 156 €. Cliquez ici https://remboursement-impots-securise.net")
        #expect(kinds(result).isSuperset(of: [.administrativeRefund, .lookalikeDomain]))
        #expect(result.level == .highRisk)
    }

    @Test func fakeToll() throws {
        let result = try analyze("Péage impayé : régularisez sous 24 h pour éviter une majoration https://paiement-peage.example.top")
        #expect(kinds(result).contains(.tollOrFine))
        #expect(result.level != .noObviousSignal)
    }

    @Test func bankCodeRequestIsCritical() throws {
        let result = try analyze("Votre banque : communiquez votre code de validation reçu par SMS.")
        #expect(kinds(result).contains(.bankCode))
        #expect(result.score >= 75)
    }

    @Test func bankWarningAgainstSharingCodesIsNotAnAlert() throws {
        let result = try analyze("Votre banque vous rappelle : ne communiquez jamais votre code confidentiel à personne.")
        #expect(!kinds(result).contains(.bankCode))
        #expect(!kinds(result).contains(.secretCode))
    }

    @Test func urgentTransferIsCritical() throws {
        let result = try analyze("Urgent : fraude détectée sur votre compte, effectuez un virement vers ce compte sécurisé.")
        #expect(kinds(result).contains(.urgentTransfer))
        #expect(result.level == .highRisk)
    }

    // MARK: Faux positifs

    @Test func ordinaryMessagesStayClean() throws {
        let messages = [
            "Salut ! On se voit demain à 18h au cinéma ? Prends ta carte bancaire pour les places.",
            "Ma banque m'a donné rendez-vous mardi.",
            "Ça coûte 25 euros, on se retrouve à 19h.",
            "https://www.wikipedia.org",
            "J'ai bien reçu ton colis, merci beaucoup !"
        ]
        for message in messages {
            let result = try analyze(message)
            #expect(result.score == 0, "Faux positif : \(message) → \(result.signals.map(\.kind))")
        }
    }

    // MARK: Cas limites et score

    @Test func emptyAndBlankText() throws {
        for text in ["", "   \n\t  "] {
            let result = try analyze(text)
            #expect(result.score == 0)
            #expect(result.signals.isEmpty)
        }
    }

    @Test func veryLongTextIsBoundedAndCompletes() throws {
        let huge = String(repeating: "Bonjour, ceci est un message ordinaire. ", count: 6_000) + " https://bit.ly/x"
        let context = ContextBuilder.build(text: huge, inputType: .message)
        #expect(context.wasTruncated)
        #expect(context.original.count <= ContextBuilder.maxCharacters)
        let result = try analyze(huge)
        #expect((0...100).contains(result.score))
    }

    @Test func scoreAlwaysBetweenZeroAndHundred() throws {
        let everything = """
        Urgent ! Dernier rappel, sans délai. Votre conseiller bancaire du service fraude : votre compte est bloqué.
        Communiquez votre mot de passe, votre carte bancaire, votre IBAN et le code reçu par SMS. Payez maintenant 1,99 € de frais.
        Virement urgent vers le compte sécurisé. Coupon PCS, Transcash, Neosurf. Installez AnyDesk. Contactez-moi sur WhatsApp.
        Maman c'est moi, nouveau numéro. Colis bloqué, péage impayé, amende, remboursement impots.
        https://bit.ly/a http://10.0.0.1/x https://impots.gouv.fr.exemple.net https://hni8u5p.com
        """
        let result = try analyze(everything)
        #expect((0...100).contains(result.score))
        #expect(result.level == .highRisk)
        #expect(result.signals.allSatisfy { $0.points >= 0 })
    }

    @Test func eachRuleIDIsStableAndUnique() {
        let ids = RuleCatalog.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }

    @Test func duplicateRulesAreMergedKeepingTheHeaviest() {
        func rule(_ id: String, _ weight: Int) -> ClosureRule {
            ClosureRule(id: id, kind: .urgency, category: .pressure, strength: .moderate, weight: weight,
                        title: "t", explanation: "e") { _ in true }
        }
        let merged = RiskEngine.mergeDuplicates([rule("a", 10), rule("b", 25), rule("c", 5)])
        #expect(merged.map(\.id) == ["b"])
    }

    @Test func weakSignalsNeverExceedCaution() {
        func weak(_ id: String, _ kind: SignalKind) -> ClosureRule {
            ClosureRule(id: id, kind: kind, category: .link, strength: .weak, weight: 30, title: "t", explanation: "e") { _ in true }
        }
        let (score, bonus) = RiskEngine.score(for: [weak("a", .shortURL), weak("b", .urgency), weak("c", .unusualWording)])
        #expect(score <= 39)
        #expect(bonus == 0)
    }

    @Test func eachSignalKeepsItsContribution() throws {
        let result = try analyze("Votre colis est bloqué. Payez 1,99 € de frais maintenant : https://livraison-exemple.fr")
        #expect(result.signals.allSatisfy { $0.points > 0 && $0.ruleID != nil })
    }

    @Test func noResultEverSaysSafe() throws {
        let result = try analyze("Bonjour")
        #expect(!result.explanation.localizedCaseInsensitiveContains("message sûr"))
        #expect(RiskLevel.allCases.allSatisfy { !$0.title.localizedCaseInsensitiveContains("sûr") })
    }

    // MARK: Annulation

    @Test func cancelledAnalysisThrowsCancellation() async {
        let service = LocalRiskAnalysisService()
        let text = String(repeating: "Votre colis est bloqué, payez maintenant. ", count: 400)
        let task = Task { try await service.analyze(text, inputType: .message) }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("L'analyse annulée aurait dû lever CancellationError")
        } catch is CancellationError {
            // attendu
        } catch {
            Issue.record("Erreur inattendue : \(error)")
        }
    }
}
