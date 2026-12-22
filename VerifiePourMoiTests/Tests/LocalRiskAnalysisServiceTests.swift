import Testing
@testable import VerifiePourMoi

struct LocalRiskAnalysisServiceTests {
    private let service = LocalRiskAnalysisService()

    @Test func normalMessage() async throws {
        let result = try await service.analyze("Salut, on se retrouve dimanche à 15 h chez moi ?", inputType: .message)
        #expect(result.score == 0)
        #expect(result.level == .noObviousSignal)
        #expect(result.explanation.contains("ne signifie pas"))
    }

    @Test func fakeParcelPayment() async throws {
        let result = try await service.analyze("Votre colis est bloqué. Payez 1,99 € de frais maintenant : https://livraison-exemple.fr", inputType: .message)
        #expect(result.signals.contains { $0.kind == .delivery })
        #expect(result.signals.contains { $0.kind == .payment })
        #expect(result.score >= 45)
    }

    /// Une demande de code dans un contexte bancaire est désormais « critique » (kind .bankCode).
    @Test func fakeBankAdviserRequestsCode() async throws {
        let result = try await service.analyze("Votre conseiller bancaire : votre compte est bloqué. Donnez le code de validation immédiatement.", inputType: .message)
        #expect(result.signals.contains { $0.kind == .fakeBanker })
        #expect(result.signals.contains { $0.kind == .bankCode })
        #expect(result.level == .highRisk)
    }

    @Test func childWithNewNumber() async throws {
        let result = try await service.analyze("Maman, c'est moi. J'ai changé de numéro, mon téléphone est cassé.", inputType: .message)
        #expect(result.signals.contains { $0.kind == .changedNumber })
    }

    @Test func shortenedLinkAlone() async throws {
        let result = try await service.analyze("https://bit.ly/abc123", inputType: .url)
        #expect(result.signals.map(\.kind) == [.shortURL])
        #expect(result.level == .caution)
    }

    @Test func multipleCriticalSignalsStayCapped() async throws {
        let result = try await service.analyze("Urgent ! Votre conseiller bancaire demande votre mot de passe, votre carte bancaire et un coupon PCS. Installez AnyDesk : https://bit.ly/a", inputType: .message)
        #expect(result.score == 100)
        #expect(result.level == .highRisk)
        #expect(Set(result.signals.map(\.kind)).count == result.signals.count)
    }

    @Test func emptyText() async throws {
        let result = try await service.analyze("", inputType: .message)
        #expect(result.score == 0)
        #expect(result.signals.isEmpty)
    }

    @Test func officialAddressIsNotAutomaticallyDangerous() async throws {
        let result = try await service.analyze("https://www.service-public.fr", inputType: .url)
        #expect(result.score == 0)
        #expect(result.level == .noObviousSignal)
    }

    @Test func detectedSignalNeverClaimsNone() async throws {
        let result = try await service.analyze("Urgent, répondez sans délai.", inputType: .message)
        #expect(!result.signals.isEmpty)
        #expect(result.level != .noObviousSignal)
    }

    @Test func repeatedSignalCountedOnce() async throws {
        let result = try await service.analyze("Urgent, urgent, urgent, agissez immédiatement.", inputType: .message)
        #expect(result.signals.filter { $0.kind == .urgency }.count == 1)
        #expect((0...100).contains(result.score))
    }
}
