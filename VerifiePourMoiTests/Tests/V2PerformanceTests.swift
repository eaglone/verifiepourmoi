import Foundation
import Testing
@testable import VerifiePourMoi

/// Mesures de performance du moteur V2 (simulateur : ordres de grandeur, à confirmer sur un iPhone réel).
struct V2PerformanceTests {
    private func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    @Test func rulesLoadAndCompileTime() throws {
        let url = try #require(Bundle.main.url(forResource: "rules-v2", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let clock = ContinuousClock()
        var engine: V2Engine?
        let elapsed = try clock.measure {
            engine = V2Engine(rules: try V2RulesValidator.decode(data))
        }
        let ms = milliseconds(elapsed)
        print("V2 PERF chargement + validation + compilation des règles : \(ms) ms")
        #expect(engine != nil)
        #expect(ms < 2000, "Le chargement des règles ne doit pas retarder l'ouverture de l'app")
    }

    @Test func analysisLatencyOverTheCommonCorpus() throws {
        let engine = try V2ParityTests.loadEngine()
        let cases = try #require(try V2ParityTests.testData("test-cases")["cases"] as? [[String: Any]])
        let clock = ContinuousClock()
        var samples: [Double] = []
        for c in cases {
            let input = V2ParityTests.input(from: c)
            samples.append(milliseconds(clock.measure { _ = engine.analyze(input) }))
        }
        samples.sort()
        func percentile(_ p: Double) -> Double { samples[min(samples.count - 1, Int(Double(samples.count) * p))] }
        print("V2 PERF analyse sur \(samples.count) cas — P50 \(percentile(0.5)) ms · P95 \(percentile(0.95)) ms · max \(samples.last ?? 0) ms")
        #expect(percentile(0.95) < 250, "P95 d'analyse trop élevé pour une utilisation interactive")
    }

    @Test func aVeryLongDigitRunCannotFreezeTheAnalysis() throws {
        let engine = try V2ParityTests.loadEngine()
        let clock = ContinuousClock()
        for text in [String(repeating: "1", count: 9_000), "gagnez " + String(repeating: "7", count: 9_000), String(repeating: "12 ", count: 3_000)] {
            let ms = milliseconds(clock.measure { _ = engine.analyze(V2Input(text: text, channel: "sms")) })
            print("V2 PERF suite de chiffres (\(text.count) car.) : \(ms) ms")
            #expect(ms < 1000, "Une longue suite de chiffres ne doit pas bloquer l'analyse")
        }
        #expect(V2Normalizer.capDigitRuns(String(repeating: "5", count: 100)).count == 40)
        #expect(V2Normalizer.capDigitRuns("IBAN FR7612345678901234567890123 ok") == "IBAN FR7612345678901234567890123 ok")
    }

    @Test func largeInputStaysBounded() throws {
        let engine = try V2ParityTests.loadEngine()
        let sentence = "Bonjour, votre colis est en attente, réglez 1,99 € sur http://colis-suivi.example.top/abc avant ce soir. "
        let text = String(repeating: sentence, count: 400) // > 10 000 caractères : tronqué par les règles
        let clock = ContinuousClock()
        let output = engine.analyze(V2Input(text: text, channel: "sms"))
        let ms = milliseconds(clock.measure { _ = engine.analyze(V2Input(text: text, channel: "sms")) })
        print("V2 PERF entrée de \(text.count) caractères : \(ms) ms")
        #expect(output.truncated)
        #expect(ms < 2000)
    }
}
