import XCTest
@testable import MinedockKit

final class SearchCandidateMergerTests: XCTestCase {
    func testEmptyInput() {
        let result = SearchCandidateMerger.merge([], limit: 10)

        XCTAssertEqual(
            result,
            MergedCandidates(
                orderedIDs: [],
                votesByID: [:],
                didTruncate: false,
                totalCandidateCount: 0
            )
        )
    }

    func testAllQueriesReturnZeroResults() {
        let input = [
            QueryCandidateResult(query: "authentication", candidateIDs: []),
            QueryCandidateResult(query: "login", candidateIDs: [])
        ]

        let result = SearchCandidateMerger.merge(input, limit: 10)

        XCTAssertEqual(result.orderedIDs, [])
        XCTAssertEqual(result.votesByID, [:])
        XCTAssertFalse(result.didTruncate)
        XCTAssertEqual(result.totalCandidateCount, 0)
    }

    func testZeroCandidatePoolLimit() {
        let input = [
            QueryCandidateResult(query: "authentication", candidateIDs: [1, 2])
        ]

        let result = SearchCandidateMerger.merge(input, limit: 0)

        XCTAssertEqual(result.orderedIDs, [])
        XCTAssertEqual(result.votesByID, [:])
        XCTAssertTrue(result.didTruncate)
        XCTAssertEqual(result.totalCandidateCount, 2)
    }

    func testEqualVotesUseBestRankThenTicketID() {
        let input = [
            QueryCandidateResult(query: "first", candidateIDs: [40, 30, 20, 10]),
            QueryCandidateResult(query: "second", candidateIDs: [20, 10, 40, 30])
        ]

        let result = SearchCandidateMerger.merge(input, limit: 10)

        XCTAssertEqual(result.orderedIDs, [20, 40, 10, 30])
        XCTAssertEqual(result.votesByID, [10: 2, 20: 2, 30: 2, 40: 2])
        XCTAssertFalse(result.didTruncate)
        XCTAssertEqual(result.totalCandidateCount, 4)
    }

    func testDuplicateIDWithinOneQueryCountsAsOneVote() {
        let input = [
            QueryCandidateResult(query: "first", candidateIDs: [7, 7, 8]),
            QueryCandidateResult(query: "second", candidateIDs: [8])
        ]

        let result = SearchCandidateMerger.merge(input, limit: 10)

        XCTAssertEqual(result.orderedIDs, [8, 7])
        XCTAssertEqual(result.votesByID, [7: 1, 8: 2])
        XCTAssertFalse(result.didTruncate)
        XCTAssertEqual(result.totalCandidateCount, 2)
    }

    func testTruncatesCandidatesBeyondPoolLimit() {
        let input = [
            QueryCandidateResult(query: "first", candidateIDs: [3, 2, 1]),
            QueryCandidateResult(query: "second", candidateIDs: [2, 3, 4])
        ]

        let result = SearchCandidateMerger.merge(input, limit: 2)

        XCTAssertEqual(result.orderedIDs, [2, 3])
        XCTAssertEqual(result.votesByID, [2: 2, 3: 2])
        XCTAssertTrue(result.didTruncate)
        XCTAssertEqual(result.totalCandidateCount, 4)
    }

    func testSameInputProducesIdenticalResult() {
        let input = [
            QueryCandidateResult(query: "first", candidateIDs: [5, 3, 1]),
            QueryCandidateResult(query: "second", candidateIDs: [3, 5, 2])
        ]

        let first = SearchCandidateMerger.merge(input, limit: 3)
        let second = SearchCandidateMerger.merge(input, limit: 3)

        XCTAssertEqual(first, second)
    }
}
