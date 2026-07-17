import XCTest
@testable import MinedockKit

@MainActor
final class DuplicateDetectionSessionTests: XCTestCase {
    func testDuplicateFoundReturnsVerdictAndCandidates() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([candidate(4), candidate(5)])]
        let ai = SessionAIServiceMock(plans: [.fragments([
            #"{"duplicates":[{"id":4,"confidence":"high","reason":"same"}]}"#
        ])])
        let session = makeSession(redmine: redmine, ai: ai)

        let result = await session.check(subject: "Auth", description: "Failure")

        guard case .duplicatesFound(let verdict, let candidates) = result else {
            return XCTFail("duplicatesFound を期待")
        }
        XCTAssertEqual(verdict.findings.map(\.id), [4])
        XCTAssertEqual(candidates.map(\.id), [4, 5])
        XCTAssertFalse(session.isChecking)
    }

    func testTimeoutCollapsesToSkipped() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateDelayNanoseconds = 50_000_000
        let ai = SessionAIServiceMock()
        let session = makeSession(redmine: redmine, ai: ai, timeoutNanoseconds: 1_000_000)

        let result = await session.check(subject: "Auth", description: "Failure")

        XCTAssertEqual(result, .skipped(reason: .timedOut))
        XCTAssertFalse(session.isChecking)
        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
    }

    func testCandidateSearchQueryLimitsLongDescription() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([])]
        let ai = SessionAIServiceMock()
        let session = makeSession(redmine: redmine, ai: ai)

        _ = await session.check(
            subject: "認証エラー",
            description: String(repeating: "長い説明文", count: 1_001)
        )

        guard let query = redmine.candidateCalls.first?.query else {
            return XCTFail("候補検索クエリの記録を期待")
        }
        XCTAssertLessThanOrEqual(query.count, AIInputBudget.candidateSearchQueryMaxCharacters)
        XCTAssertEqual(redmine.candidateCalls.first?.allWords, true)
    }

    func testValidationFailureAndZeroCandidatesCollapseToSkipped() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([candidate(4)]), .success([])]
        let ai = SessionAIServiceMock(plans: [.fragments(["invalid"])])
        let session = makeSession(redmine: redmine, ai: ai)

        let invalidResult = await session.check(subject: "Auth", description: "Failure")
        XCTAssertEqual(invalidResult, .skipped(reason: .failed))
        let emptyResult = await session.check(subject: "Auth", description: "Failure")
        XCTAssertEqual(emptyResult, .skipped(reason: .noCandidates))
        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 1)
    }

    func testCancellationCollapsesToSkippedWithoutCancelAll() async {
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResults = [.success([candidate(4)])]
        let ai = SessionAIServiceMock(plans: [.controlled])
        let session = makeSession(redmine: redmine, ai: ai)
        let task = Task { await session.check(subject: "Auth", description: "Failure") }
        await waitForDiscoveryCondition { await ai.streamCallCount == 1 }

        session.cancel()

        let result = await task.value
        XCTAssertEqual(result, .skipped(reason: .cancelled))
        XCTAssertFalse(session.isChecking)
        let cancelAllCallCount = await ai.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }

    private func makeSession(
        redmine: DiscoveryRedmineServiceSpy,
        ai: SessionAIServiceMock,
        timeoutNanoseconds: UInt64 = 10_000_000_000
    ) -> DuplicateDetectionSession {
        DuplicateDetectionSession(
            context: .stub(), projectIdentifier: nil, redmineService: redmine,
            runner: AIStructuredTaskRunner(service: ai), timeoutNanoseconds: timeoutNanoseconds
        )
    }

    private func candidate(_ id: Int) -> IssueSearchCandidate {
        IssueSearchCandidate(id: id, title: "Issue \(id)", excerpt: "Excerpt", isClosed: false, updatedOn: nil)
    }
}
