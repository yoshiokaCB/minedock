import XCTest
@testable import MinedockKit

final class SearchResultOrdererTests: XCTestCase {
    func testAllCandidatesMentioned() {
        let baseline = issues([1, 2, 3])
        let ranking = [
            ranked(2, score: 60),
            ranked(3, score: 90),
            ranked(1, score: 70)
        ]

        assertOrder([3, 1, 2], baseline: baseline, ranking: ranking)
    }

    func testOnlySomeCandidatesMentioned() {
        let baseline = issues([1, 2, 3, 4, 5])
        let ranking = [
            ranked(4, score: 70),
            ranked(2, score: 90)
        ]

        assertOrder([2, 4, 1, 3, 5], baseline: baseline, ranking: ranking)
    }

    func testNoCandidatesMentioned() {
        let baseline = issues([3, 1, 2])
        let ranking = [
            ranked(98, score: 100),
            ranked(99, score: 90)
        ]

        assertOrder([3, 1, 2], baseline: baseline, ranking: ranking)
    }

    func testEqualScoresKeepRankingOrder() {
        let baseline = issues([1, 2, 3, 4, 5])
        let ranking = [
            ranked(4, score: 80),
            ranked(2, score: 80),
            ranked(5, score: 80),
            ranked(1, score: 80)
        ]

        assertOrder([4, 2, 5, 1, 3], baseline: baseline, ranking: ranking)
    }

    func testEmptyRanking() {
        let baseline = issues([2, 3, 1])

        assertOrder([2, 3, 1], baseline: baseline, ranking: [])
    }

    func testUnknownAndDuplicateRankingIDsAreIgnored() {
        let baseline = issues([1, 2, 3, 4])
        let ranking = [
            ranked(99, score: 100),
            ranked(2, score: 60),
            ranked(2, score: 95),
            ranked(4, score: 80)
        ]

        assertOrder([4, 2, 1, 3], baseline: baseline, ranking: ranking)
    }

    private func assertOrder(
        _ expectedIDs: [Int],
        baseline: [Issue],
        ranking: [RankedIssue],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let result = SearchResultOrderer.apply(ranking: ranking, to: baseline)

        XCTAssertEqual(result.count, baseline.count, file: file, line: line)
        XCTAssertEqual(result.map(\.id), expectedIDs, file: file, line: line)
    }

    private func issues(_ IDs: [Int]) -> [Issue] {
        IDs.map {
            Issue(id: $0, subject: "Issue \($0)", description: "Description \($0)")
        }
    }

    private func ranked(_ id: Int, score: Int) -> RankedIssue {
        RankedIssue(id: id, score: score, reason: "Reason \(id)")
    }
}
