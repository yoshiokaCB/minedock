import Foundation
import XCTest
@testable import MinedockKit

/// ai-search-relevance タスク 3.1: 検索計画入力とモード別プロンプトの検証。
final class AIPromptCatalogSearchTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    func testNaturalLanguageModeUsesInterpretationSchemaAndInstructions() {
        let task = makeTask(mode: .naturalLanguage)

        XCTAssertTrue(task.systemPrompt.contains(#"{"queries":["string"],"keywords":["string"]"#))
        XCTAssertTrue(task.systemPrompt.contains(#""project":"string|null""#))
        XCTAssertTrue(task.systemPrompt.contains(#""status":"open|closed|any|ステータス名""#))
        XCTAssertTrue(task.systemPrompt.contains(#""assignee":"me|氏名|null""#))
        XCTAssertTrue(task.systemPrompt.contains(#""created_from":"yyyy-MM-dd|null""#))
        XCTAssertTrue(task.systemPrompt.contains(#""updated_to":"yyyy-MM-dd|null""#))
        XCTAssertTrue(task.systemPrompt.contains("相対日付"))
        XCTAssertTrue(task.systemPrompt.contains("基準日"))
        XCTAssertTrue(task.systemPrompt.contains("確信を持てない"))
        XCTAssertTrue(task.userContent.contains("2023-11-14"))
    }

    func testKeywordModeUsesQueriesOnlySchemaAndForbidsConditionFields() {
        let task = makeTask(mode: .keyword)
        let forbiddenFieldNames = [
            "keywords",
            "project",
            "status",
            "assignee",
            "created_from",
            "created_to",
            "updated_from",
            "updated_to",
        ]

        XCTAssertTrue(task.systemPrompt.contains(#"{"queries":["string"]}"#))
        XCTAssertTrue(task.systemPrompt.contains("絶対に出力しない"))
        for fieldName in forbiddenFieldNames {
            XCTAssertFalse(task.systemPrompt.contains(fieldName))
        }
        XCTAssertFalse(task.userContent.contains("基準日"))
    }

    func testBothModesIncludeQueryExpansionConstraints() {
        for mode in SearchInputMode.allCases {
            let task = makeTask(mode: mode)

            XCTAssertTrue(task.systemPrompt.contains("同義語"))
            XCTAssertTrue(task.systemPrompt.contains("英語・日本語双方"))
            XCTAssertTrue(task.systemPrompt.contains("重複するクエリ"))
            XCTAssertTrue(
                task.systemPrompt.contains("最大 \(AIInputBudget.searchQueryCandidateMaxCount) 本")
            )
            XCTAssertTrue(
                task.systemPrompt.contains(
                    "各クエリは \(AIInputBudget.candidateSearchQueryMaxCharacters) 文字以内"
                )
            )
            XCTAssertTrue(task.systemPrompt.contains("AND"))
            XCTAssertTrue(task.systemPrompt.contains("OR"))
            XCTAssertTrue(task.systemPrompt.contains("別のクエリ"))
            XCTAssertTrue(task.systemPrompt.contains("JSON のみ"))
        }
    }

    func testTaskConfigurationUsesModeSpecificKind() {
        for mode in SearchInputMode.allCases {
            let task = makeTask(mode: mode)

            XCTAssertEqual(task.kind, .searchPlanning(mode: mode))
            XCTAssertEqual(task.maxTokens, 1_024)
            XCTAssertEqual(task.temperature, 0.0)
        }
    }

    func testSearchPlanInputTruncatesOverLimitQueryInInitializer() {
        let original = String(repeating: "あ", count: AIInputBudget.searchQueryMaxCharacters + 1)
        let input = SearchPlanInput(
            query: original,
            mode: .naturalLanguage,
            referenceDate: referenceDate
        )

        XCTAssertEqual(input.query.count, AIInputBudget.searchQueryMaxCharacters)
        XCTAssertEqual(input.query, String(original.prefix(AIInputBudget.searchQueryMaxCharacters)))
        XCTAssertTrue(input.didTruncateQuery)
    }

    func testSearchPlanInputKeepsWithinLimitQuery() {
        let original = String(repeating: "あ", count: AIInputBudget.searchQueryMaxCharacters)
        let input = SearchPlanInput(
            query: original,
            mode: .keyword,
            referenceDate: referenceDate
        )

        XCTAssertEqual(input.query, original)
        XCTAssertFalse(input.didTruncateQuery)
        XCTAssertEqual(input.maxQueryCount, AIInputBudget.searchQueryCandidateMaxCount)
        XCTAssertEqual(
            input.maxQueryCharacters,
            AIInputBudget.candidateSearchQueryMaxCharacters
        )
    }

    private func makeTask(mode: SearchInputMode) -> AITask {
        AIPromptCatalog.searchPlan(
            SearchPlanInput(
                query: "認証 login エラー",
                mode: mode,
                referenceDate: referenceDate
            )
        )
    }
}
