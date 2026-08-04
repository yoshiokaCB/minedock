import XCTest
@testable import MinedockKit

@MainActor
final class IssueComposerDuplicatePreflightTests: XCTestCase {
    private let project = Project(id: 9, identifier: "alpha", name: "Alpha")

    func testDuplicateWarningDefersCreationAndConfirmDoesNotRecheck() async throws {
        let composerService = PreflightComposerService()
        let discovery = DiscoveryRedmineServiceSpy()
        discovery.candidateResults = [.success([candidate])]
        let ai = SessionAIServiceMock(plans: [.fragments([
            #"{"duplicates":[{"id":7,"confidence":"high","reason":"same"}]}"#
        ])])
        let viewModel = makeViewModel(
            composerService: composerService,
            discovery: discovery,
            ai: ai,
            enabled: true
        )
        await prepare(viewModel)

        await viewModel.requestCreate()

        XCTAssertEqual(viewModel.duplicateWarning?.candidate.id, 7)
        XCTAssertTrue(composerService.createdDrafts.isEmpty)
        XCTAssertEqual(discovery.candidateCalls.count, 1)

        await viewModel.confirmCreateDespiteDuplicates()

        XCTAssertEqual(composerService.createdDrafts.count, 1)
        XCTAssertEqual(discovery.candidateCalls.count, 1)
        XCTAssertNil(viewModel.duplicateWarning)
    }

    func testDuplicateWarningUsesHighestConfidenceFindingInsteadOfFirstFinding() async {
        let composerService = PreflightComposerService()
        let discovery = DiscoveryRedmineServiceSpy()
        let highConfidenceCandidate = IssueSearchCandidate(
            id: 8,
            title: "Existing critical auth failure",
            excerpt: "Cannot sign in after reset",
            isClosed: false,
            updatedOn: nil
        )
        discovery.candidateResults = [.success([candidate, highConfidenceCandidate])]
        let ai = SessionAIServiceMock(plans: [.fragments([
            #"{"duplicates":[{"id":7,"confidence":"low","reason":"possible"},{"id":8,"confidence":"high","reason":"same failure"}]}"#
        ])])
        let viewModel = makeViewModel(
            composerService: composerService,
            discovery: discovery,
            ai: ai,
            enabled: true
        )
        await prepare(viewModel)

        await viewModel.requestCreate()

        XCTAssertEqual(viewModel.duplicateWarning?.finding.id, 8)
        XCTAssertEqual(viewModel.duplicateWarning?.finding.confidence, .high)
        XCTAssertEqual(viewModel.duplicateWarning?.finding.reason, "same failure")
        XCTAssertEqual(viewModel.duplicateWarning?.candidate, highConfidenceCandidate)
        XCTAssertTrue(composerService.createdDrafts.isEmpty)
    }

    func testAIDisabledAndDetectionFailureProceedThroughExistingCreate() async {
        for enabled in [false, true] {
            let composerService = PreflightComposerService()
            let discovery = DiscoveryRedmineServiceSpy()
            discovery.candidateResults = enabled ? [.failure(.network("offline"))] : []
            let ai = SessionAIServiceMock()
            let viewModel = makeViewModel(
                composerService: composerService,
                discovery: discovery,
                ai: ai,
                enabled: enabled
            )
            await prepare(viewModel)

            await viewModel.requestCreate()

            XCTAssertEqual(composerService.createdDrafts.count, 1)
            XCTAssertNil(viewModel.duplicateWarning)
            XCTAssertEqual(discovery.candidateCalls.count, enabled ? 1 : 0)
        }
    }

    func testBackThenSameInputDoesNotRunDetectionAgain() async {
        let composerService = PreflightComposerService()
        let discovery = DiscoveryRedmineServiceSpy()
        discovery.candidateResults = [.success([candidate])]
        let ai = SessionAIServiceMock(plans: [.fragments([
            #"{"duplicates":[{"id":7,"confidence":"medium","reason":"similar"}]}"#
        ])])
        let viewModel = makeViewModel(
            composerService: composerService,
            discovery: discovery,
            ai: ai,
            enabled: true
        )
        await prepare(viewModel)
        await viewModel.requestCreate()
        viewModel.dismissDuplicateWarning()

        await viewModel.requestCreate()

        XCTAssertEqual(discovery.candidateCalls.count, 1)
        XCTAssertEqual(composerService.createdDrafts.count, 1)
    }

    func testOpenExistingIssueKeepsDraft() async {
        let composerService = PreflightComposerService()
        let discovery = DiscoveryRedmineServiceSpy()
        discovery.candidateResults = [.success([candidate])]
        let ai = SessionAIServiceMock(plans: [.fragments([
            #"{"duplicates":[{"id":7,"confidence":"low","reason":"possible"}]}"#
        ])])
        let viewModel = makeViewModel(
            composerService: composerService,
            discovery: discovery,
            ai: ai,
            enabled: true
        )
        await prepare(viewModel)
        let originalDraft = viewModel.draft
        var openedID: Int?
        viewModel.onOpenExistingIssue = { openedID = $0 }
        await viewModel.requestCreate()

        viewModel.openExistingIssueFromWarning()

        XCTAssertEqual(openedID, 7)
        XCTAssertEqual(viewModel.draft, originalDraft)
        XCTAssertNotNil(viewModel.duplicateWarning)
    }

    func testEmptySubjectAndDescriptionSkipDetectionAndUseExistingValidation() async {
        let composerService = PreflightComposerService()
        let discovery = DiscoveryRedmineServiceSpy()
        let ai = SessionAIServiceMock()
        let viewModel = makeViewModel(
            composerService: composerService,
            discovery: discovery,
            ai: ai,
            enabled: true
        )
        await viewModel.loadMetadata()

        await viewModel.requestCreate()

        XCTAssertTrue(discovery.candidateCalls.isEmpty)
        XCTAssertTrue(composerService.createdDrafts.isEmpty)
        XCTAssertEqual(viewModel.validationMessage, "題名を入力してください。")
    }

    private func prepare(_ viewModel: IssueComposerViewModel) async {
        await viewModel.loadMetadata()
        viewModel.draft.subject = "Auth failure"
        viewModel.draft.description = "Cannot sign in"
    }

    private func makeViewModel(
        composerService: PreflightComposerService,
        discovery: DiscoveryRedmineServiceSpy,
        ai: SessionAIServiceMock,
        enabled: Bool
    ) -> IssueComposerViewModel {
        let settings = AISettingsController(
            configurationStore: InMemoryAIConfigurationStore(configuration: AIConfiguration(
                isEnabled: enabled,
                modelId: "model",
                region: "ap-northeast-1",
                hasConsentedToExternalTransfer: enabled
            )),
            credentialStore: InMemoryAICredentialStore(
                credential: BedrockCredential(accessKeyId: "a", secretAccessKey: "s", sessionToken: nil)
            ),
            aiService: ai
        )
        let duplicateDetection = DuplicateDetectionSession(
            context: .stub(),
            projectIdentifier: project.identifier,
            redmineService: discovery,
            runner: AIStructuredTaskRunner(service: ai)
        )
        return IssueComposerViewModel(
            project: project,
            context: .stub(),
            service: composerService,
            aiService: ai,
            settingsController: settings,
            duplicateDetection: duplicateDetection
        )
    }

    private var candidate: IssueSearchCandidate {
        IssueSearchCandidate(
            id: 7,
            title: "Existing auth failure",
            excerpt: "Cannot sign in",
            isClosed: false,
            updatedOn: nil
        )
    }
}

private final class PreflightComposerService: RedmineService, @unchecked Sendable {
    private(set) var createdDrafts: [IssueDraft] = []

    func loadIssueCreationMetadata(
        _ ctx: RedmineServerContext,
        projectIdentifier: String
    ) async -> Result<IssueCreationMetadata, AppError> {
        .success(IssueCreationMetadata(
            trackers: [Tracker(id: 1, name: "Bug")],
            priorities: [IssuePriority(id: 2, name: "Normal", isDefault: true)]
        ))
    }

    func createIssue(
        _ ctx: RedmineServerContext,
        draft: IssueDraft
    ) async -> Result<Issue, AppError> {
        createdDrafts.append(draft)
        return .success(Issue(id: 99, subject: draft.subject, description: draft.description))
    }

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        .success(RedmineUser(id: 1, displayName: "Tester"))
    }
    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> { .success([]) }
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
    func refreshIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }
    func updateIssueDescription(
        _ ctx: RedmineServerContext,
        issueId: Int,
        description: String
    ) async -> Result<Issue, AppError> { .failure(.notFound) }
    func addComment(
        _ ctx: RedmineServerContext,
        issueId: Int,
        notes: String
    ) async -> Result<Issue, AppError> { .failure(.notFound) }
    func updateComment(
        _ ctx: RedmineServerContext,
        issueId: Int,
        journalId: Int,
        notes: String
    ) async -> Result<Issue, AppError> { .failure(.notFound) }
    func loadWikiIndex(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<[WikiPageSummary], AppError> { .success([]) }
    func loadWikiPage(
        _ ctx: RedmineServerContext,
        projectId: String,
        title: String
    ) async -> Result<WikiPage, AppError> { .failure(.notFound) }
    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> { .success(IssueFilterMetadata()) }
    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }
    func searchIssueCandidates(
        _ ctx: RedmineServerContext,
        query: String,
        projectIdentifier: String?,
        limit: Int,
        allWords: Bool
    ) async -> Result<[IssueSearchCandidate], AppError> { .success([]) }
    func loadProjectIssueAggregate(
        _ ctx: RedmineServerContext,
        project: Project
    ) async -> Result<ProjectIssueAggregate, AppError> {
        .success(DiscoveryRedmineServiceSpy.emptyAggregate(project.name))
    }
}
