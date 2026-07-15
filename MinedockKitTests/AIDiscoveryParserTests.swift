import XCTest
@testable import MinedockKit

/// ai-search-discovery タスク 2.2: JSON 抽出と構造化出力検証の検証。
final class AIDiscoveryParserTests: XCTestCase {
    func testExtractorFindsFirstJSONObjectAfterPreambleAndFence() {
        let response = """
        結果です。
        ```json
        {"value":"brace } in string","nested":{"ok":true}}
        ```
        後続説明 {"ignored":true}
        """

        let payload = AIJSONPayloadExtractor.extract(from: response)

        XCTAssertEqual(payload, #"{"value":"brace } in string","nested":{"ok":true}}"#)
    }

    func testSearchInterpretationParsesHintsAndValidDates() {
        let response = #"{"keywords":["認証","ログイン"],"project":"Backend","status":"open","assignee":"me","created_from":"2026-07-01","created_to":"2026-07-15","updated_from":null,"updated_to":null}"#

        let interpretation = SearchInterpretationParser.parse(response)

        XCTAssertEqual(interpretation?.keywords, ["認証", "ログイン"])
        XCTAssertEqual(interpretation?.projectNameHint, "Backend")
        XCTAssertEqual(interpretation?.statusHint, .open)
        XCTAssertEqual(interpretation?.assigneeHint, .me)
        XCTAssertEqual(interpretation?.createdRange?.from, "2026-07-01")
        XCTAssertEqual(interpretation?.createdRange?.to, "2026-07-15")
    }

    func testSearchInterpretationRejectsInvalidDateAndWrongType() {
        XCTAssertNil(SearchInterpretationParser.parse(#"{"keywords":{},"status":"open"}"#))
        XCTAssertNil(SearchInterpretationParser.parse(#"{"keywords":[],"status":"open","created_from":"2026-02-30"}"#))
        XCTAssertNil(SearchInterpretationParser.parse(#"{"keywords":[],"status":"open","created_from":"2026-07-15","created_to":"2026-07-01"}"#))
    }

    func testRelevanceRankingParsesFenceAndDropsInventedIDs() {
        let response = """
        ```json
        {"ranked":[{"id":1,"score":90,"reason":"一致"},{"id":999,"score":80,"reason":"捏造"}]}
        ```
        """

        let ranked = RelevanceRankingParser.parse(response, allowedIds: [1, 2])

        XCTAssertEqual(ranked, [RankedIssue(id: 1, score: 90, reason: "一致")])
    }

    func testRelevanceRankingRejectsWrongTypeAndOutOfRangeScore() {
        XCTAssertNil(RelevanceRankingParser.parse(#"{"ranked":"wrong"}"#, allowedIds: [1]))
        XCTAssertNil(RelevanceRankingParser.parse(#"{"ranked":[{"id":1,"score":101,"reason":"x"}]}"#, allowedIds: [1]))
    }

    func testDuplicateVerdictAllowsEmptyFindingsAndDropsInventedIDs() {
        XCTAssertEqual(
            DuplicateVerdictParser.parse(#"{"duplicates":[]}"#, allowedIds: [1]),
            DuplicateVerdict(findings: [])
        )

        let verdict = DuplicateVerdictParser.parse(
            #"{"duplicates":[{"id":1,"confidence":"high","reason":"同一"},{"id":9,"confidence":"low","reason":"捏造"}]}"#,
            allowedIds: [1]
        )
        XCTAssertEqual(
            verdict,
            DuplicateVerdict(findings: [
                DuplicateFinding(id: 1, confidence: .high, reason: "同一")
            ])
        )
    }

    func testDuplicateVerdictRejectsInvalidConfidenceAndWrongType() {
        XCTAssertNil(DuplicateVerdictParser.parse(#"{"duplicates":{}}"#, allowedIds: [1]))
        XCTAssertNil(DuplicateVerdictParser.parse(#"{"duplicates":[{"id":1,"confidence":"certain","reason":"x"}]}"#, allowedIds: [1]))
    }
}
