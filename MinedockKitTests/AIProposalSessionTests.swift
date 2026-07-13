import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 5.1: 校正/書き換え提案セッションの検証。
@MainActor
final class AIProposalSessionTests: XCTestCase {
    func testStartRejectsBlankTextWithoutCallingService() async {
        let service = SessionAIServiceMock(plans: [.fragments(["unused"])])
        let session = AIProposalSession(
            originalText: "  \n ",
            action: .proofread,
            service: service
        )

        await session.start()

        XCTAssertEqual(session.validationMessage, "AI 支援の対象テキストを入力してください。")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertFalse(session.hasPendingProposal)
        let streamCallCount = await service.streamCallCount
        XCTAssertEqual(streamCallCount, 0)
    }

    func testStartStreamsFragmentsAndCompletesWithPendingBridge() async {
        let service = SessionAIServiceMock(plans: [.controlled])
        let session = AIProposalSession(
            originalText: "誤字をなおす",
            action: .proofread,
            service: service
        )
        var pendingEvents: [Bool] = []
        session.onPendingChanged = { pendingEvents.append($0) }

        let runTask = Task {
            await session.start()
        }
        await waitUntil { await service.streamCallCount == 1 }

        XCTAssertEqual(session.phase, .streaming(partial: ""))
        XCTAssertEqual(pendingEvents, [true])

        await service.yield("誤字")
        await waitUntil { session.phase == .streaming(partial: "誤字") }
        await service.yield("を直す")
        await waitUntil { session.phase == .streaming(partial: "誤字を直す") }
        await service.finish()
        await runTask.value

        XCTAssertEqual(session.phase, .completed(text: "誤字を直す"))
        XCTAssertTrue(session.hasPendingProposal)
        XCTAssertEqual(pendingEvents, [true])
    }

    func testApplyIsValidOnlyAfterCompletionAndDiscardDoesNotTouchHostText() async {
        let service = SessionAIServiceMock(plans: [
            .fragments(["提案"]),
            .fragments(["破棄する提案"])
        ])
        var hostText = "原文"
        let applySession = AIProposalSession(
            originalText: hostText,
            action: .proofread,
            service: service
        )
        var pendingEvents: [Bool] = []
        applySession.onPendingChanged = { pendingEvents.append($0) }
        applySession.onApply = { hostText = $0 }

        applySession.apply()
        XCTAssertEqual(hostText, "原文")

        await applySession.start()
        applySession.apply()

        XCTAssertEqual(hostText, "提案")
        XCTAssertEqual(applySession.phase, .idle)
        XCTAssertEqual(pendingEvents, [true, false])

        let discardSession = AIProposalSession(
            originalText: "別の原文",
            action: .paraphrase,
            service: service
        )
        discardSession.onApply = { hostText = $0 }

        await discardSession.start()
        discardSession.discard()

        XCTAssertEqual(hostText, "提案")
        XCTAssertEqual(discardSession.phase, .idle)
    }

    func testCancelStopsStreamingAndDoesNotTouchHostText() async {
        let service = SessionAIServiceMock(plans: [.controlled])
        let session = AIProposalSession(
            originalText: "中断する原文",
            action: .rewrite(.concise),
            service: service
        )
        var hostText = "中断する原文"
        var pendingEvents: [Bool] = []
        session.onApply = { hostText = $0 }
        session.onPendingChanged = { pendingEvents.append($0) }

        let runTask = Task {
            await session.start()
        }
        await waitUntil { await service.streamCallCount == 1 }
        await service.yield("途中")
        await waitUntil { session.phase == .streaming(partial: "途中") }

        session.cancel()
        await waitUntil { await service.cancelledStreamCount == 1 }
        await runTask.value

        XCTAssertEqual(hostText, "中断する原文")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertFalse(session.hasPendingProposal)
        XCTAssertEqual(pendingEvents, [true, false])
    }

    func testRetryRunsAgainOnlyFromFailedPhase() async {
        let service = SessionAIServiceMock(plans: [
            .failure(.timeout),
            .fragments(["再試行後の提案"])
        ])
        let session = AIProposalSession(
            originalText: "再試行する原文",
            action: .proofread,
            service: service
        )

        await session.retry()
        let retryBeforeFailureCallCount = await service.streamCallCount
        XCTAssertEqual(retryBeforeFailureCallCount, 0)

        await session.start()
        XCTAssertEqual(session.phase, .failed(.timeout))

        await session.retry()

        XCTAssertEqual(session.phase, .completed(text: "再試行後の提案"))
        let streamCallCount = await service.streamCallCount
        XCTAssertEqual(streamCallCount, 2)
    }

    func testActionBuildsExpectedTaskKind() async {
        let cases: [(ProposalAction, AITaskKind)] = [
            (.proofread, .proofread),
            (.rewrite(.polite), .rewrite(style: .polite)),
            (.rewrite(.concise), .rewrite(style: .concise)),
            (.paraphrase, .paraphrase)
        ]

        for (action, expectedKind) in cases {
            let service = SessionAIServiceMock(plans: [.fragments(["ok"])])
            let session = AIProposalSession(
                originalText: "対象テキスト",
                action: action,
                service: service
            )

            await session.start()

            let streamedTasks = await service.streamedTasks
            XCTAssertEqual(streamedTasks.first?.kind, expectedKind)
        }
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
