import XCTest
@testable import MinedockKit

@MainActor
final class RelatedIssuesSessionTests: XCTestCase {
    func testTwoStageRunExcludesSelfLimitsCandidatesAndSortsByScore() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success((1...25).map(candidate))]
        let ai = SessionAIServiceMock(plans: [.fragments([
            #"{"ranked":[{"id":3,"score":70,"reason":"related"},{"id":2,"score":95,"reason":"same"}]}"#
        ])])
        let session = RelatedIssuesSession(
            context: .stub(), issue: Issue(id: 1, subject: "Auth", description: "Details"),
            projectIdentifier: "alpha", redmineService: redmine,
            runner: AIStructuredTaskRunner(service: ai)
        )

        await session.run()

        XCTAssertEqual(redmine.candidateCalls.first?.limit, 30)
        XCTAssertEqual(redmine.candidateCalls.first?.projectIdentifier, "alpha")
        guard case .loaded(let items) = session.phase else { return XCTFail("loaded を期待") }
        XCTAssertEqual(items.map(\.candidate.id), [2, 3])
        let streamedTasks = await ai.streamedTasks
        let task = streamedTasks.first
        XCTAssertFalse(task?.userContent.contains("ID: 1\n") == true)
        XCTAssertFalse(task?.userContent.contains("ID: 22\n") == true)
    }

    func testZeroCandidatesSkipsAI() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([])]
        let ai = SessionAIServiceMock()
        let session = makeSession(redmine: redmine, ai: ai)

        await session.run()

        XCTAssertEqual(session.phase, .empty)
        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
    }

    func testCandidateSearchQueryLimitsLongDescription() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([])]
        let ai = SessionAIServiceMock()
        let session = RelatedIssuesSession(
            context: .stub(),
            issue: Issue(
                id: 1,
                subject: "認証エラー",
                description: String(repeating: "長い説明文", count: 1_001)
            ),
            projectIdentifier: nil,
            redmineService: redmine,
            runner: AIStructuredTaskRunner(service: ai)
        )

        await session.run()

        guard let query = redmine.candidateCalls.first?.query else {
            return XCTFail("候補検索クエリの記録を期待")
        }
        XCTAssertLessThanOrEqual(query.count, AIInputBudget.candidateSearchQueryMaxCharacters)
    }

    func testParseAndAIFailuresAreRetryableFailures() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([candidate(2)]), .success([candidate(2)])]
        let ai = SessionAIServiceMock(plans: [.fragments(["invalid"]), .failure(.rateLimited)])
        let session = makeSession(redmine: redmine, ai: ai)

        await session.run()
        guard case .failed(_, let parseRetryable) = session.phase else { return XCTFail("failed を期待") }
        XCTAssertTrue(parseRetryable)
        await session.run()
        guard case .failed(_, let aiRetryable) = session.phase else { return XCTFail("failed を期待") }
        XCTAssertTrue(aiRetryable)
    }

    func testCancelIsIndependentAndResetsOnlyCancelledSession() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([candidate(2)]), .success([candidate(3)])]
        let ai = SessionAIServiceMock(plans: [.controlled, .controlled])
        let first = makeSession(redmine: redmine, ai: ai)
        let second = makeSession(redmine: redmine, ai: ai)
        let firstTask = Task { await first.run() }
        await waitForDiscoveryCondition { await ai.streamCallCount == 1 }
        let secondTask = Task { await second.run() }
        await waitForDiscoveryCondition { await ai.streamCallCount == 2 }

        first.cancel()
        await ai.yield(#"{"ranked":[{"id":3,"score":80,"reason":"ok"}]}"#, streamIndex: 1)
        await ai.finish(streamIndex: 1)
        await firstTask.value
        await secondTask.value

        XCTAssertEqual(first.phase, .idle)
        guard case .loaded = second.phase else { return XCTFail("second は継続を期待") }
        let cancelAllCallCount = await ai.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }

    private func makeSession(
        redmine: DiscoveryRedmineServiceSpy,
        ai: SessionAIServiceMock
    ) -> RelatedIssuesSession {
        RelatedIssuesSession(
            context: .stub(), issue: Issue(id: 1, subject: "Auth", description: "Details"),
            projectIdentifier: nil, redmineService: redmine,
            runner: AIStructuredTaskRunner(service: ai)
        )
    }

    private func candidate(_ id: Int) -> IssueSearchCandidate {
        IssueSearchCandidate(id: id, title: "Issue \(id)", excerpt: "Excerpt", isClosed: false, updatedOn: nil)
    }
}
