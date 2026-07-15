import XCTest
@testable import MinedockKit

@MainActor
final class IssueViewerRelatedIssuesIntegrationTests: XCTestCase {
    func testLoadedTabOwnsRelatedSessionAndSelectionOpensTab() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(Issue(id: 1, subject: "One", description: "Body"))
        service.issueDetailResults[2] = .success(Issue(id: 2, subject: "Two", description: "Body"))
        let viewModel = IssueViewModel(
            redmineService: service,
            contentRenderer: RecordingContentRenderer(),
            aiService: SessionAIServiceMock()
        )
        viewModel.activate(context: .stub())
        await viewModel.openIssue(1)
        let session = try? XCTUnwrap(viewModel.activeTab?.relatedIssuesSession)
        let candidate = IssueSearchCandidate(
            id: 2,
            title: "Two",
            excerpt: "Body",
            isClosed: false,
            updatedOn: nil
        )

        session?.select(RelatedIssueItem(candidate: candidate, score: 90, reason: "same"))
        await waitForDiscoveryCondition { viewModel.activeTabId == 2 }

        XCTAssertEqual(viewModel.openTabs.map(\.id), [1, 2])
    }

    func testServerSwitchTearsDownPerTabRelatedSessions() async throws {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(Issue(id: 1, subject: "One", description: "Body"))
        let viewModel = IssueViewModel(
            redmineService: service,
            contentRenderer: RecordingContentRenderer()
        )
        let first = RedmineServerContext.stub(serverId: ServerID())
        viewModel.activate(context: first)
        await viewModel.openIssue(1)
        let tab = try XCTUnwrap(viewModel.activeTab)
        XCTAssertNotNil(tab.relatedIssuesSession)

        viewModel.activate(context: .stub(serverId: ServerID()))

        XCTAssertNil(tab.relatedIssuesSession)
    }
}
