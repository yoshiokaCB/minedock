import XCTest
@testable import MinedockKit

/// タスク 9.1 / 9.3 の `AppCoordinator` 統合ロジックの検証。
///
/// シェル UI（タスク 10.3）はここでは扱わず、コーディネータのファンアウト/活性化のみを検証する。
@MainActor
final class AppCoordinatorTests: XCTestCase {

    // MARK: - ヘルパー

    private func makeContext(format: ContentFormat) -> RedmineServerContext {
        RedmineServerContext(
            serverId: ServerID(),
            baseURL: URL(string: "https://redmine.example.com")!,
            contentFormat: format,
            apiKey: "key"
        )
    }

    private func makeProject(
        id: Int = 9,
        identifier: String = "alpha",
        name: String = "Alpha"
    ) -> Project {
        Project(id: id, identifier: identifier, name: name)
    }

    private func makeCoordinatorWithActiveServer(
        redmineService: RedmineService = StubRedmineService(),
        contentFormat: ContentFormat = .markdown,
        aiService: AIService = DisabledAIService(),
        aiSettingsController: AISettingsController? = nil
    ) async -> AppCoordinator {
        let store = InMemoryServerStore()
        let keychain = InMemoryKeychainService()
        let server = RedmineServer(
            name: "Main",
            baseURL: URL(string: "https://redmine.example.com")!,
            contentFormat: contentFormat
        )
        try? store.upsert(server)
        try? keychain.storeAPIKey("secret", for: server.id)

        let coordinator = makeCoordinator(
            redmineService: redmineService,
            serverStore: store,
            keychainService: keychain,
            aiService: aiService,
            aiSettingsController: aiSettingsController
        )
        await coordinator.selectServer(server.id)
        return coordinator
    }

    private func makeCoordinator(
        redmineService: RedmineService,
        serverStore: ServerStore = InMemoryServerStore(),
        keychainService: KeychainService = InMemoryKeychainService(),
        contentRenderer: ContentRenderer = CompositeContentRenderer(),
        aiService: AIService = DisabledAIService(),
        aiSettingsController: AISettingsController? = nil
    ) -> AppCoordinator {
        let settingsController = aiSettingsController ?? makeAISettingsController(
            isEnabled: false,
            aiService: aiService
        )
        return AppCoordinator(
            redmineService: redmineService,
            keychainService: keychainService,
            serverStore: serverStore,
            cacheStore: SpyCacheStore(),
            contentRenderer: contentRenderer,
            localFileService: DefaultLocalFileService(),
            aiService: aiService,
            aiSettingsController: settingsController,
            theme: .light
        )
    }

    private func makeAISettingsController(
        isEnabled: Bool,
        aiService: AIService
    ) -> AISettingsController {
        var configuration = AIConfiguration.default
        configuration.isEnabled = isEnabled
        configuration.hasConsentedToExternalTransfer = isEnabled
        configuration.modelId = isEnabled ? "test-model" : ""
        let credential = isEnabled
            ? BedrockCredential(
                accessKeyId: "test-key",
                secretAccessKey: "test-secret",
                sessionToken: nil
            )
            : nil
        return AISettingsController(
            configurationStore: InMemoryAIConfigurationStore(configuration: configuration),
            credentialStore: InMemoryAICredentialStore(credential: credential),
            aiService: aiService
        )
    }

    private func makeCoordinatorWithActiveAndTargetServers(
        redmineService: RedmineService,
        aiService: AIService = DisabledAIService(),
        aiSettingsController: AISettingsController? = nil
    ) async -> (coordinator: AppCoordinator, activeServer: RedmineServer, targetServer: RedmineServer) {
        let store = InMemoryServerStore()
        let keychain = InMemoryKeychainService()
        let activeServer = RedmineServer(
            name: "Main",
            baseURL: URL(string: "https://redmine.example.com")!,
            contentFormat: .markdown
        )
        let targetServer = RedmineServer(
            name: "Next",
            baseURL: URL(string: "https://next.example.com")!,
            contentFormat: .markdown
        )
        try? store.upsert(activeServer)
        try? store.upsert(targetServer)
        try? keychain.storeAPIKey("secret", for: activeServer.id)
        try? keychain.storeAPIKey("next-secret", for: targetServer.id)

        let coordinator = makeCoordinator(
            redmineService: redmineService,
            serverStore: store,
            keychainService: keychain,
            aiService: aiService,
            aiSettingsController: aiSettingsController
        )
        await coordinator.selectServer(activeServer.id)
        return (coordinator, activeServer, targetServer)
    }

    private func makeCoordinatorWithExpandedEditorOnlyDirtyDescriptionSession(
        issueId: Int = 7
    ) async throws -> AppCoordinator {
        let service = StubAppRedmineService()
        let coordinator = makeCoordinator(redmineService: service)
        _ = try await prepareExpandedEditorOnlyDirtyDescriptionSession(
            in: coordinator,
            service: service,
            issueId: issueId
        )
        return coordinator
    }

    @discardableResult
    private func prepareExpandedEditorOnlyDirtyDescriptionSession(
        in coordinator: AppCoordinator,
        service: StubAppRedmineService,
        issueId: Int = 7,
        description: String = "Body"
    ) async throws -> IssueTab {
        let issue = Issue(
            id: issueId,
            subject: "Sheet Dirty",
            description: description,
            journals: []
        )
        service.issueDetailResults[issueId] = .success(issue)
        let context = coordinator.serverViewModel.activeContext ?? makeContext(format: .markdown)
        coordinator.activate(context: context)

        await coordinator.issueViewModel.openIssue(issueId)
        coordinator.issueViewModel.beginDescriptionEdit(tabId: issueId)

        let tab = try XCTUnwrap(coordinator.issueViewModel.activeTab)
        let session = try XCTUnwrap(tab.descriptionEdit)

        // draft 差分が無い状態では未保存扱いにならないことを前提にする。
        XCTAssertEqual(session.draft, description)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertFalse(tab.hasUnsavedChanges)
        XCTAssertFalse(coordinator.hasAnyUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true

        // シート未反映フラグのみが未保存判定に伝播することを前提にする。
        XCTAssertEqual(session.draft, description)
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertTrue(tab.hasUnsavedChanges)
        XCTAssertTrue(coordinator.hasAnyUnsavedChanges)
        XCTAssertNil(coordinator.pendingDiscard)

        return tab
    }

    // MARK: - 構築

    func test_init_buildsFeatureViewModels() {
        let coordinator = makeCoordinator(redmineService: StubRedmineService())

        XCTAssertTrue(coordinator.issueViewModel.openTabs.isEmpty)
        XCTAssertEqual(coordinator.treePanelViewModel.selectedTab, .redmine)
        XCTAssertNil(coordinator.serverViewModel.activeContext)
        XCTAssertEqual(coordinator.theme, .light)
        if case .idle = coordinator.treeViewModel.projectsState {} else {
            XCTFail("ツリーは初期状態で idle であるべき")
        }
    }

    // MARK: - 9.3 テーマ追従（両経路を同一トリガで再描画）

    /// `applyTheme(.dark)` 一回で IssueViewModel(Markdown) と WikiViewModel(Textile) の
    /// 両方が再描画（render 再呼び出し）されることを、レンダラ呼び出しの記録で検証する。
    ///
    /// Markdown は出力（生テキスト）がテーマ非依存で描画側が colorScheme 追従するため、
    /// 出力の変化ではなく「両経路が新テーマで再 render される」ことをもって追従を担保する。
    func test_applyTheme_reRendersBothMarkdownAndTextilePaths() async {
        let service = StubAppRedmineService()
        service.issueDetailResults[1] = .success(
            Issue(id: 1, subject: "S", description: "desc", journals: [])
        )
        service.wikiPageResults["Home"] = .success(
            WikiPage(title: "Home", text: "body", updatedOn: nil, author: nil)
        )

        let recorder = RecordingContentRenderer()
        let coordinator = makeCoordinator(redmineService: service, contentRenderer: recorder)

        // Issue は Markdown、Wiki は Textile を経路にする。
        coordinator.issueViewModel.activate(context: makeContext(format: .markdown))
        coordinator.wikiViewModel.activate(context: makeContext(format: .textile))

        await coordinator.issueViewModel.openIssue(1)
        await coordinator.wikiViewModel.load(projectId: "p", title: "Home")

        // Issue は .markdown、Wiki は .html を出力する。
        guard case .markdown? = coordinator.issueViewModel.activeTab?.renderedDescription?.content else {
            return XCTFail("Issue は .markdown を出力するべき")
        }
        guard case .html? = coordinator.wikiViewModel.state.value?.renderedBody.content else {
            return XCTFail("Wiki は .html を出力するべき")
        }

        let baseline = recorder.calls.count

        // 同一トリガ（コーディネータの applyTheme）で両経路を再描画する。
        coordinator.applyTheme(.dark)

        let newCalls = recorder.calls.suffix(from: baseline)
        XCTAssertEqual(coordinator.theme, .dark)
        XCTAssertTrue(
            newCalls.contains { $0.format == .markdown && $0.theme == .dark },
            "Markdown 経路が新テーマで再 render されるべき"
        )
        XCTAssertTrue(
            newCalls.contains { $0.format == .textile && $0.theme == .dark },
            "Textile 経路が新テーマで再 render されるべき"
        )
    }

    func test_applyTheme_sameThemeIsNoOp() {
        let coordinator = makeCoordinator(redmineService: StubRedmineService())
        XCTAssertEqual(coordinator.theme, .light)
        coordinator.applyTheme(.dark)
        XCTAssertEqual(coordinator.theme, .dark)
        coordinator.applyTheme(.dark)
        XCTAssertEqual(coordinator.theme, .dark)
    }

    // MARK: - 1.3 / 2.1 サーバー選択 → ツリー活性化

    func test_selectServer_activatesTreeWithSelectedContext() async {
        let store = InMemoryServerStore()
        let keychain = InMemoryKeychainService()
        let server = RedmineServer(
            name: "Main",
            baseURL: URL(string: "https://redmine.example.com")!,
            contentFormat: .markdown
        )
        try? store.upsert(server)
        try? keychain.storeAPIKey("secret", for: server.id)

        let coordinator = makeCoordinator(
            redmineService: StubRedmineService(),
            serverStore: store,
            keychainService: keychain
        )
        coordinator.serverViewModel.reloadServers()

        await coordinator.selectServer(server.id)

        XCTAssertEqual(coordinator.serverViewModel.activeContext?.serverId, server.id)
        if case .loaded = coordinator.treeViewModel.projectsState {} else {
            XCTFail("サーバー選択でツリーが活性化（loaded）されるべき")
        }
    }

    // MARK: - 2.2 / 3.1 / 4.1 ツリー選択 → 中央ペインで開く

    /// ツリーのチケット選択（`openIssue`）が中央ペインにタブを開き詳細を読み込むこと。
    func test_openIssue_opensTabInCenter() async {
        let service = StubAppRedmineService()
        service.issueDetailResults[42] = .success(
            Issue(id: 42, subject: "Bug", description: "d", journals: [])
        )
        let coordinator = makeCoordinator(redmineService: service)
        coordinator.activate(context: makeContext(format: .markdown))

        await coordinator.openIssue(42)

        XCTAssertEqual(coordinator.issueViewModel.openTabs.count, 1)
        XCTAssertEqual(coordinator.issueViewModel.activeTab?.id, 42)
    }

    /// ツリーの Wiki 選択（`openWiki`）が中央ペインに該当ページを読み込むこと。
    func test_openWiki_loadsPageInCenter() async {
        let service = StubAppRedmineService()
        service.wikiPageResults["Home"] = .success(
            WikiPage(title: "Home", text: "body", updatedOn: nil, author: nil)
        )
        let coordinator = makeCoordinator(redmineService: service)
        coordinator.activate(context: makeContext(format: .markdown))

        await coordinator.openWiki(projectIdentifier: "proj", title: "Home")

        XCTAssertEqual(coordinator.wikiViewModel.state.value?.page.title, "Home")
    }

    // MARK: - 2.2 選択中プロジェクト追跡

    func test_selectProject_tracksSelectedProject() {
        let coordinator = makeCoordinator(redmineService: StubRedmineService())
        let project = makeProject()

        coordinator.selectProject(project)

        XCTAssertEqual(coordinator.selectedProject, project)
    }

    func test_selectServer_resetsSelectedProject() async {
        let project = makeProject()
        let coordinator = await makeCoordinatorWithActiveServer()
        coordinator.selectProject(project)
        XCTAssertEqual(coordinator.selectedProject, project)

        await coordinator.selectServer(coordinator.serverViewModel.servers[0].id)

        XCTAssertNil(coordinator.selectedProject)
    }

    func test_canCreateIssueFromToolbar_reflectsSelectedProjectAndActiveContext() async {
        let inactiveCoordinator = makeCoordinator(redmineService: StubRedmineService())
        XCTAssertFalse(inactiveCoordinator.canCreateIssueFromToolbar)

        inactiveCoordinator.selectProject(makeProject())
        XCTAssertFalse(inactiveCoordinator.canCreateIssueFromToolbar)

        let activeCoordinator = await makeCoordinatorWithActiveServer()
        XCTAssertFalse(activeCoordinator.canCreateIssueFromToolbar)

        activeCoordinator.selectProject(makeProject())
        XCTAssertTrue(activeCoordinator.canCreateIssueFromToolbar)
    }

    func test_presentIssueComposerForSelectedProject_noopsWithoutSelection() async {
        let coordinator = await makeCoordinatorWithActiveServer()

        coordinator.presentIssueComposerForSelectedProject()

        XCTAssertNil(coordinator.composer)
    }

    func test_presentIssueComposerForSelectedProject_usesSelectedProject() async {
        let project = makeProject()
        let coordinator = await makeCoordinatorWithActiveServer()
        coordinator.selectProject(project)

        coordinator.presentIssueComposerForSelectedProject()

        XCTAssertEqual(coordinator.composer?.project, project)
    }

    func test_selectedProjectComposerCreatedFlowOpensTabAndRefreshesTree() async {
        let project = makeProject(id: 7, identifier: "p7", name: "Proj")
        let created = Issue(id: 42, subject: "Created", description: "Body")
        let service = SelectedProjectFlowRedmineService(projects: [project], refreshedIssues: [created])
        service.issuePages = [
            .success(Page(items: [created], offset: 0, limit: 25, totalCount: 1))
        ]
        let coordinator = await makeCoordinatorWithActiveServer(redmineService: service)
        coordinator.selectProject(project)
        coordinator.presentIssueComposerForSelectedProject()

        coordinator.composer?.onCreated?(created)
        for _ in 0..<10 {
            if coordinator.issueViewModel.activeTab?.id == created.id,
               coordinator.treeViewModel.node(projectId: project.id)?.issuesState.value?.items == [created] {
                break
            }
            await Task.yield()
        }

        XCTAssertNil(coordinator.composer)
        XCTAssertEqual(coordinator.issueViewModel.activeTab?.id, created.id)
        XCTAssertEqual(
            coordinator.treeViewModel.node(projectId: project.id)?.issuesState.value?.items,
            [created]
        )
        XCTAssertEqual(service.loadIssuesArguments.map { $0.filter.projectId }, [project.id])
    }

    // MARK: - ai-search-discovery Wave 4 シート調停

    func test_presentSearch_noopsWithoutActiveServer() {
        let coordinator = makeCoordinator(redmineService: StubRedmineService())

        coordinator.presentSearch()

        XCTAssertNil(coordinator.searchViewModel)
    }

    func test_sheetPresentation_isFirstPresentedWinsAcrossComposerSearchAndSummary() async {
        let project = makeProject()

        let searchFirst = await makeCoordinatorWithActiveServer()
        searchFirst.selectProject(project)
        searchFirst.presentSearch()
        searchFirst.presentIssueComposerForSelectedProject()
        searchFirst.presentProjectSummaryForSelectedProject()
        XCTAssertNotNil(searchFirst.searchViewModel)
        XCTAssertNil(searchFirst.composer)
        XCTAssertNil(searchFirst.projectSummarySession)

        let composerFirst = await makeCoordinatorWithActiveServer()
        composerFirst.selectProject(project)
        composerFirst.presentIssueComposerForSelectedProject()
        composerFirst.presentSearch()
        composerFirst.presentProjectSummaryForSelectedProject()
        XCTAssertNotNil(composerFirst.composer)
        XCTAssertNil(composerFirst.searchViewModel)
        XCTAssertNil(composerFirst.projectSummarySession)

        let summaryFirst = await makeCoordinatorWithActiveServer()
        summaryFirst.selectProject(project)
        summaryFirst.presentProjectSummaryForSelectedProject()
        summaryFirst.presentSearch()
        summaryFirst.presentIssueComposerForSelectedProject()
        XCTAssertNotNil(summaryFirst.projectSummarySession)
        XCTAssertNil(summaryFirst.searchViewModel)
        XCTAssertNil(summaryFirst.composer)
    }

    func test_searchResultSelection_dismissesSearchBeforeOpeningIssueTab() async throws {
        let service = StubAppRedmineService()
        service.issueDetailResults[42] = .success(
            Issue(id: 42, subject: "Search result", description: "Body")
        )
        let coordinator = await makeCoordinatorWithActiveServer(redmineService: service)
        coordinator.presentSearch()
        let search = try XCTUnwrap(coordinator.searchViewModel)

        search.selectResult(42)

        XCTAssertNil(coordinator.searchViewModel)
        for _ in 0..<10 {
            if coordinator.issueViewModel.activeTab?.id == 42 { break }
            await Task.yield()
        }
        XCTAssertEqual(coordinator.issueViewModel.activeTab?.id, 42)
    }

    func test_composerOpenExistingIssueCallback_keepsComposerPresented() async throws {
        let project = makeProject()
        let service = StubAppRedmineService()
        service.issueDetailResults[7] = .success(
            Issue(id: 7, subject: "Possible duplicate", description: "Body")
        )
        let coordinator = await makeCoordinatorWithActiveServer(redmineService: service)
        coordinator.selectProject(project)
        coordinator.presentIssueComposerForSelectedProject()
        let composer = try XCTUnwrap(coordinator.composer)

        composer.onOpenExistingIssue?(7)

        for _ in 0..<10 {
            if coordinator.issueViewModel.activeTab?.id == 7 { break }
            await Task.yield()
        }
        XCTAssertTrue(coordinator.composer === composer)
        XCTAssertEqual(coordinator.issueViewModel.activeTab?.id, 7)
    }

    func test_switchingServers_discardsPreviousSearchResultsWarningsAndSummaryContent() async throws {
        let project = makeProject()
        let oldIssue = Issue(id: 81, subject: "Old server result", description: "Old")
        let service = StubAppRedmineService()
        service.projects = [project]
        service.searchIssuesResult = .success(
            Page(items: [oldIssue], offset: 0, limit: 25, totalCount: 1)
        )
        service.projectAggregateResult = .success(
            ProjectIssueAggregate(
                projectName: project.name,
                totalIssueCount: 1,
                statusDistribution: [StatusCount(statusName: "Open", count: 1)],
                recentIssues: [],
                highPriorityOpenIssues: []
            )
        )
        // 検索は計画に加えてリランキングでもストリームを消費するため、サマリーの応答は
        // FIFO ではなく種別キーで固定し、検索側の呼び出し回数に左右されないようにする。
        let aiService = SessionAIServiceMock(
            plans: [.failure(.disabled)],
            plansByKind: [.projectSummary: .fragments(["Old server summary"])]
        )
        let settings = makeAISettingsController(isEnabled: true, aiService: aiService)
        let setup = await makeCoordinatorWithActiveAndTargetServers(
            redmineService: service,
            aiService: aiService,
            aiSettingsController: settings
        )

        setup.coordinator.presentSearch()
        let search = try XCTUnwrap(setup.coordinator.searchViewModel)
        search.queryText = "old warning"
        await search.submit()
        XCTAssertEqual(search.resultsState.value?.items, [oldIssue])
        XCTAssertNotNil(search.interpretationNotice)

        await setup.coordinator.selectServer(setup.targetServer.id)
        XCTAssertNil(setup.coordinator.searchViewModel)

        setup.coordinator.presentSearch()
        let freshSearch = try XCTUnwrap(setup.coordinator.searchViewModel)
        XCTAssertTrue(freshSearch.resultsState.isIdle)
        XCTAssertNil(freshSearch.interpretationNotice)
        XCTAssertTrue(freshSearch.unresolvedHints.isEmpty)
        setup.coordinator.dismissSearch()

        setup.coordinator.selectProject(project)
        setup.coordinator.presentProjectSummaryForSelectedProject()
        let summary = try XCTUnwrap(setup.coordinator.projectSummarySession)
        await summary.run()
        guard case .completed(let text) = summary.phase else {
            return XCTFail("旧サーバーのサマリー内容が生成済みであるべき")
        }
        XCTAssertEqual(text, "Old server summary")

        await setup.coordinator.selectServer(setup.activeServer.id)
        XCTAssertNil(setup.coordinator.searchViewModel)
        XCTAssertNil(setup.coordinator.projectSummarySession)

        setup.coordinator.selectProject(project)
        setup.coordinator.presentProjectSummaryForSelectedProject()
        let freshSummary = try XCTUnwrap(setup.coordinator.projectSummarySession)
        XCTAssertEqual(freshSummary.phase, .idle)
        XCTAssertTrue(freshSummary.aggregateState.isIdle)
        XCTAssertNil(freshSummary.validationMessage)
    }

    // MARK: - 5.1 破棄確認ゲート

    /// シート未反映フラグのみが真のタブを閉じると破棄確認が出ること。
    func test_requestCloseTab_promptsDiscardWhenOnlyExpandedEditorHasUnappliedChanges() async throws {
        let coordinator = try await makeCoordinatorWithExpandedEditorOnlyDirtyDescriptionSession()
        let tab = try XCTUnwrap(coordinator.issueViewModel.activeTab)
        let session = try XCTUnwrap(tab.descriptionEdit)
        XCTAssertEqual(session.draft, "Body")
        XCTAssertTrue(session.expandedEditorHasUnappliedChanges)

        coordinator.requestCloseTab(tab.id)

        XCTAssertEqual(
            coordinator.pendingDiscard?.message,
            "このタブには未保存の編集内容があります。破棄して閉じますか？"
        )
        XCTAssertEqual(coordinator.issueViewModel.openTabs.map(\.id), [tab.id])
    }

    /// シート未反映フラグのみが真の状態でサーバーを切り替えると破棄確認が出ること。
    func test_selectServer_promptsDiscardWhenOnlyExpandedEditorHasUnappliedChanges() async throws {
        let service = StubAppRedmineService()
        let setup = await makeCoordinatorWithActiveAndTargetServers(redmineService: service)
        let tab = try await prepareExpandedEditorOnlyDirtyDescriptionSession(
            in: setup.coordinator,
            service: service
        )
        let session = try XCTUnwrap(tab.descriptionEdit)
        XCTAssertEqual(session.draft, "Body")
        XCTAssertTrue(session.expandedEditorHasUnappliedChanges)

        await setup.coordinator.selectServer(setup.targetServer.id)

        XCTAssertEqual(
            setup.coordinator.pendingDiscard?.message,
            "未保存の編集内容があります。破棄してサーバーを切り替えますか？"
        )
        XCTAssertEqual(setup.coordinator.serverViewModel.activeContext?.serverId, setup.activeServer.id)
    }

    /// シート未反映フラグのみが真の状態で終了判定すると破棄確認が出ること。
    func test_requestApplicationTerminationConfirmation_promptsDiscardWhenOnlyExpandedEditorHasUnappliedChanges() async throws {
        let coordinator = try await makeCoordinatorWithExpandedEditorOnlyDirtyDescriptionSession()
        let tab = try XCTUnwrap(coordinator.issueViewModel.activeTab)
        let session = try XCTUnwrap(tab.descriptionEdit)
        XCTAssertEqual(session.draft, "Body")
        XCTAssertTrue(session.expandedEditorHasUnappliedChanges)
        var didConfirm = false

        let canTerminate = coordinator.requestApplicationTerminationConfirmation {
            didConfirm = true
        }

        XCTAssertFalse(canTerminate)
        XCTAssertEqual(
            coordinator.pendingDiscard?.message,
            "未保存の編集内容があります。破棄してアプリを終了しますか？"
        )
        XCTAssertFalse(didConfirm)
    }

    // MARK: - 5.4 ショートカットアクション

    func test_closeActiveTab_closesActiveIssueTab() async {
        let service = StubAppRedmineService()
        service.issueDetailResults[7] = .success(
            Issue(id: 7, subject: "S", description: "d", journals: [])
        )
        let coordinator = makeCoordinator(redmineService: service)
        coordinator.issueViewModel.activate(context: makeContext(format: .markdown))
        await coordinator.issueViewModel.openIssue(7)
        XCTAssertEqual(coordinator.issueViewModel.openTabs.count, 1)

        coordinator.closeActiveTab()
        XCTAssertTrue(coordinator.issueViewModel.openTabs.isEmpty)
    }

    func test_focusActions_setRequestedFocus() {
        let coordinator = makeCoordinator(redmineService: StubRedmineService())
        coordinator.focusSidebar()
        XCTAssertEqual(coordinator.requestedFocus, .sidebar)
        coordinator.focusContent()
        XCTAssertEqual(coordinator.requestedFocus, .content)
    }
}

/// Issue 詳細・Wiki ページの両方を固定結果で返す統合テスト用スタブ。
final class StubAppRedmineService: RedmineService, @unchecked Sendable {
    var projects: [Project] = []
    var issueDetailResults: [Int: Result<Issue, AppError>] = [:]
    var wikiPageResults: [String: Result<WikiPage, AppError>] = [:]
    var searchIssuesResult: Result<Page<Issue>, AppError>?
    var projectAggregateResult: Result<ProjectIssueAggregate, AppError>?

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        .success(RedmineUser(id: 1, displayName: "Tester"))
    }

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        .success(projects)
    }

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        issueDetailResults[id] ?? .failure(.notFound)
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
        wikiPageResults[title] ?? .failure(.notFound)
    }

    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> {
        .success(IssueFilterMetadata())
    }

    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        searchIssuesResult
            ?? .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    /// AI 有効時は計画が縮退しても展開検索の経路を通るため、`searchIssuesResult` と
    /// 同じ内容を固定集合として返し、どちらの経路でもスタブの挙動を揃える。
    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError> {
        switch searchIssuesResult {
        case .success(let page):
            return .success(
                ExpandedSearchOutcome(
                    issues: page.items,
                    votesByID: Dictionary(uniqueKeysWithValues: page.items.map { ($0.id, 1) }),
                    executedQueries: plan.queries,
                    failedQueries: [],
                    didTruncateCandidates: false,
                    totalCandidateCount: page.items.count
                )
            )
        case .failure(let error):
            return .failure(error)
        case nil:
            return .success(
                ExpandedSearchOutcome(
                    issues: [],
                    votesByID: [:],
                    executedQueries: plan.queries,
                    failedQueries: [],
                    didTruncateCandidates: false,
                    totalCandidateCount: 0
                )
            )
        }
    }

    func loadProjectIssueAggregate(
        _ ctx: RedmineServerContext,
        project: Project
    ) async -> Result<ProjectIssueAggregate, AppError> {
        projectAggregateResult
            ?? .success(
                ProjectIssueAggregate(
                    projectName: project.name,
                    totalIssueCount: 0,
                    statusDistribution: [],
                    recentIssues: [],
                    highPriorityOpenIssues: []
                )
            )
    }
}

/// 選択中プロジェクトからの作成完了フローを固定結果で返す統合テスト用スタブ。
final class SelectedProjectFlowRedmineService: RedmineService, @unchecked Sendable {
    let projects: [Project]
    let refreshedIssues: [Issue]
    var issuePages: [Result<Page<Issue>, AppError>] = []
    private(set) var loadIssuesArguments: [(filter: IssueFilter, page: PageRequest)] = []

    init(projects: [Project], refreshedIssues: [Issue]) {
        self.projects = projects
        self.refreshedIssues = refreshedIssues
    }

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        .success(RedmineUser(id: 1, displayName: "Tester"))
    }

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        .success(projects)
    }

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        loadIssuesArguments.append((filter, page))
        if issuePages.isEmpty {
            return .success(
                Page(
                    items: refreshedIssues,
                    offset: page.offset,
                    limit: page.limit,
                    totalCount: refreshedIssues.count
                )
            )
        }
        return issuePages.removeFirst()
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        guard let issue = refreshedIssues.first(where: { $0.id == id }) else {
            return .failure(.notFound)
        }
        return .success(issue)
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
