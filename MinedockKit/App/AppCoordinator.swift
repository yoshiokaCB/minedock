import Foundation
import Combine

/// 確認待ちの破棄操作。
struct PendingDiscard: Identifiable {
    let id = UUID()
    let message: String
    let onConfirm: @MainActor () -> Void
}

/// アプリ全体の状態とフィーチャー ViewModel を束ねるコーディネータ（タスク 9.1, 9.3）。
///
/// View に依存しないテスト可能な統合点。実アプリの既定サービス（`DefaultRedmineService` /
/// `SystemKeychainService` / `FileServerStore` / `InMemoryCacheStore` / 各レンダラ）から
/// 構築する一方、テストではプロトコル経由でダブルを注入できる。
///
/// 責務:
/// - 各フィーチャー ViewModel（Server / ProjectTree / ProjectTreePanel / Issue / Wiki）を所有する。
/// - テーマ追従: `applyTheme(_:)` で Issue/Wiki 両 ViewModel へファンアウトし、開いている
///   全タブ/ページを同一トリガで再描画する（要件 5.3）。
/// - サーバー選択を起点にプロジェクトツリーをアクティブ化する（要件 1.3, 2.1）。
@MainActor
final class AppCoordinator: ObservableObject {
    /// サーバー管理（一覧・登録・切替・削除）。
    let serverViewModel: ServerViewModel
    /// プロジェクトツリー（取得・遅延展開・ページネーション）。
    let treeViewModel: ProjectTreeViewModel
    /// 左ペインのタブ（Redmine / ローカルファイル）切替。
    let treePanelViewModel: ProjectTreePanelViewModel
    /// チケットタブ管理・本文描画。
    let issueViewModel: IssueViewModel
    /// Wiki ページ表示・本文描画。
    let wikiViewModel: WikiViewModel
    /// ローカルファイルブラウズ（左ペインのローカルタブ）。
    let localFileService: LocalFileService
    private let redmineService: RedmineService
    private let aiService: AIService
    private let aiSettingsController: AISettingsController
    private let issueViewHistory: IssueViewHistoryStore

    /// 現在アプリ全体へ適用中のテーマ。
    @Published private(set) var theme: AppTheme
    /// ツリーで最後に操作されたプロジェクト。サーバー切替で nil にリセットされる。
    @Published private(set) var selectedProject: Project?

    /// ショートカットからの要求フォーカス（View が `@FocusState` へ反映する）。
    @Published var requestedFocus: ShellPane?
    /// チケット作成フォームのシート表示を駆動する。
    @Published var composer: IssueComposerViewModel?
    /// チケット検索シートの表示を駆動する。
    @Published var searchViewModel: SearchViewModel?
    /// プロジェクトサマリーシートの表示を駆動する。
    @Published var projectSummarySession: ProjectSummarySession?
    /// 未保存変更の破棄確認ダイアログを駆動する。
    @Published var pendingDiscard: PendingDiscard?

    init(
        redmineService: RedmineService,
        keychainService: KeychainService,
        serverStore: ServerStore,
        cacheStore: CacheStore,
        contentRenderer: ContentRenderer,
        localFileService: LocalFileService,
        aiService: AIService = DisabledAIService(),
        aiSettingsController: AISettingsController = AIEnvironment.shared.settings,
        issueViewHistory: IssueViewHistoryStore = InMemoryIssueViewHistoryStore(),
        theme: AppTheme = .light
    ) {
        self.theme = theme
        self.localFileService = localFileService
        self.redmineService = redmineService
        self.aiService = aiService
        self.aiSettingsController = aiSettingsController
        self.issueViewHistory = issueViewHistory

        self.serverViewModel = ServerViewModel(
            redmineService: redmineService,
            keychainService: keychainService,
            serverStore: serverStore,
            cacheStore: cacheStore
        )
        self.treeViewModel = ProjectTreeViewModel(redmineService: redmineService)
        self.treePanelViewModel = ProjectTreePanelViewModel()
        self.issueViewModel = IssueViewModel(
            redmineService: redmineService,
            contentRenderer: contentRenderer,
            aiService: aiService,
            issueViewHistory: issueViewHistory,
            theme: theme
        )
        self.wikiViewModel = WikiViewModel(
            redmineService: redmineService,
            contentRenderer: contentRenderer,
            theme: theme
        )
    }

    /// 実アプリの既定サービスから構築する。`RootView` が利用する。
    ///
    /// 失敗し得る `FileServerStore` の生成に失敗した場合は、永続化なしのインメモリ実装へ
    /// フォールバックして起動を妨げない（要件 6.4: 起動 3 秒以内・UI をブロックしない）。
    static func makeDefault() -> AppCoordinator {
        let cacheStore = InMemoryCacheStore()
        let redmineService = DefaultRedmineService(cache: cacheStore)

        // UI テスト時はユーザーの実データ（サーバー一覧・Keychain）を汚染しないよう、
        // 指定ディレクトリのストアとインメモリ Keychain に差し替える。
        let serverStore: ServerStore
        let keychainService: KeychainService
        if let testDir = ProcessInfo.processInfo.environment["MINEDOCK_UITEST_STORE_DIR"] {
            let url = URL(fileURLWithPath: testDir, isDirectory: true)
            serverStore = (try? FileServerStore(directory: url)) ?? InMemoryServerStore()
            keychainService = InMemoryKeychainService()
        } else {
            serverStore = (try? FileServerStore()) ?? InMemoryServerStore()
            keychainService = SystemKeychainService()
        }
        let aiEnvironment = AIEnvironment.shared

        return AppCoordinator(
            redmineService: redmineService,
            keychainService: keychainService,
            serverStore: serverStore,
            cacheStore: cacheStore,
            contentRenderer: CompositeContentRenderer(),
            localFileService: DefaultLocalFileService(),
            aiService: aiEnvironment.service,
            aiSettingsController: aiEnvironment.settings,
            issueViewHistory: aiEnvironment.issueViewHistory
        )
    }

    // MARK: - 5.3 テーマ追従

    /// アプリ全体のテーマを適用し、開いている全チケットタブ/Wiki ページを再描画する。
    ///
    /// Markdown（環境追従）と Textile（WebView/`.html`）の両経路が同一呼び出しで
    /// 再レンダリングされるよう、Issue/Wiki 両 ViewModel へ必ずファンアウトする（要件 5.3）。
    func applyTheme(_ theme: AppTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        issueViewModel.updateTheme(theme)
        wikiViewModel.updateTheme(theme)
    }

    // MARK: - 1.3 / 2.1 サーバー選択 → ツリーアクティブ化

    /// 指定サーバーをアクティブにし、得られたコンテキストでツリー/各 ViewModel を活性化する。
    ///
    /// ネットワーク取得（プロジェクト一覧）は `treeViewModel.activate` 内で非同期に行われ、
    /// UI をブロックしない（要件 6.3, 6.4）。
    func selectServer(_ serverId: ServerID) async {
        guard !hasAnyUnsavedChanges else {
            pendingDiscard = PendingDiscard(
                message: "未保存の編集内容があります。破棄してサーバーを切り替えますか？"
            ) { [weak self] in
                guard let self else { return }
                self.discardAllUnsavedChanges()
                Task { await self.selectServerNow(serverId) }
            }
            return
        }

        await selectServerNow(serverId)
    }

    private func selectServerNow(_ serverId: ServerID) async {
        selectedProject = nil
        dismissSearch()
        dismissProjectSummary()
        await serverViewModel.selectServer(serverId)
        guard let context = serverViewModel.activeContext else { return }
        activate(context: context)
        await treeViewModel.activate(context: context)
    }

    /// 取得済みコンテキストを各ツリー以外の ViewModel へ伝搬する（描画前の同期セットアップ）。
    func activate(context: RedmineServerContext) {
        issueViewModel.activate(context: context)
        wikiViewModel.activate(context: context)
    }

    // MARK: - 2.2 / 3.1 / 4.1 ツリー選択 → 中央ペインで開く

    /// ツリーで選択されたチケットを中央ペインのタブで開く（要件 3.1, 3.3）。
    func openIssue(_ id: Int) async {
        await issueViewModel.openIssue(id)
    }

    /// コンポーザを表示したまま、既存チケットを中央ペインのタブで開く。
    func openIssueKeepingComposer(_ id: Int) async {
        await issueViewModel.openIssue(id)
    }

    /// ツリーで最後に操作されたプロジェクトを記録する。
    func selectProject(_ project: Project) {
        selectedProject = project
    }

    /// ツリーで選択された Wiki ページを中央ペインで開く（要件 4.1）。
    func openWiki(projectIdentifier: String, title: String) async {
        await wikiViewModel.load(projectId: projectIdentifier, title: title)
    }

    // MARK: - 5.4 ショートカットアクション

    /// 左ペインへフォーカスを移す。
    func focusSidebar() { requestedFocus = .sidebar }

    /// 中央ペインへフォーカスを移す。
    func focusContent() { requestedFocus = .content }

    /// アクティブなチケットタブを閉じる（無ければ何もしない）。
    func closeActiveTab() {
        guard let id = issueViewModel.activeTabId else { return }
        requestCloseTab(id)
    }

    /// 中央ペインのアクティブコンテンツを再読み込みする。
    ///
    /// チケットタブがアクティブならその詳細を、無ければ表示中の Wiki を再取得する。
    func reloadActive() async {
        if let id = issueViewModel.activeTabId {
            await issueViewModel.retry(tabId: id)
        } else {
            await wikiViewModel.reload()
        }
    }

    // MARK: - 5.1 破棄確認ゲート

    var hasAnyUnsavedChanges: Bool {
        issueViewModel.hasUnsavedChanges || (composer?.hasUnsavedChanges ?? false)
    }

    func requestCloseTab(_ id: IssueTab.ID) {
        guard let tab = issueViewModel.openTabs.first(where: { $0.id == id }) else { return }
        guard tab.hasUnsavedChanges else {
            issueViewModel.closeTab(id)
            return
        }

        pendingDiscard = PendingDiscard(
            message: "このタブには未保存の編集内容があります。破棄して閉じますか？"
        ) { [weak self] in
            self?.issueViewModel.closeTab(id)
        }
    }

    func requestDismissComposer() {
        guard let composer else { return }
        guard composer.hasUnsavedChanges else {
            self.composer = nil
            return
        }

        pendingDiscard = PendingDiscard(
            message: "作成中のチケットがあります。入力内容を破棄しますか？"
        ) { [weak self] in
            self?.composer = nil
        }
    }

    func requestCancelDescriptionEdit(tabId: IssueTab.ID) {
        guard
            let tab = issueViewModel.openTabs.first(where: { $0.id == tabId }),
            let session = tab.descriptionEdit
        else { return }

        guard session.hasUnsavedChanges else {
            issueViewModel.cancelDescriptionEdit(tabId: tabId)
            return
        }

        pendingDiscard = PendingDiscard(
            message: "編集中の説明があります。入力内容を破棄しますか？"
        ) { [weak self] in
            self?.issueViewModel.cancelDescriptionEdit(tabId: tabId)
        }
    }

    func requestCancelCommentEdit(tabId: IssueTab.ID) {
        guard
            let tab = issueViewModel.openTabs.first(where: { $0.id == tabId }),
            let session = tab.commentEdit
        else { return }

        guard session.hasUnsavedChanges else {
            issueViewModel.cancelCommentEdit(tabId: tabId)
            return
        }

        pendingDiscard = PendingDiscard(
            message: "編集中のコメントがあります。入力内容を破棄しますか？"
        ) { [weak self] in
            self?.issueViewModel.cancelCommentEdit(tabId: tabId)
        }
    }

    func confirmPendingDiscard() {
        guard let pending = pendingDiscard else { return }
        pendingDiscard = nil
        pending.onConfirm()
    }

    func cancelPendingDiscard() {
        pendingDiscard = nil
    }

    @discardableResult
    func requestApplicationTerminationConfirmation(
        onConfirmed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard hasAnyUnsavedChanges else { return true }

        pendingDiscard = PendingDiscard(
            message: "未保存の編集内容があります。破棄してアプリを終了しますか？"
        ) { [weak self] in
            self?.discardAllUnsavedChanges()
            onConfirmed()
        }
        return false
    }

    /// ウィンドウの閉じるボタン（×）に対する破棄確認ゲート（要件 6.1）。
    ///
    /// 未保存変更が無ければ `true`（そのまま閉じてよい）。あれば確認ダイアログを
    /// 提示して `false` を返し、承諾時に `onConfirmed` でクローズを再実行させる。
    @discardableResult
    func requestWindowCloseConfirmation(
        onConfirmed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard hasAnyUnsavedChanges else { return true }

        pendingDiscard = PendingDiscard(
            message: "未保存の編集内容があります。破棄してウィンドウを閉じますか？"
        ) { [weak self] in
            self?.discardAllUnsavedChanges()
            onConfirmed()
        }
        return false
    }

    // MARK: - 4.1 / 4.5 / 4.6 チケット作成フロー

    private var hasPresentedSheet: Bool {
        composer != nil || searchViewModel != nil || projectSummarySession != nil
    }

    var canCreateIssueFromToolbar: Bool {
        selectedProject != nil && serverViewModel.activeContext != nil
    }

    func presentIssueComposerForSelectedProject() {
        guard canCreateIssueFromToolbar, let selectedProject else { return }
        presentIssueComposer(project: selectedProject)
    }

    func presentIssueComposer(project: Project) {
        guard !hasPresentedSheet, let context = serverViewModel.activeContext else { return }

        let viewModel = IssueComposerViewModel(
            project: project,
            context: context,
            service: redmineService,
            aiService: aiService
        )
        viewModel.onCreated = { [weak self] issue in
            guard let self else { return }
            self.composer = nil
            Task {
                await self.openIssue(issue.id)
                await self.treeViewModel.refreshIssues(projectId: project.id)
            }
        }
        viewModel.onOpenExistingIssue = { [weak self] issueID in
            Task { await self?.openIssueKeepingComposer(issueID) }
        }
        composer = viewModel
    }

    // MARK: - 検索・プロジェクトサマリー

    func presentSearch() {
        guard
            !hasPresentedSheet,
            let context = serverViewModel.activeContext
        else { return }

        let viewModel = SearchViewModel(
            context: context,
            projects: treeViewModel.projectsState.value ?? [],
            filterMetadata: issueViewModel.filterMetadataState.value ?? IssueFilterMetadata(),
            redmineService: redmineService,
            settingsController: aiSettingsController,
            planningSession: SearchPlanningSession(
                runner: AIStructuredTaskRunner(service: aiService)
            ),
            rerankingSession: SearchRerankingSession(
                runner: AIStructuredTaskRunner(service: aiService)
            )
        )
        viewModel.onOpenIssue = { [weak self, weak viewModel] issueID in
            guard let self, self.searchViewModel === viewModel else { return }
            self.dismissSearch()
            Task { await self.openIssue(issueID) }
        }
        searchViewModel = viewModel
    }

    func dismissSearch() {
        searchViewModel?.cancelInterpretation()
        searchViewModel = nil
    }

    func presentProjectSummaryForSelectedProject() {
        guard
            !hasPresentedSheet,
            let context = serverViewModel.activeContext,
            let selectedProject
        else { return }

        projectSummarySession = ProjectSummarySession(
            context: context,
            project: selectedProject,
            redmineService: redmineService,
            service: aiService
        )
    }

    func dismissProjectSummary() {
        projectSummarySession?.cancel()
        projectSummarySession = nil
    }

    private func discardAllUnsavedChanges() {
        issueViewModel.discardAllEditingSessions()
        composer = nil
    }
}
