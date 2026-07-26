import XCTest
@testable import MinedockKit

/// ai-search-relevance タスク 3.2: 検索計画の構造化出力検証。
final class SearchPlanParserTests: XCTestCase {
    func testEmptyQueriesReturnsValidInterpretation() {
        let plan = parseNaturalLanguage(
            #"{"queries":[],"keywords":["認証"],"status":"open"}"#
        )

        XCTAssertEqual(plan?.queries, [])
        XCTAssertEqual(plan?.interpretation?.keywords, ["認証"])
        XCTAssertEqual(plan?.interpretation?.statusHint, .open)
    }

    func testWhitespaceOnlyQueriesReturnsValidInterpretation() {
        let plan = parseNaturalLanguage(
            #"{"queries":["  ","\n\t"],"keywords":[],"status":"any"}"#
        )

        XCTAssertEqual(plan?.queries, [])
        XCTAssertNotNil(plan?.interpretation)
    }

    func testQueriesRemoveCaseInsensitiveDuplicatesKeepingFirst() {
        let plan = parseNaturalLanguage(
            #"{"queries":["Login Error","login error","LOGIN ERROR","認証"],"keywords":[]}"#
        )

        XCTAssertEqual(plan?.queries, ["Login Error", "認証"])
    }

    func testQueriesDropItemsBeyondCountLimit() {
        let plan = SearchPlanParser.parse(
            #"{"queries":["one","two","three","four"],"keywords":[]}"#,
            mode: .naturalLanguage,
            maxQueryCount: 3,
            maxQueryCharacters: 200
        )

        XCTAssertEqual(plan?.queries, ["one", "two", "three"])
    }

    func testInvalidInterpretationStillReturnsValidQueries() {
        let plan = parseNaturalLanguage(
            #"{"queries":["login"],"keywords":[],"created_from":"2026-02-30"}"#
        )

        XCTAssertEqual(plan?.queries, ["login"])
        XCTAssertNil(plan?.interpretation)
    }

    func testBrokenJSONReturnsNil() {
        let plan = parseNaturalLanguage(
            #"{"queries":["login"],"keywords":[],"status":"open""#
        )

        XCTAssertNil(plan)
    }

    func testKeywordModeNeverReturnsInterpretation() {
        let plan = SearchPlanParser.parse(
            #"{"queries":["login"],"keywords":["認証"],"status":"open"}"#,
            mode: .keyword,
            maxQueryCount: 5,
            maxQueryCharacters: 200
        )

        XCTAssertEqual(plan?.queries, ["login"])
        XCTAssertNil(plan?.interpretation)
    }

    func testQueriesNormalizeWhitespaceBeforeTruncation() {
        let plan = SearchPlanParser.parse(
            #"{"queries":["  alpha   beta  "],"keywords":[]}"#,
            mode: .naturalLanguage,
            maxQueryCount: 5,
            maxQueryCharacters: 8
        )

        XCTAssertEqual(plan?.queries, ["alpha be"])
    }

    func testMissingQueriesKeyStillReturnsInterpretation() {
        let plan = parseNaturalLanguage(#"{"keywords":["認証"],"status":"open"}"#)

        XCTAssertEqual(plan?.queries, [])
        XCTAssertEqual(plan?.interpretation?.keywords, ["認証"])
        XCTAssertEqual(plan?.interpretation?.statusHint, .open)
    }

    func testMalformedQueriesTypeStillReturnsInterpretation() {
        let plan = parseNaturalLanguage(#"{"queries":"認証","keywords":["認証"]}"#)

        XCTAssertEqual(plan?.queries, [])
        XCTAssertEqual(plan?.interpretation?.keywords, ["認証"])
    }

    private func parseNaturalLanguage(_ response: String) -> SearchQueryPlan? {
        SearchPlanParser.parse(
            response,
            mode: .naturalLanguage,
            maxQueryCount: 5,
            maxQueryCharacters: 200
        )
    }
}
