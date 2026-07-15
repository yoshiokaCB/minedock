import XCTest
@testable import MinedockKit

@MainActor
final class SearchInterpretationSessionTests: XCTestCase {
    func testInterpretationSuccessAccumulatesAndValidatesResponse() async {
        let service = SessionAIServiceMock(plans: [.fragments([
            #"{"keywords":["auth"],"project":null,"status":"open","assignee":"me","created_from":null,"created_to":null,"updated_from":null,"updated_to":null}"#
        ])])
        let session = SearchInterpretationSession(runner: AIStructuredTaskRunner(service: service))

        let outcome = await session.interpret(query: "認証の未完了", referenceDate: Date())

        guard case .interpreted(let value) = outcome else { return XCTFail("解釈成功を期待") }
        XCTAssertEqual(value.keywords, ["auth"])
        XCTAssertEqual(value.statusHint, .open)
        XCTAssertEqual(value.assigneeHint, .me)
        if case .completed(let text) = session.phase { XCTAssertTrue(text.contains("auth")) }
        else { XCTFail("completed を期待") }
    }

    func testInvalidOutputAndAIErrorCollapseToFallback() async {
        let service = SessionAIServiceMock(plans: [.fragments(["invalid"]), .failure(.rateLimited)])
        let session = SearchInterpretationSession(runner: AIStructuredTaskRunner(service: service))

        let invalidOutcome = await session.interpret(query: "one", referenceDate: Date())
        XCTAssertEqual(invalidOutcome, .fallback(reason: .invalidOutput))
        let errorOutcome = await session.interpret(query: "two", referenceDate: Date())
        XCTAssertEqual(errorOutcome, .fallback(reason: .failed(.rateLimited)))
    }

    func testCancelStopsOnlySessionRunAndReturnsCancelled() async {
        let service = SessionAIServiceMock(plans: [.controlled, .controlled])
        let first = SearchInterpretationSession(runner: AIStructuredTaskRunner(service: service))
        let second = SearchInterpretationSession(runner: AIStructuredTaskRunner(service: service))
        let firstTask = Task { await first.interpret(query: "first", referenceDate: Date()) }
        await waitForDiscoveryCondition { await service.streamCallCount == 1 }
        let secondTask = Task { await second.interpret(query: "second", referenceDate: Date()) }
        await waitForDiscoveryCondition { await service.streamCallCount == 2 }

        first.cancel()
        await service.yield(#"{"keywords":[],"project":null,"status":"any","assignee":null,"created_from":null,"created_to":null,"updated_from":null,"updated_to":null}"#, streamIndex: 1)
        await service.finish(streamIndex: 1)

        let firstOutcome = await firstTask.value
        let secondOutcome = await secondTask.value
        XCTAssertEqual(firstOutcome, .cancelled)
        guard case .interpreted = secondOutcome else { return XCTFail("second は継続を期待") }
        XCTAssertEqual(first.phase, .idle)
        let cancelAllCallCount = await service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }
}
