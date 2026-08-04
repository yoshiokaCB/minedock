import XCTest
@testable import MinedockKit

@MainActor
final class SearchPlanningSessionTests: XCTestCase {
    func testSuccessReturnsValidatedPlanAndCompletesPhase() async {
        let response = """
        {"queries":[" auth failure ","認証 エラー"],"keywords":["auth"],"project":null,"status":"open","assignee":"me","created_from":null,"created_to":null,"updated_from":null,"updated_to":null}
        """
        let service = SessionAIServiceMock(plans: [.fragments([response])])
        let session = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))

        let outcome = await session.plan(
            query: "認証の未完了",
            mode: .naturalLanguage,
            referenceDate: Date()
        )

        guard case .planned(let plan) = outcome else {
            return XCTFail("計画成功を期待")
        }
        XCTAssertEqual(plan.queries, ["auth failure", "認証 エラー"])
        XCTAssertEqual(plan.interpretation?.keywords, ["auth"])
        XCTAssertEqual(plan.interpretation?.statusHint, .open)
        XCTAssertEqual(plan.interpretation?.assigneeHint, .me)
        XCTAssertEqual(session.phase, .completed(text: response))
    }

    func testInvalidOutputFallsBackAfterCompletedResponse() async {
        let service = SessionAIServiceMock(plans: [.fragments(["invalid"])])
        let session = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))

        let outcome = await session.plan(
            query: "invalid",
            mode: .keyword,
            referenceDate: Date()
        )

        XCTAssertEqual(outcome, .fallback(reason: .invalidOutput))
        XCTAssertEqual(session.phase, .completed(text: "invalid"))
    }

    func testDisabledAndNotConfiguredFallBackAsAIUnavailable() async {
        let service = SessionAIServiceMock(
            plans: [.failure(.disabled), .failure(.notConfigured)]
        )
        let session = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))

        let disabled = await session.plan(
            query: "disabled",
            mode: .keyword,
            referenceDate: Date()
        )
        XCTAssertEqual(disabled, .fallback(reason: .aiUnavailable))
        XCTAssertEqual(session.phase, .failed(.disabled))

        let notConfigured = await session.plan(
            query: "not configured",
            mode: .keyword,
            referenceDate: Date()
        )
        XCTAssertEqual(notConfigured, .fallback(reason: .aiUnavailable))
        XCTAssertEqual(session.phase, .failed(.notConfigured))
    }

    func testOtherErrorFallsBackAndFailsPhase() async {
        let service = SessionAIServiceMock(plans: [.failure(.rateLimited)])
        let session = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))

        let outcome = await session.plan(
            query: "rate limited",
            mode: .keyword,
            referenceDate: Date()
        )

        XCTAssertEqual(outcome, .fallback(reason: .failed(.rateLimited)))
        XCTAssertEqual(session.phase, .failed(.rateLimited))
    }

    func testCancelStopsOnlyOwnStreamAndReturnsCancelled() async {
        let service = SessionAIServiceMock(plans: [.controlled, .controlled])
        let first = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))
        let second = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))
        let firstTask = Task {
            await first.plan(query: "first", mode: .keyword, referenceDate: Date())
        }
        await waitForDiscoveryCondition { await service.streamCallCount == 1 }
        let secondTask = Task {
            await second.plan(query: "second", mode: .keyword, referenceDate: Date())
        }
        await waitForDiscoveryCondition { await service.streamCallCount == 2 }
        XCTAssertEqual(first.phase, .streaming(partial: ""))
        XCTAssertEqual(second.phase, .streaming(partial: ""))

        first.cancel()
        await service.yield(#"{"queries":["second"]}"#, streamIndex: 1)
        await service.finish(streamIndex: 1)

        let firstOutcome = await firstTask.value
        let secondOutcome = await secondTask.value
        XCTAssertEqual(firstOutcome, .cancelled)
        guard case .planned = secondOutcome else {
            return XCTFail("別セッションの計画は継続することを期待")
        }
        XCTAssertEqual(first.phase, .idle)
        XCTAssertEqual(
            second.phase,
            .completed(text: #"{"queries":["second"]}"#)
        )
        let cancelAllCallCount = await service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }

    func testStartingNewGenerationDiscardsOldGenerationPhaseUpdate() async {
        let latestResponse = #"{"queries":["latest"]}"#
        let service = SessionAIServiceMock(
            plans: [.controlled, .fragments([latestResponse])]
        )
        let session = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))
        let oldTask = Task {
            await session.plan(query: "old", mode: .keyword, referenceDate: Date())
        }
        await waitForDiscoveryCondition { await service.streamCallCount == 1 }

        let latestOutcome = await session.plan(
            query: "latest",
            mode: .keyword,
            referenceDate: Date()
        )
        let oldOutcome = await oldTask.value

        XCTAssertEqual(oldOutcome, .cancelled)
        guard case .planned(let plan) = latestOutcome else {
            return XCTFail("新しい世代の計画成功を期待")
        }
        XCTAssertEqual(plan.queries, ["latest"])
        XCTAssertEqual(session.phase, .completed(text: latestResponse))
    }
}
