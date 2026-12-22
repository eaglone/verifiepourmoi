import Foundation
import Testing
@testable import VerifiePourMoi

struct PhoneNumberTests {
    private let engine = RiskEngine()

    private func kinds(_ text: String) throws -> Set<SignalKind> {
        Set(try engine.analyze(text, inputType: .message).signals.map(\.kind))
    }

    @Test func normalizesFormats() {
        #expect(PhoneNumberAnalyzer.normalize("01 62 12 34 56") == "+33162123456")
        #expect(PhoneNumberAnalyzer.normalize("+33 (0)1 62 12 34 56") == "+33162123456")
        #expect(PhoneNumberAnalyzer.normalize("0033 1 62 12 34 56") == "+33162123456")
        #expect(PhoneNumberAnalyzer.normalize("12345") == nil)
    }

    @Test func detectsArcepTelemarketingRanges() {
        for prefix in ["01 62", "01 63", "02 70", "02 71", "03 77", "03 78", "04 24", "04 25", "05 68", "05 69", "09 48", "09 49"] {
            #expect(PhoneNumberAnalyzer.info(for: prefix + " 12 34 56")?.isTelemarketing == true, "\(prefix)")
        }
        #expect(PhoneNumberAnalyzer.info(for: "01 40 12 34 56")?.isTelemarketing == false)
        #expect(PhoneNumberAnalyzer.info(for: "06 12 34 56 78")?.isTelemarketing == false)
    }

    @Test func detectsPremiumAndForeignNumbers() {
        #expect(PhoneNumberAnalyzer.info(for: "08 99 12 34 56")?.isPremium == true)
        #expect(PhoneNumberAnalyzer.info(for: "08 05 12 34 56")?.isPremium == false)
        #expect(PhoneNumberAnalyzer.info(for: "+225 07 12 34 56 78")?.isSuspiciousInternational == true)
        #expect(PhoneNumberAnalyzer.info(for: "+44 20 7946 0958")?.isSuspiciousInternational == false)
    }

    @Test func numberAloneIsFlaggedButNotAlarming() throws {
        let result = try engine.analyze("01 62 12 34 56", inputType: .message)
        #expect(Set(result.signals.map(\.kind)).contains(.telemarketingNumber))
        #expect(result.score >= 20 && result.score < 45)
    }

    @Test func bankClaimFromTelemarketingNumberIsHighlySuspicious() throws {
        let result = try engine.analyze("Conseiller bancaire Crédit Agricole, opération suspecte sur votre compte, appel depuis 09 48 12 34 56", inputType: .message)
        #expect(Set(result.signals.map(\.kind)).contains(.posingFromTelemarketing))
        #expect(result.score >= 45)
    }

    @Test func foreignMissedCallAndPremiumCallback() throws {
        #expect(try kinds("Appel manqué de +225 07 12 34 56 78").contains(.internationalNumber))
        #expect(try kinds("Rappelez le 0899 12 34 56 pour votre colis").contains(.premiumNumber))
    }

    @Test func ordinaryNumbersAreNotFlagged() throws {
        #expect(try kinds("Rendez-vous demain, appelle-moi au 06 12 34 56 78").isEmpty)
    }
}
