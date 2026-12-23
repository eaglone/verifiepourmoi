import Foundation
import Testing
@testable import VerifiePourMoi

/// Les entrées envoyées à CallKit doivent être strictement croissantes et sans doublon :
/// sinon iOS refuse l'extension (« données non valides »).
struct CallDirectoryEntriesTests {
    private func blocking(_ numbers: [Int64]) -> [Int64] {
        var result: [Int64] = []
        SharedCallData.forEachBlockingEntry(numbers) { result.append($0) }
        return result
    }

    private func identification(_ reported: [Int64], ranges: Bool) -> [(Int64, String)] {
        var result: [(Int64, String)] = []
        SharedCallData.forEachIdentificationEntry(reported: reported, includeTelemarketingRanges: ranges) {
            result.append(($0, $1))
        }
        return result
    }

    @Test func blockingEntriesAreSortedUniqueAndValid() {
        let entries = blocking([33612345678, 33100000000, 33612345678, 0, -5, 1_000_000_000_000_000])
        #expect(entries == [33100000000, 33612345678])
    }

    @Test func blockingEntriesOfEmptyListAreEmpty() {
        #expect(blocking([]).isEmpty)
    }

    @Test func identificationWithoutRangesKeepsOnlyReportedNumbers() {
        let entries = identification([33700000002, 33700000001, 33700000001], ranges: false)
        #expect(entries.map(\.0) == [33700000001, 33700000002])
        #expect(entries.allSatisfy { $0.1 == SharedCallData.reportedLabel })
    }

    @Test func reportedNumbersAroundRangesStayStrictlyAscending() {
        guard let first = TelemarketingRanges.internationalRanges.first else {
            Issue.record("Aucune tranche de démarchage")
            return
        }
        let inside = first.lowerBound + 10
        let reported = [first.lowerBound - 1, first.lowerBound, inside, first.upperBound, first.upperBound + 1, 33999999999]
        let entries = identification(reported, ranges: true)
        let numbers = entries.map(\.0)
        #expect(zip(numbers, numbers.dropFirst()).allSatisfy { $0 < $1 })
        let labels = Dictionary(uniqueKeysWithValues: entries.filter { reported.contains($0.0) }.map { ($0.0, $0.1) })
        #expect(labels[inside] == SharedCallData.reportedLabel)
        #expect(labels[first.lowerBound - 1] == SharedCallData.reportedLabel)
        #expect(labels[33999999999] == SharedCallData.reportedLabel)
    }

    @Test func rangesCountMatchesWhenNothingIsReported() {
        let expected = TelemarketingRanges.internationalRanges.reduce(0) { $0 + $1.count }
        var count = 0
        var last: Int64 = 0
        var ordered = true
        SharedCallData.forEachIdentificationEntry(reported: [], includeTelemarketingRanges: true) { number, _ in
            if number <= last { ordered = false }
            last = number
            count += 1
        }
        #expect(count == expected)
        #expect(ordered)
    }
}
