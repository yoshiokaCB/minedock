import XCTest
@testable import MinedockKit

@MainActor
final class IssueTabDisplayTitleTests: XCTestCase {

    private func makeViewModel(
        service: RedmineService = StubIssueRedmineService(),
        context: RedmineServerContext? = .stub()
    ) -> IssueViewModel {
        let vm = IssueViewModel(redmineService: service, contentRenderer: RecordingContentRenderer())
        if let context {
            vm.activate(context: context)
        }
        return vm
    }

    private func issue(
        id: Int,
        subject: String,
        description: String = "Body"
    ) -> Issue {
        Issue(id: id, subject: subject, description: description)
    }

    // MARK: - Unit cases

    func testDisplayTitleFallsBackToIssueIdWhileIdle() async {
        let service = StubIssueRedmineService()
        let vm = makeViewModel(service: service, context: nil)

        await vm.openIssue(11)

        XCTAssertEqual(vm.activeTab?.displayTitle, "#11")
        XCTAssertTrue(service.loadIssueDetailIds.isEmpty)
    }

    func testDisplayTitleFallsBackToIssueIdWhileLoading() async {
        let service = SuspendingIssueDetailRedmineService()
        let vm = makeViewModel(service: service)

        let openTask = Task {
            await vm.openIssue(12)
        }
        await service.waitForLoadToStart()

        XCTAssertEqual(vm.activeTab?.displayTitle, "#12")

        await service.completeLoad(with: .success(issue(id: 12, subject: "Loaded subject")))
        await openTask.value
    }

    func testDisplayTitleUsesSubjectWhenLoadedWithNonEmptySubject() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[13] = .success(issue(id: 13, subject: "Loaded subject"))
        let vm = makeViewModel(service: service)

        await vm.openIssue(13)

        XCTAssertEqual(vm.activeTab?.displayTitle, "Loaded subject")
    }

    func testDisplayTitleFallsBackToIssueIdAfterLoadFailure() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[14] = .failure(.network("timeout"))
        let vm = makeViewModel(service: service)

        await vm.openIssue(14)

        XCTAssertEqual(vm.activeTab?.displayTitle, "#14")
    }

    func testDisplayTitleFallsBackToIssueIdWhenLoadedSubjectIsEmpty() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[15] = .success(issue(id: 15, subject: ""))
        let vm = makeViewModel(service: service)

        await vm.openIssue(15)

        XCTAssertEqual(vm.activeTab?.displayTitle, "#15")
    }

    func testDisplayTitleFallsBackToIssueIdWhenLoadedSubjectIsWhitespaceOnly() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[16] = .success(issue(id: 16, subject: "   \n\t"))
        let vm = makeViewModel(service: service)

        await vm.openIssue(16)

        XCTAssertEqual(vm.activeTab?.displayTitle, "#16")
    }

    // MARK: - Integration scenarios

    func testOpenIssueSuccessUpdatesDisplayTitleToLoadedSubject() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[21] = .success(issue(id: 21, subject: "Integration subject"))
        let vm = makeViewModel(service: service)

        await vm.openIssue(21)

        XCTAssertEqual(vm.openTabs.first?.displayTitle, "Integration subject")
    }

    func testOpenIssueFailureKeepsDisplayTitleAsIssueId() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[22] = .failure(.server(500))
        let vm = makeViewModel(service: service)

        await vm.openIssue(22)

        XCTAssertEqual(vm.openTabs.first?.displayTitle, "#22")
    }

    func testDescriptionEditSaveUpdatesDisplayTitleToUpdatedSubject() async {
        let original = issue(id: 23, subject: "Original subject", description: "Original body")
        let updated = issue(id: 23, subject: "Updated subject", description: "Updated body")
        let service = StubIssueRedmineService()
        service.issueDetailResults[23] = .success(original)
        service.updateIssueDescriptionResults = [.success(updated)]
        let vm = makeViewModel(service: service)
        await vm.openIssue(23)

        vm.beginDescriptionEdit(tabId: 23)
        vm.activeTab?.descriptionEdit?.draft = "Updated body"
        await vm.activeTab?.descriptionEdit?.save()

        XCTAssertEqual(service.updateIssueDescriptionArguments.first?.description, "Updated body")
        XCTAssertEqual(vm.activeTab?.displayTitle, "Updated subject")
    }
}

private actor SuspendingIssueDetailRedmineService: RedmineService {
    private var loadContinuation: CheckedContinuation<Result<Issue, AppError>, Never>?
    private var loadStartedContinuation: CheckedContinuation<Void, Never>?

    func waitForLoadToStart() async {
        guard loadContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            if loadContinuation == nil {
                loadStartedContinuation = continuation
            } else {
                continuation.resume()
            }
        }
    }

    func completeLoad(with result: Result<Issue, AppError>) {
        loadContinuation?.resume(returning: result)
        loadContinuation = nil
    }

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        .success(RedmineUser(id: 1, displayName: "Tester"))
    }

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        .success([])
    }

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        await withCheckedContinuation { continuation in
            loadContinuation = continuation
            loadStartedContinuation?.resume()
            loadStartedContinuation = nil
        }
    }

    func loadWikiIndex(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<[WikiPageSummary], AppError> {
        .success([])
    }

    func loadWikiPage(
        _ ctx: RedmineServerContext,
        projectId: String,
        title: String
    ) async -> Result<WikiPage, AppError> {
        .failure(.notFound)
    }

    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> {
        .success(IssueFilterMetadata())
    }
}
