import SwiftData
import XCTest
@testable import VerifiePourMoi

/// Tests de performance. `measure` enregistre les durées (comparables entre exécutions dans Xcode) ;
/// les `XCTAssertLessThan` sont volontairement très larges : ils détectent une régression de plusieurs
/// ordres de grandeur sans dépendre de la vitesse d'une machine précise.
final class V2EnginePerformanceTests: XCTestCase {
    /// Adaptateur : garde les appels `engine.analyze(texte, inputType:)` des mesures ci-dessous.
    private struct Engine {
        let v2: V2Engine
        @discardableResult
        func analyze(_ text: String, inputType: InputType) throws -> V2Output {
            v2.analyze(V2Input(text: text, channel: "sms"))
        }
    }

    private var engine: Engine!

    override func setUpWithError() throws {
        engine = Engine(v2: try V2ParityTests.loadEngine())
    }

    private let shortMessage = "Votre colis est bloqué. Payez 1,99 € de frais maintenant : https://livraison-exemple.fr"
    private let longText = String(repeating: "Bonjour, voici un message ordinaire qui parle de la vie de tous les jours et de rendez-vous. ", count: 110)
    private let fiftyURLs = (0..<50).map { "https://site\($0).example.com/page/\($0)" }.joined(separator: " ")

    private func milliseconds(_ work: () throws -> Void) rethrows -> Double {
        let start = ContinuousClock.now
        try work()
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    func testShortMessage() throws {
        measure {
            for _ in 0..<100 { _ = try? engine.analyze(shortMessage, inputType: .message) }
        }
        let single = try milliseconds { _ = try engine.analyze(shortMessage, inputType: .message) }
        XCTAssertLessThan(single, 100, "Un message court doit rester quasi instantané")
    }

    func testTenThousandCharacters() throws {
        XCTAssertGreaterThanOrEqual(longText.count, 10_000)
        measure {
            _ = try? engine.analyze(longText, inputType: .message)
        }
        let single = try milliseconds { _ = try engine.analyze(longText, inputType: .message) }
        XCTAssertLessThan(single, 500)
    }

    func testFiftyURLs() throws {
        measure {
            _ = try? engine.analyze(fiftyURLs, inputType: .message)
        }
        let single = try milliseconds { _ = try engine.analyze(fiftyURLs, inputType: .message) }
        XCTAssertLessThan(single, 500)
    }

    /// Un texte doublé ne doit pas coûter beaucoup plus que le double : pas de comportement quadratique.
    func testCostGrowsRoughlyLinearly() throws {
        let single = try milliseconds { for _ in 0..<5 { _ = try engine.analyze(longText, inputType: .message) } }
        let double = try milliseconds { for _ in 0..<5 { _ = try engine.analyze(longText + longText, inputType: .message) } }
        XCTAssertLessThan(double, max(single * 8, 50))
    }

    @MainActor
    func testLargeHistoryLoad() throws {
        let container = try ModelContainer(for: SavedAnalysis.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let sample = AnalysisResult(inputType: .message, text: String(repeating: "Texte d'exemple pour l'historique. ", count: 30), score: 42, signals: [], actions: [])
        for index in 0..<5_000 {
            let item = SavedAnalysis(result: sample)
            item.date = Date(timeIntervalSince1970: Double(index))
            context.insert(item)
        }
        try context.save()

        var descriptor = FetchDescriptor<SavedAnalysis>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 50
        descriptor.propertiesToFetch = [\.date, \.riskLevelRaw, \.shortExcerpt, \.isFavorite, \.score]

        var page: [SavedAnalysis] = []
        measure {
            page = (try? context.fetch(descriptor)) ?? []
        }
        XCTAssertEqual(page.count, 50)
        XCTAssertEqual(page.first?.date, Date(timeIntervalSince1970: 4_999))
        let elapsed = try milliseconds { _ = try context.fetch(descriptor) }
        XCTAssertLessThan(elapsed, 1_000)
    }

    @MainActor
    func testShortExcerptIsBounded() {
        let long = String(repeating: "mot ", count: 1_000)
        let excerpt = SavedAnalysis.makeShortExcerpt(from: long)
        XCTAssertLessThanOrEqual(excerpt.count, SavedAnalysis.shortExcerptLength)
        XCTAssertFalse(excerpt.contains("\n"))
    }
}
