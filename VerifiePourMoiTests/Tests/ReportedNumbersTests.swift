import CryptoKit
import Foundation
import Testing
@testable import VerifiePourMoi

private final class PhoneMemoryStorage: RulesStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    func load() -> Data? { lock.lock(); defer { lock.unlock() }; return data }
    func save(_ data: Data) { lock.lock(); defer { lock.unlock() }; self.data = data }
}

/// Numéros signalés : lecture du document signé, recherche locale, score et préparation de la liste pour l'extension d'appels.
struct ReportedNumbersTests {
    private func document(key: Curve25519.Signing.PrivateKey, phones: [String]) throws -> Data {
        let now = Int64(Date().timeIntervalSince1970)
        let payload: JSONValue = .object([
            "version": .string("2026.12.1"),
            "generatedAt": .integer(now),
            "expiresAt": .integer(now + 3_600),
            "domains": .array([]),
            "phones": .array(phones.map { phone in
                .object([
                    "phoneNumber": .string(phone), "threatType": .string("fraud"),
                    "confidence": .integer(90), "lastSeenAt": .string("2026-12-21T12:00:00.000Z")
                ])
            })
        ])
        let canonical = CanonicalJSON.canonicalData(payload)
        let signature = try key.signature(for: canonical).base64EncodedString()
        return CanonicalJSON.canonicalData(.object([
            "apiVersion": .string("1"), "version": .string("2026.12.1"),
            "checksum": .string(Hashing.sha256Hex(canonical)),
            "signature": .string(signature), "payload": payload,
            "publishedAt": .string("2026-12-21T12:00:00.000Z")
        ]))
    }

    @Test func signedPhonesAreKeptAndFoundLocally() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let cache = ThreatCacheService(publicKey: key.publicKey, storage: PhoneMemoryStorage())
        _ = try await cache.install(document(key: key, phones: ["+33612345678", "+2250712345678"]))
        #expect(await cache.lookup(phoneNumber: "+33612345678")?.threatType == "fraud")
        #expect(await cache.lookup(phoneNumber: "+33699999999") == nil)
    }

    @Test func duplicatePhonesAreRejected() throws {
        let key = Curve25519.Signing.PrivateKey()
        let data = try document(key: key, phones: ["+33612345678", "+33612345678"])
        #expect(throws: RulesPayloadError.self) { try ThreatSnapshotDecoder.decode(data, publicKey: key.publicKey) }
    }

    @Test func reportedNumberRaisesScoreAndNeverLowersIt() throws {
        let base = try RiskEngine().analyze("Appel du 06 12 34 56 78", inputType: .message)
        let entry = ThreatPhoneEntry(phoneNumber: "+33612345678", threatType: "fraud", confidence: 90)
        let raised = ReputationScoring.applyReportedNumbers([entry], to: base)
        #expect(raised.score >= base.score + 25)
        #expect(raised.signals.contains { $0.kind == .reportedNumber })
        #expect(ReputationScoring.applyReportedNumbers([], to: base).score == base.score)
    }

    @Test func phonesToLookUpAreBoundedAndNormalized() {
        let text = (10...30).map { "06 12 34 56 \($0)" }.joined(separator: " ")
        let phones = ReputationScoring.phonesToLookUp(in: text)
        #expect(phones.count == ReputationScoring.maxPhonesPerAnalysis)
        #expect(phones.allSatisfy { $0.hasPrefix("+33") })
    }

    @Test func sharedListIsSortedUniqueAndValid() {
        #expect(SharedCallData.normalized([33_612_345_678, 33_100_000_000, 33_612_345_678, -5, 0]) == [33_100_000_000, 33_612_345_678])
    }

    @Test func telemarketingRangesAreAscendingAndDisjoint() {
        let ranges = TelemarketingRanges.internationalRanges
        #expect(ranges.count == 12)
        #expect(ranges.first?.lowerBound == 33_162_000_000)
        for (previous, next) in zip(ranges, ranges.dropFirst()) {
            #expect(previous.upperBound < next.lowerBound)
        }
        #expect(ranges.allSatisfy { $0.count == 1_000_000 })
    }
}
