import XCTest

final class SearchRelevanceMetricsTests: XCTestCase {
    func testRecallWithEmptyExpectedReturnsZero() {
        XCTAssertEqual(
            SearchRelevanceMetrics.recall(expected: [], results: [1, 2, 3]),
            0
        )
        XCTAssertEqual(
            SearchRelevanceMetrics.precisionAtN(expected: [], results: [1, 2, 3]),
            0
        )
    }

    func testMetricsWithEmptyResultsReturnZero() {
        XCTAssertEqual(
            SearchRelevanceMetrics.recall(expected: [1, 2], results: []),
            0
        )
        XCTAssertEqual(
            SearchRelevanceMetrics.precisionAtN(expected: [1, 2], results: []),
            0
        )
    }

    func testPrecisionWhenNExceedsResultCountUsesResultCountAsDenominator() {
        XCTAssertEqual(
            SearchRelevanceMetrics.precisionAtN(
                expected: [2, 4],
                results: [1, 2, 3],
                n: 5
            ),
            1.0 / 3.0,
            accuracy: 0.000_001
        )
    }

    func testRecallUsesAllUniqueResultIDs() {
        XCTAssertEqual(
            SearchRelevanceMetrics.recall(
                expected: [2, 4, 6],
                results: [6, 2, 2, 9]
            ),
            2.0 / 3.0,
            accuracy: 0.000_001
        )
    }

    func testPrecisionDefaultsToFiveResults() {
        XCTAssertEqual(
            SearchRelevanceMetrics.precisionAtN(
                expected: [2, 5, 6],
                results: [1, 2, 3, 4, 5, 6]
            ),
            2.0 / 5.0,
            accuracy: 0.000_001
        )
    }
}
