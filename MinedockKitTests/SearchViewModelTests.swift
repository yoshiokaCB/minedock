import XCTest
@testable import MinedockKit

@MainActor
final class SearchViewModelTests: XCTestCase {
    func testAIEnabledInterpretationResolvesThenSearches() async {
        let ai = SessionAIServiceMock(plans: [.fragments([validInterpretation])])
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.searchPages = [.success(page(ids: [11]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "認証を探す"

        await viewModel.submit()

        XCTAssertEqual(viewModel.criteria?.projectId, 9)
        XCTAssertEqual(viewModel.criteria?.statusScope, .open)
        XCTAssertNil(viewModel.interpretationNotice)
        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [11])
    }

    func testInterpretationFailureFallsBackWithNotice() async {
        let ai = SessionAIServiceMock(plans: [.fragments(["invalid"])])
        let redmine = DiscoveryRedmineServiceSpy()
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "  auth failure  "

        await viewModel.submit()

        XCTAssertEqual(viewModel.criteria?.keywords, ["auth", "failure"])
        XCTAssertEqual(viewModel.interpretationNotice, "AIの解釈は適用されていません")
        XCTAssertEqual(redmine.searchCalls.count, 1)
    }

    func testAIDisabledUsesKeywordPathWithoutAI() async {
        let ai = SessionAIServiceMock(plans: [.fragments([validInterpretation])])
        let redmine = DiscoveryRedmineServiceSpy()
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: false)
        viewModel.queryText = "auth failure"

        await viewModel.submit()

        XCTAssertEqual(viewModel.criteria?.keywords, ["auth", "failure"])
        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
        XCTAssertEqual(redmine.searchCalls.count, 1)
    }

    func testEmptyQuerySendsNothing() async {
        let ai = SessionAIServiceMock()
        let redmine = DiscoveryRedmineServiceSpy()
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = " \n "

        await viewModel.submit()

        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
        XCTAssertTrue(redmine.searchCalls.isEmpty)
    }

    func testManualAdjustmentSearchesWithoutAdditionalAIAndSelectionOpensIssue() async {
        let ai = SessionAIServiceMock(plans: [.fragments([validInterpretation])])
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.searchPages = [.success(page(ids: [1])), .success(page(ids: [2]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "query"
        await viewModel.submit()
        let aiCallsBeforeAdjustment = await ai.streamCallCount

        await viewModel.updateCriteria(IssueSearchCriteria(keywords: ["manual"], statusScope: .closed))
        var openedID: Int?
        viewModel.onOpenIssue = { openedID = $0 }
        viewModel.selectResult(2)

        let aiCallsAfterAdjustment = await ai.streamCallCount
        XCTAssertEqual(aiCallsAfterAdjustment, aiCallsBeforeAdjustment)
        XCTAssertEqual(redmine.searchCalls.last?.0.statusScope, .closed)
        XCTAssertEqual(openedID, 2)
    }

    func testLoadNextPageAppendsResultsAndAdvancesOffset() async {
        let ai = SessionAIServiceMock()
        let redmine = DiscoveryRedmineServiceSpy()
        redmine.searchPages = [
            .success(Page(
                items: [Issue(id: 1, subject: "First", description: "")],
                offset: 0,
                limit: 25,
                totalCount: 26
            )),
            .success(Page(
                items: [Issue(id: 2, subject: "Second", description: "")],
                offset: 25,
                limit: 25,
                totalCount: 26
            ))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: false)
        viewModel.queryText = "auth"
        await viewModel.submit()

        await viewModel.loadNextPage()

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [1, 2])
        XCTAssertEqual(viewModel.resultsState.value?.offset, 25)
        XCTAssertEqual(redmine.searchCalls.map { $0.1.offset }, [0, 25])
    }

    private func makeViewModel(
        ai: SessionAIServiceMock,
        redmine: DiscoveryRedmineServiceSpy,
        enabled: Bool
    ) -> SearchViewModel {
        let store = InMemoryAIConfigurationStore(configuration: AIConfiguration(
            isEnabled: enabled, modelId: "model", region: "ap-northeast-1",
            hasConsentedToExternalTransfer: enabled
        ))
        let credentials = InMemoryAICredentialStore(
            credential: BedrockCredential(accessKeyId: "a", secretAccessKey: "s", sessionToken: nil)
        )
        let settings = AISettingsController(
            configurationStore: store, credentialStore: credentials, aiService: ai
        )
        return SearchViewModel(
            context: .stub(), projects: [Project(id: 9, identifier: "alpha", name: "Alpha")],
            filterMetadata: IssueFilterMetadata(), redmineService: redmine,
            settingsController: settings,
            interpretationSession: SearchInterpretationSession(
                runner: AIStructuredTaskRunner(service: ai)
            )
        )
    }

    private func page(ids: [Int]) -> Page<Issue> {
        Page(items: ids.map { Issue(id: $0, subject: "#\($0)", description: "") },
             offset: 0, limit: 25, totalCount: ids.count)
    }

    private var validInterpretation: String {
        #"{"keywords":["auth"],"project":"alpha","status":"open","assignee":null,"created_from":null,"created_to":null,"updated_from":null,"updated_to":null}"#
    }
}
