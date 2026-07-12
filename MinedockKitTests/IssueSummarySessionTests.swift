import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 6.1: チケット要約/差分要約セッションの検証。
@MainActor
final class IssueSummarySessionTests: XCTestCase {
    func testDefaultRangeUsesPreviousViewedAt() {
        let previousViewedAt = Date(timeIntervalSince1970: 200)
        let session = IssueSummarySession(
            issue: issue(),
            previousViewedAt: previousViewedAt,
            service: SessionAIServiceMock()
        )

        XCTAssertEqual(session.selectedRange, .sinceLastViewed(previousViewedAt))
    }

    func testFullSummaryRejectsIssueWithoutDescriptionOrCommentNotes() async {
        let service = SessionAIServiceMock(plans: [.fragments(["unused"])])
        let session = IssueSummarySession(
            issue: issue(
                description: " \n ",
                journals: [
                    journal(id: 1, notes: ""),
                    journal(id: 2, notes: "  \n ")
                ]
            ),
            previousViewedAt: nil,
            service: service
        )

        await session.run(.fullSummary)

        XCTAssertEqual(session.validationMessage, "要約対象がありません。説明文またはコメントがあるチケットで実行してください。")
        XCTAssertEqual(session.phase, .idle)
        let streamCallCount = await service.streamCallCount
        XCTAssertEqual(streamCallCount, 0)
    }

    func testUpdateSummaryRejectsRangeWithoutTargetJournals() async {
        let service = SessionAIServiceMock(plans: [.fragments(["unused"])])
        let viewedAt = Date(timeIntervalSince1970: 200)
        let originalIssue = issue(journals: [
            journal(id: 1, notes: "古いコメント", createdOn: Date(timeIntervalSince1970: 100)),
            journal(id: 2, notes: "  ", createdOn: Date(timeIntervalSince1970: 300))
        ])
        let session = IssueSummarySession(
            issue: originalIssue,
            previousViewedAt: viewedAt,
            service: service
        )

        await session.run(.updates(.sinceLastViewed(viewedAt)))

        XCTAssertEqual(session.validationMessage, "対象期間に更新がありません。")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(session.selectedRange, .sinceLastViewed(viewedAt))
        let streamCallCount = await service.streamCallCount
        XCTAssertEqual(streamCallCount, 0)
        XCTAssertEqual(originalIssue, issue(journals: [
            journal(id: 1, notes: "古いコメント", createdOn: Date(timeIntervalSince1970: 100)),
            journal(id: 2, notes: "  ", createdOn: Date(timeIntervalSince1970: 300))
        ]))
    }

    func testFullSummaryExtractsDescriptionAndNonEmptyJournals() async {
        let service = SessionAIServiceMock(plans: [.fragments(["要約"])])
        let originalIssue = issue(
            subject: "ログインできない",
            description: "  説明本文  ",
            journals: [
                journal(id: 1, author: User(id: 1, name: "Alice"), notes: "調査開始"),
                journal(id: 2, author: User(id: 2, name: "Bob"), notes: "  ")
            ]
        )
        let session = IssueSummarySession(
            issue: originalIssue,
            previousViewedAt: nil,
            service: service
        )

        await session.run(.fullSummary)

        let streamedTasks = await service.streamedTasks
        let task = streamedTasks.first
        XCTAssertEqual(task?.kind, .issueSummary)
        XCTAssertTrue(task?.userContent.contains("ログインできない") == true)
        XCTAssertTrue(task?.userContent.contains("説明本文") == true)
        XCTAssertTrue(task?.userContent.contains("Alice") == true)
        XCTAssertTrue(task?.userContent.contains("調査開始") == true)
        XCTAssertFalse(task?.userContent.contains("Bob") == true)
        XCTAssertEqual(session.phase, .completed(text: "要約"))
        XCTAssertEqual(originalIssue, issue(
            subject: "ログインできない",
            description: "  説明本文  ",
            journals: [
                journal(id: 1, author: User(id: 1, name: "Alice"), notes: "調査開始"),
                journal(id: 2, author: User(id: 2, name: "Bob"), notes: "  ")
            ]
        ))
    }

    func testUpdateSummaryUsesSelectedRangeAndFiltersOldOrEmptyNotes() async {
        let service = SessionAIServiceMock(plans: [.fragments(["差分要約"])])
        let viewedAt = Date(timeIntervalSince1970: 200)
        let session = IssueSummarySession(
            issue: issue(journals: [
                journal(id: 1, notes: "古いコメント", createdOn: Date(timeIntervalSince1970: 100)),
                journal(id: 2, notes: "新しいコメント", createdOn: Date(timeIntervalSince1970: 300)),
                journal(id: 3, notes: "  ", createdOn: Date(timeIntervalSince1970: 400))
            ]),
            previousViewedAt: nil,
            service: service
        )

        await session.run(.updates(.sinceLastViewed(viewedAt)))

        let streamedTasks = await service.streamedTasks
        let task = streamedTasks.first
        XCTAssertEqual(task?.kind, .updateSummary)
        XCTAssertFalse(task?.userContent.contains("古いコメント") == true)
        XCTAssertTrue(task?.userContent.contains("新しいコメント") == true)
        XCTAssertEqual(session.phase, .completed(text: "差分要約"))
        XCTAssertEqual(session.selectedRange, .sinceLastViewed(viewedAt))
    }

    func testCancelClearsStreamingStateWithoutMutatingIssue() async {
        let service = SessionAIServiceMock(plans: [.controlled])
        let originalIssue = issue(description: "説明")
        let session = IssueSummarySession(
            issue: originalIssue,
            previousViewedAt: nil,
            service: service
        )

        let runTask = Task {
            await session.run(.fullSummary)
        }
        await waitUntil { await service.streamCallCount == 1 }
        await service.yield("途中")
        await waitUntil { session.phase == .streaming(partial: "途中") }

        session.cancel()
        await waitUntil { await service.cancelledStreamCount == 1 }
        await runTask.value

        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(originalIssue, issue(description: "説明"))
    }

    private func issue(
        id: Int = 1,
        subject: String = "件名",
        description: String = "説明",
        journals: [Journal] = []
    ) -> Issue {
        Issue(
            id: id,
            subject: subject,
            description: description,
            journals: journals
        )
    }

    private func journal(
        id: Int,
        author: User? = nil,
        notes: String,
        createdOn: Date? = Date(timeIntervalSince1970: 100),
        updatedOn: Date? = nil
    ) -> Journal {
        Journal(
            id: id,
            author: author,
            notes: notes,
            createdOn: createdOn,
            updatedOn: updatedOn
        )
    }

    private func waitUntil(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() {
                return
            }
            await Task.yield()
        }
    }
}
