import XCTest
@testable import MinedockKit

/// ai-search-discovery タスク 2.3: 構造化タスクのストリーム蓄積・中断・失敗伝播の検証。
final class AIStructuredTaskRunnerTests: XCTestCase {
    func testAccumulatesAllStreamFragments() async {
        let service = SessionAIServiceMock(plans: [.fragments(["{\"ranked\":", "[]", "}"])])
        let runner = AIStructuredTaskRunner(service: service)

        let result = await runner.runAccumulating(Self.task)

        XCTAssertEqual(result, .success("{\"ranked\":[]}"))
    }

    func testPropagatesServiceAndStreamErrors() async {
        let serviceFailure = SessionAIServiceMock(plans: [.failure(.disabled)])
        let serviceFailureResult = await AIStructuredTaskRunner(service: serviceFailure)
            .runAccumulating(Self.task)
        XCTAssertEqual(serviceFailureResult, .failure(.disabled))

        let streamFailure = SessionAIServiceMock(plans: [.controlled])
        let running = Task {
            await AIStructuredTaskRunner(service: streamFailure).runAccumulating(Self.task)
        }
        await waitUntil { await streamFailure.streamCallCount == 1 }
        await streamFailure.fail(AIError.rateLimited)
        let streamFailureResult = await running.value
        XCTAssertEqual(streamFailureResult, .failure(.rateLimited))
    }

    func testCallerCancellationStopsOnlyItsSubscription() async {
        let service = SessionAIServiceMock(plans: [.controlled, .controlled])
        let runner = AIStructuredTaskRunner(service: service)
        let first = Task { await runner.runAccumulating(Self.task) }
        await waitUntil { await service.streamCallCount == 1 }
        let second = Task { await runner.runAccumulating(Self.task) }
        await waitUntil { await service.streamCallCount == 2 }

        first.cancel()
        let firstResult = await first.value
        await waitUntil { await service.cancelledStreamCount == 1 }
        await service.yield("ok", streamIndex: 1)
        await service.finish(streamIndex: 1)
        let secondResult = await second.value

        XCTAssertEqual(firstResult, .failure(.cancelled))
        XCTAssertEqual(secondResult, .success("ok"))
        let cancelAllCallCount = await service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
        let cancelledStreamCount = await service.cancelledStreamCount
        XCTAssertEqual(cancelledStreamCount, 1)
    }

    private func waitUntil(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() { return }
            await Task.yield()
        }
    }

    private static let task = AITask(
        kind: .relatedIssuesRanking,
        systemPrompt: "JSON only",
        userContent: "input",
        maxTokens: 1_024,
        temperature: 0.0
    )
}
