import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 7.1: チケット下書き生成セッションの検証。
@MainActor
final class IssueDraftAssistSessionTests: XCTestCase {
    func testGenerateRejectsBlankBriefWithoutCallingService() async {
        let service = SessionAIServiceMock(plans: [.fragments(["unused"])])
        let session = IssueDraftAssistSession(service: service)
        session.brief = " \n "

        await session.generate()

        XCTAssertEqual(session.validationMessage, "下書き生成に使う短い記述を入力してください。")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertFalse(session.hasPendingProposal)
        let streamCallCount = await service.streamCallCount
        XCTAssertEqual(streamCallCount, 0)
    }

    func testGenerateStreamsRawTextParsesProposalAndAppliesOnUserAction() async {
        let service = SessionAIServiceMock(plans: [.controlled])
        let session = IssueDraftAssistSession(service: service)
        session.brief = "ログインできない"
        var appliedProposal: IssueDraftProposal?
        var pendingEvents: [Bool] = []
        session.onApply = { appliedProposal = $0 }
        session.onPendingChanged = { pendingEvents.append($0) }

        let runTask = Task {
            await session.generate()
        }
        await waitUntil { await service.streamCallCount == 1 }

        await service.yield("件名: ログインできない\n")
        await waitUntil {
            session.phase == .streaming(partial: "件名: ログインできない\n")
        }
        await service.yield("---\n背景:\n認証に失敗する。")
        await service.finish()
        await runTask.value

        XCTAssertEqual(
            session.phase,
            .completed(text: "件名: ログインできない\n---\n背景:\n認証に失敗する。")
        )
        XCTAssertEqual(
            session.proposal,
            IssueDraftProposal(subject: "ログインできない", description: "背景:\n認証に失敗する。")
        )
        XCTAssertTrue(session.hasPendingProposal)
        XCTAssertEqual(pendingEvents, [true])

        session.apply()

        XCTAssertEqual(
            appliedProposal,
            IssueDraftProposal(subject: "ログインできない", description: "背景:\n認証に失敗する。")
        )
        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(session.brief, "ログインできない")
        XCTAssertEqual(pendingEvents, [true, false])
    }

    func testProposalFallsBackWhenGeneratedTextDoesNotMatchFormat() async {
        let service = SessionAIServiceMock(plans: [.fragments(["フォーマット外の本文"])])
        let session = IssueDraftAssistSession(service: service)
        session.brief = "検索が遅い"

        await session.generate()

        XCTAssertEqual(
            session.proposal,
            IssueDraftProposal(subject: "", description: "フォーマット外の本文")
        )
    }

    func testDiscardAndCancelDoNotTouchBriefOrApplyCallback() async {
        let service = SessionAIServiceMock(plans: [
            .fragments(["件名: 破棄\n---\n本文"]),
            .controlled
        ])
        let discardSession = IssueDraftAssistSession(service: service)
        discardSession.brief = "破棄する"
        var applyCount = 0
        discardSession.onApply = { _ in applyCount += 1 }

        await discardSession.generate()
        discardSession.discard()

        XCTAssertEqual(discardSession.phase, .idle)
        XCTAssertEqual(discardSession.brief, "破棄する")
        XCTAssertEqual(applyCount, 0)

        let cancelSession = IssueDraftAssistSession(service: service)
        cancelSession.brief = "中断する"
        cancelSession.onApply = { _ in applyCount += 1 }

        let runTask = Task {
            await cancelSession.generate()
        }
        await waitUntil { await service.streamCallCount == 2 }
        await service.yield("途中")
        await waitUntil { cancelSession.phase == .streaming(partial: "途中") }

        cancelSession.cancel()
        await waitUntil { await service.cancelledStreamCount == 1 }
        await runTask.value

        XCTAssertEqual(cancelSession.phase, .idle)
        XCTAssertEqual(cancelSession.brief, "中断する")
        XCTAssertEqual(applyCount, 0)
    }

    func testGenerateBuildsIssueDraftTaskWithTrimmedBrief() async {
        let service = SessionAIServiceMock(plans: [.fragments(["件名: 件名\n---\n本文"])])
        let session = IssueDraftAssistSession(service: service)
        session.brief = "  一覧検索が遅い  "

        await session.generate()

        let streamedTasks = await service.streamedTasks
        let task = streamedTasks.first
        XCTAssertEqual(task?.kind, .issueDraft)
        XCTAssertTrue(task?.userContent.contains("記述:\n一覧検索が遅い") == true)
        XCTAssertFalse(task?.userContent.contains("記述:\n  一覧検索が遅い  ") == true)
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
