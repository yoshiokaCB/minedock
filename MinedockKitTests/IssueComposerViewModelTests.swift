import XCTest
@testable import MinedockKit

@MainActor
final class IssueComposerViewModelTests: XCTestCase {
    private let context = RedmineServerContext.stub()
    private let project = Project(id: 9, identifier: "alpha", name: "Alpha")

    func testExposesContentFormatFromContext() {
        let context = RedmineServerContext.stub(contentFormat: .textile)
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: StubIssueComposerRedmineService()
        )

        XCTAssertEqual(viewModel.contentFormat, context.contentFormat)
    }

    func testExpandedEditorUnappliedChangesAffectUnsavedChanges() {
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: StubIssueComposerRedmineService()
        )

        XCTAssertFalse(viewModel.hasUnsavedChanges)

        viewModel.expandedEditorHasUnappliedChanges = true

        XCTAssertTrue(viewModel.hasUnsavedChanges)

        viewModel.expandedEditorHasUnappliedChanges = false

        XCTAssertFalse(viewModel.hasUnsavedChanges)

        viewModel.expandedEditorHasUnappliedChanges = true
        viewModel.draft.description = "Committed description"
        viewModel.expandedEditorHasUnappliedChanges = false

        XCTAssertTrue(viewModel.hasUnsavedChanges)

        viewModel.draft.description = ""

        XCTAssertFalse(viewModel.hasUnsavedChanges)
    }

    func testLoadMetadataSelectsFirstTrackerAndDefaultPriority() async {
        let metadata = IssueCreationMetadata(
            trackers: [
                Tracker(id: 1, name: "Bug"),
                Tracker(id: 2, name: "Feature")
            ],
            priorities: [
                IssuePriority(id: 3, name: "Low"),
                IssuePriority(id: 4, name: "Normal", isDefault: true)
            ]
        )
        let service = StubIssueComposerRedmineService()
        service.metadataResults = [.success(metadata)]
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: service
        )

        await viewModel.loadMetadata()

        XCTAssertEqual(viewModel.metadataState, .loaded(metadata))
        XCTAssertEqual(viewModel.draft.projectIdentifier, "alpha")
        XCTAssertEqual(viewModel.draft.trackerId, 1)
        XCTAssertEqual(viewModel.draft.priorityId, 4)
        XCTAssertFalse(viewModel.hasUnsavedChanges)
    }

    func testCreateRejectsBlankSubjectAndDoesNotSend() async {
        let service = StubIssueComposerRedmineService()
        service.metadataResults = [.success(IssueCreationMetadata(
            trackers: [Tracker(id: 1, name: "Bug")],
            priorities: [IssuePriority(id: 4, name: "Normal", isDefault: true)]
        ))]
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: service
        )
        await viewModel.loadMetadata()

        viewModel.draft.subject = "  \n"
        await viewModel.create()

        XCTAssertEqual(viewModel.validationMessage, "題名を入力してください。")
        XCTAssertTrue(service.createIssueDrafts.isEmpty)
    }

    func testCreateSendsTrimmedSubjectAndNotifiesCreatedIssue() async {
        let created = Issue(id: 42, subject: "Created", description: "Body")
        let service = StubIssueComposerRedmineService()
        service.metadataResults = [.success(IssueCreationMetadata(
            trackers: [Tracker(id: 1, name: "Bug")],
            priorities: [IssuePriority(id: 4, name: "Normal", isDefault: true)]
        ))]
        service.createIssueResults = [.success(created)]
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: service
        )
        var notified: Issue?
        viewModel.onCreated = { notified = $0 }

        await viewModel.loadMetadata()
        viewModel.draft.subject = "  Created  "
        viewModel.draft.description = "Body"
        await viewModel.create()

        XCTAssertEqual(service.createIssueDrafts.first?.subject, "Created")
        XCTAssertEqual(service.createIssueDrafts.first?.description, "Body")
        XCTAssertEqual(service.createIssueDrafts.first?.trackerId, 1)
        XCTAssertEqual(service.createIssueDrafts.first?.priorityId, 4)
        XCTAssertEqual(notified, created)
        XCTAssertEqual(viewModel.saveState, .idle)
    }

    func testCreateFailureKeepsInputForRetry() async {
        let service = StubIssueComposerRedmineService()
        service.metadataResults = [.success(IssueCreationMetadata(
            trackers: [Tracker(id: 1, name: "Bug")],
            priorities: [IssuePriority(id: 4, name: "Normal")]
        ))]
        service.createIssueResults = [
            .failure(.server(500)),
            .success(Issue(id: 42, subject: "Retry", description: ""))
        ]
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: service
        )

        await viewModel.loadMetadata()
        viewModel.draft.subject = "Retry"
        await viewModel.create()

        XCTAssertEqual(viewModel.draft.subject, "Retry")
        XCTAssertEqual(viewModel.saveState, .failed(.server(500)))

        await viewModel.create()

        XCTAssertEqual(service.createIssueDrafts.count, 2)
        XCTAssertEqual(viewModel.saveState, .idle)
    }

    func testCreateBlocksProjectWithoutTrackers() async {
        let service = StubIssueComposerRedmineService()
        service.metadataResults = [.success(IssueCreationMetadata(
            trackers: [],
            priorities: [IssuePriority(id: 4, name: "Normal")]
        ))]
        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: service
        )

        await viewModel.loadMetadata()
        viewModel.draft.subject = "Subject"
        await viewModel.create()

        XCTAssertEqual(
            viewModel.validationMessage,
            "このプロジェクトではトラッカーが利用できないため作成できません。"
        )
        XCTAssertTrue(service.createIssueDrafts.isEmpty)
    }
}

private final class StubIssueComposerRedmineService: RedmineService, @unchecked Sendable {
    var metadataResults: [Result<IssueCreationMetadata, AppError>] = []
    var createIssueResults: [Result<Issue, AppError>] = []

    private(set) var metadataProjectIdentifiers: [String] = []
    private(set) var createIssueDrafts: [IssueDraft] = []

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
        .failure(.notFound)
    }

    func createIssue(
        _ ctx: RedmineServerContext,
        draft: IssueDraft
    ) async -> Result<Issue, AppError> {
        createIssueDrafts.append(draft)
        if createIssueResults.isEmpty {
            return .failure(.notFound)
        }
        return createIssueResults.removeFirst()
    }

    func loadIssueCreationMetadata(
        _ ctx: RedmineServerContext,
        projectIdentifier: String
    ) async -> Result<IssueCreationMetadata, AppError> {
        metadataProjectIdentifiers.append(projectIdentifier)
        if metadataResults.isEmpty {
            return .success(IssueCreationMetadata())
        }
        return metadataResults.removeFirst()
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
