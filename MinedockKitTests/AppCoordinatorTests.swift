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

    private func makeCoordinator(
        redmineService: RedmineService,
        serverStore: ServerStore = InMemoryServerStore(),
        keychainService: KeychainService = InMemoryKeychainService(),
        contentRenderer: ContentRenderer = CompositeContentRenderer()
    ) -> AppCoordinator {
        AppCoordinator(
            redmineService: redmineService,
            keychainService: keychainService,
            serverStore: serverStore,
            cacheStore: SpyCacheStore(),
            contentRenderer: contentRenderer,
            localFileService: DefaultLocalFileService(),
            theme: .light
        )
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

    /// `applyTheme(.dark)` 一回で IssueViewModel(Markdown/.attributed) と
    /// WikiViewModel(Textile/.html) の両方が再描画されることを、出力の変化で検証する。
    func test_applyTheme_reRendersBothMarkdownAndTextilePaths() async {
        let service = StubAppRedmineService()
        service.issueDetailResults[1] = .success(
            Issue(id: 1, subject: "S", description: "desc", journals: [])
        )
        service.wikiPageResults["Home"] = .success(
            WikiPage(title: "Home", text: "body", updatedOn: nil, author: nil)
        )

        let coordinator = makeCoordinator(
            redmineService: service,
            contentRenderer: CompositeContentRenderer()
        )

        // Issue は Markdown(.attributed)、Wiki は Textile(.html) を経路にする。
        coordinator.issueViewModel.activate(context: makeContext(format: .markdown))
        coordinator.wikiViewModel.activate(context: makeContext(format: .textile))

        await coordinator.issueViewModel.openIssue(1)
        await coordinator.wikiViewModel.load(projectId: "p", title: "Home")

        guard case .attributed(let lightAttr)? = coordinator.issueViewModel.activeTab?.renderedDescription?.content else {
            return XCTFail("Issue は .attributed を出力するべき")
        }
        guard case .html(let lightHTML) = coordinator.wikiViewModel.state.value?.renderedBody.content else {
            return XCTFail("Wiki は .html を出力するべき")
        }

        // 同一トリガ（コーディネータの applyTheme）で両経路を再描画する。
        coordinator.applyTheme(.dark)

        guard case .attributed(let darkAttr)? = coordinator.issueViewModel.activeTab?.renderedDescription?.content else {
            return XCTFail("Issue は再描画後も .attributed を出力するべき")
        }
        guard case .html(let darkHTML) = coordinator.wikiViewModel.state.value?.renderedBody.content else {
            return XCTFail("Wiki は再描画後も .html を出力するべき")
        }

        XCTAssertEqual(coordinator.theme, .dark)
        XCTAssertNotEqual(lightAttr, darkAttr, "Markdown(.attributed) がテーマ変更で再描画されていない")
        XCTAssertNotEqual(lightHTML, darkHTML, "Textile(.html) がテーマ変更で再描画されていない")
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
    var issueDetailResults: [Int: Result<Issue, AppError>] = [:]
    var wikiPageResults: [String: Result<WikiPage, AppError>] = [:]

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
}
