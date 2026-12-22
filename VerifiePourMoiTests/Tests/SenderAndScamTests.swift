import Foundation
import Testing
@testable import VerifiePourMoi

/// Fraudes réelles observées : faux suivi de colis (expéditeur incohérent) et faux vote de concours.
struct SenderAndScamTests {
    private let engine = RiskEngine()

    private let fakeParcelMail = """
    À : Romain BAUDU
    Répondre à : no-reply@adaa.org
    Récapitulatif de votre envoi — suivi colis
    Mondial Relay
    Bonjour, Votre colis fait l'objet d'un suivi dans nos systèmes. Une information complémentaire est attendue pour poursuivre la distribution (créneau ou point relais).
    Le montant affiché de 2,90 EUR correspond aux frais indiqués sur votre dossier de livraison.
    Statut En cours Référence suivi 784392871FR Montant sur le dossier 2,90 EUR
    Consultez le suivi du colis
    """

    private let fakeVoteMessage = """
    Hello ! Un petit message en passant : tu serais partant·e pour soutenir Sophie, la fille de mes amis, avec un vote ? Elle est inscrite à un concours où il y a une bourse d'études et l'opportunité de se produire sur scène à gagner.
    https://dancefibs.site/l/fibs2026e10
    """

    @Test func fakeParcelMailIsHighlySuspicious() throws {
        let result = try engine.analyze(fakeParcelMail, inputType: .screenshot)
        let kinds = Set(result.signals.map(\.kind))
        #expect(kinds.contains(.senderMismatch))
        #expect(kinds.contains(.smallFee))
        #expect(result.score >= 70)
    }

    @Test func fakeVoteMessageIsVerySuspicious() throws {
        let result = try engine.analyze(fakeVoteMessage, inputType: .message)
        let kinds = Set(result.signals.map(\.kind))
        #expect(kinds.contains(.voteContest))
        #expect(kinds.contains(.cheapDomain))
        #expect(result.score >= 45)
    }

    @Test func officialSenderIsNotFlagged() throws {
        let text = "De : suivi@mondialrelay.fr\nMondial Relay : votre colis est disponible au point relais."
        let result = try engine.analyze(text, inputType: .message)
        #expect(!Set(result.signals.map(\.kind)).contains(.senderMismatch))
    }

    @Test func extractsSenderDomains() {
        let context = ContextBuilder.build(text: "Répondre à : no-reply@adaa.org", inputType: .message)
        #expect(context.senders.map(\.registrableDomain) == ["adaa.org"])
        #expect(context.links.isEmpty)
    }
}
