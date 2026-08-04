import Foundation
import XCTest
@testable import MinedockKit

/// ai-search-discovery タスク 2.1: 送信入力上限とプロンプト規約の検証。
final class AIPromptCatalogDiscoveryTests: XCTestCase {
    func testSearchPlanQueryIsTruncatedAtTwoThousandCharactersAndPromptNotesOmission() {
        let input = SearchPlanInput(
            query: String(repeating: "あ", count: 2_100),
            mode: .naturalLanguage,
            referenceDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let task = AIPromptCatalog.searchPlan(input)

        XCTAssertEqual(input.query.count, 2_000)
        XCTAssertTrue(task.userContent.contains("省略"))
        XCTAssertEqual(task.kind, .searchPlanning(mode: .naturalLanguage))
        XCTAssertEqual(task.maxTokens, 1_024)
    }

    func testRelatedInputCapsDescriptionCandidatesAndExcerpts() {
        let candidates = (1...25).map {
            DiscoveryCandidate(
                id: $0,
                title: "候補\($0)",
                excerpt: String(repeating: "x", count: 350)
            )
        }
        let input = RelatedRankingInput(
            targetSubject: "対象",
            targetDescription: String(repeating: "d", count: 4_100),
            candidates: candidates
        )

        let task = AIPromptCatalog.relatedIssuesRanking(input)

        XCTAssertEqual(input.targetDescription.count, 4_000)
        XCTAssertEqual(input.candidates.count, 20)
        XCTAssertTrue(input.candidates.allSatisfy { $0.excerpt.count == 300 })
        XCTAssertTrue(task.userContent.contains("候補 5 件"))
        XCTAssertTrue(task.userContent.contains("説明文の後半"))
        XCTAssertTrue(task.systemPrompt.contains("JSON のみ"))
        XCTAssertTrue(task.systemPrompt.contains("コードフェンス"))
        XCTAssertTrue(task.systemPrompt.contains("抜粋"))
    }

    func testDuplicatePromptUsesStructuredOutputContract() {
        let task = AIPromptCatalog.duplicateDetection(
            DuplicateDetectionInput(
                draftSubject: "ログインできない",
                draftDescription: "認証エラー",
                candidates: [DiscoveryCandidate(id: 1, title: "既存", excerpt: "同じエラー")]
            )
        )

        XCTAssertEqual(task.kind, .duplicateDetection)
        XCTAssertTrue(task.systemPrompt.contains(#""duplicates""#))
        XCTAssertEqual(task.temperature, 0.0)
    }

    func testProjectSummaryUsesOnlyCappedDigestsAndLanguageInstruction() {
        let digests = (1...25).map {
            AggregateIssueDigest(id: $0, subject: "Issue \($0)", statusName: "New", updatedOn: nil)
        }
        let input = ProjectSummaryInput(
            projectName: "Alpha",
            totalIssueCount: 25,
            statusDistribution: [StatusCount(statusName: "New", count: 25)],
            recentIssues: digests,
            highPriorityOpenIssues: digests
        )

        let task = AIPromptCatalog.projectSummary(input)

        XCTAssertEqual(input.recentIssues.count, 20)
        XCTAssertEqual(input.highPriorityOpenIssues.count, 15)
        XCTAssertTrue(task.userContent.contains("省略"))
        XCTAssertTrue(task.systemPrompt.contains("対象チケット群の主たる言語"))
        XCTAssertEqual(task.maxTokens, 2_048)
    }
}
