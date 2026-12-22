import Foundation
import Testing
@testable import VerifiePourMoi

struct AdPolicyTests {
    private let policy = AdPolicy()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func neverBeforeTheThirdAnalysis() {
        #expect(!policy.shouldShow(analysesSinceLastAd: 0, lastShown: nil, now: now, isAdFree: false))
        #expect(!policy.shouldShow(analysesSinceLastAd: 2, lastShown: nil, now: now, isAdFree: false))
        #expect(policy.shouldShow(analysesSinceLastAd: 3, lastShown: nil, now: now, isAdFree: false))
    }

    @Test func minimumIntervalBetweenTwoAds() {
        let oneMinuteAgo = now.addingTimeInterval(-60)
        let threeMinutesAgo = now.addingTimeInterval(-180)
        #expect(!policy.shouldShow(analysesSinceLastAd: 5, lastShown: oneMinuteAgo, now: now, isAdFree: false))
        #expect(policy.shouldShow(analysesSinceLastAd: 5, lastShown: threeMinutesAgo, now: now, isAdFree: false))
    }

    @Test func purchaseRemovesAdsForever() {
        #expect(!policy.shouldShow(analysesSinceLastAd: 100, lastShown: nil, now: now, isAdFree: true))
    }

    @Test func counterResetsAfterAnAdAndSurvivesRelaunch() throws {
        let suite = "AdPolicyTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AdFrequencyStore(defaults: defaults)
        store.recordAnalysis(); store.recordAnalysis(); store.recordAnalysis()
        #expect(AdFrequencyStore(defaults: defaults).analysesSinceLastAd == 3)
        store.recordAdShown(at: now)
        #expect(store.analysesSinceLastAd == 0)
        #expect(store.lastShown == now)
    }
}
