import Foundation
import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 2.3: プロンプトカタログと入力バジェットの検証。
final class AIPromptCatalogTests: XCTestCase {
    func testAllPromptsContainLanguageFollowingInstruction() {
        let issueInput = IssueSummaryInput(
            subject: "ログインできない",
            description: "ユーザーがログインできない。",
            journals: [sampleJournal(notes: "調査を開始しました。")]
        )
        let updateInput = UpdateSummaryInput(
            subject: "ログインできない",
            journals: [sampleJournal(notes: "認証エラーを確認しました。")]
        )
        let tasks = [
            AIPromptCatalog.proofread(text: "文章を校正して。"),
            AIPromptCatalog.rewrite(text: "文章を書き換えて。", style: .polite),
            AIPromptCatalog.rewrite(text: "文章を書き換えて。", style: .concise),
            AIPromptCatalog.paraphrase(text: "文章を言い換えて。"),
            AIPromptCatalog.issueSummary(issueInput),
            AIPromptCatalog.updateSummary(updateInput),
            AIPromptCatalog.issueDraft(brief: "通知メールが届かない")
        ]

        for task in tasks {
            XCTAssertTrue(
                task.systemPrompt.contains("原文の主たる言語に追従して出力してください。"),
                "Missing language instruction in \(task.kind)"
            )
        }
    }

    func testIssueDraftPromptContainsOutputFormatInstruction() {
        let task = AIPromptCatalog.issueDraft(brief: "一覧画面の検索が遅い")

        XCTAssertEqual(task.kind, .issueDraft)
        XCTAssertTrue(task.systemPrompt.contains("1行目は `件名: ...`"))
        XCTAssertTrue(task.systemPrompt.contains("次の行に区切り `---`"))
        XCTAssertTrue(task.systemPrompt.contains("説明文(背景・やること・完了条件)"))
        XCTAssertEqual(task.maxTokens, 2_048)
    }

    func testMaxTokenGuidelinesAreApplied() {
        XCTAssertEqual(AIPromptCatalog.proofread(text: "a").maxTokens, 4_096)
        XCTAssertEqual(AIPromptCatalog.rewrite(text: "a", style: .polite).maxTokens, 4_096)
        XCTAssertEqual(AIPromptCatalog.paraphrase(text: "a").maxTokens, 4_096)

        let issueInput = IssueSummaryInput(subject: "s", description: "d", journals: [])
        let updateInput = UpdateSummaryInput(subject: "s", journals: [])
        XCTAssertEqual(AIPromptCatalog.issueSummary(issueInput).maxTokens, 2_048)
        XCTAssertEqual(AIPromptCatalog.updateSummary(updateInput).maxTokens, 2_048)
    }

    func testInputBudgetDefaultsToFortyThousandCharacters() {
        XCTAssertEqual(AIInputBudget().maxCharacters, 40_000)
    }

    func testInputBudgetTrimsOldJournalsAndReportsOmission() throws {
        let old = sampleJournal(notes: "old-1 " + String(repeating: "a", count: 80))
        let middle = sampleJournal(notes: "old-2 " + String(repeating: "b", count: 80))
        let newest = sampleJournal(notes: "newest " + String(repeating: "c", count: 80))
        let budget = AIInputBudget(maxCharacters: 190)

        let result = budget.apply(
            subject: "件名",
            description: "説明",
            journals: [old, middle, newest]
        )

        XCTAssertEqual(result.journals, [newest])
        XCTAssertEqual(result.omittedJournalCount, 2)
        XCTAssertTrue(try XCTUnwrap(result.omissionNotice).contains("省略"))
    }

    func testIssueSummaryPromptStatesOmissionWhenBudgetTrimsInput() {
        let input = IssueSummaryInput(
            subject: "件名",
            description: "説明",
            journals: [
                sampleJournal(notes: "old-1 " + String(repeating: "a", count: 80)),
                sampleJournal(notes: "old-2 " + String(repeating: "b", count: 80)),
                sampleJournal(notes: "newest " + String(repeating: "c", count: 80))
            ]
        )

        let task = AIPromptCatalog.issueSummary(
            input,
            budget: AIInputBudget(maxCharacters: 190)
        )

        XCTAssertTrue(task.userContent.contains("省略"))
        XCTAssertTrue(task.userContent.contains("古いジャーナル 2 件"))
        XCTAssertTrue(task.userContent.contains("newest"))
        XCTAssertFalse(task.userContent.contains("old-1"))
        XCTAssertFalse(task.userContent.contains("old-2"))
    }

    func testPromptGenerationIsDeterministic() {
        let input = IssueSummaryInput(
            subject: "件名",
            description: "説明",
            journals: [sampleJournal(notes: "コメント")]
        )

        let first = AIPromptCatalog.issueSummary(input)
        let second = AIPromptCatalog.issueSummary(input)

        XCTAssertEqual(first, second)
    }

    private func sampleJournal(notes: String) -> JournalExcerpt {
        JournalExcerpt(
            authorName: "Alice",
            createdOn: Date(timeIntervalSince1970: 1_700_000_000),
            notes: notes
        )
    }
}
