import XCTest
@testable import MinedockKit

@MainActor
final class ProjectSummarySessionTests: XCTestCase {
    func testEmptyAggregateSkipsAIWithMessage() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.aggregateResults = [.success(DiscoveryRedmineServiceSpy.emptyAggregate())]
        let ai = SessionAIServiceMock()
        let session = makeSession(redmine: redmine, ai: ai)

        await session.run()

        XCTAssertEqual(session.aggregateState.value?.totalIssueCount, 0)
        XCTAssertEqual(session.validationMessage, "サマリー対象のチケットがありません。")
        XCTAssertEqual(session.phase, .idle)
        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
    }

    func testStreamingPublishesIncrementalText() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.aggregateResults = [.success(aggregate())]
        let ai = SessionAIServiceMock(plans: [.controlled])
        let session = makeSession(redmine: redmine, ai: ai)
        let task = Task { await session.run() }
        await waitForDiscoveryCondition { await ai.streamCallCount == 1 }

        await ai.yield("状況")
        await waitForDiscoveryCondition { session.phase == .streaming(partial: "状況") }
        await ai.yield("良好")
        await ai.finish()
        await task.value

        XCTAssertEqual(session.phase, .completed(text: "状況良好"))
        let streamedTasks = await ai.streamedTasks
        XCTAssertEqual(streamedTasks.first?.kind, .projectSummary)
    }

    func testCancelDiscardsPartialTextAndDoesNotAffectOtherSession() async {
        let firstRedmine = DiscoveryRedmineServiceSpy()
        firstRedmine.aggregateResults = [.success(aggregate())]
        let secondRedmine = DiscoveryRedmineServiceSpy()
        secondRedmine.aggregateResults = [.success(aggregate())]
        let ai = SessionAIServiceMock(plans: [.controlled, .controlled])
        let first = makeSession(redmine: firstRedmine, ai: ai)
        let second = makeSession(redmine: secondRedmine, ai: ai)
        let firstTask = Task { await first.run() }
        await waitForDiscoveryCondition { await ai.streamCallCount == 1 }
        let secondTask = Task { await second.run() }
        await waitForDiscoveryCondition { await ai.streamCallCount == 2 }
        await ai.yield("partial", streamIndex: 0)
        await waitForDiscoveryCondition { first.phase == .streaming(partial: "partial") }

        first.cancel()
        await ai.yield("done", streamIndex: 1)
        await ai.finish(streamIndex: 1)
        await firstTask.value
        await secondTask.value

        XCTAssertEqual(first.phase, .idle)
        guard case .completed(let text) = second.phase else { return XCTFail("second は完了を期待") }
        XCTAssertEqual(text, "done")
        let cancelAllCallCount = await ai.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }

    private func makeSession(
        redmine: DiscoveryRedmineServiceSpy,
        ai: SessionAIServiceMock
    ) -> ProjectSummarySession {
        ProjectSummarySession(
            context: .stub(), project: Project(id: 1, identifier: "alpha", name: "Alpha"),
            redmineService: redmine, service: ai
        )
    }

    private func aggregate() -> ProjectIssueAggregate {
        ProjectIssueAggregate(
            projectName: "Alpha", totalIssueCount: 1,
            statusDistribution: [StatusCount(statusName: "New", count: 1)],
            recentIssues: [AggregateIssueDigest(id: 1, subject: "Auth", statusName: "New", updatedOn: nil)],
            highPriorityOpenIssues: []
        )
    }
}
