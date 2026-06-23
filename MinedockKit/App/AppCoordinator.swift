import Foundation
import Combine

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

    /// 現在アプリ全体へ適用中のテーマ。
    @Published private(set) var theme: AppTheme

    /// ショートカットからの要求フォーカス（View が `@FocusState` へ反映する）。
    @Published var requestedFocus: ShellPane?

    init(
        redmineService: RedmineService,
        keychainService: KeychainService,
        serverStore: ServerStore,
        cacheStore: CacheStore,
        contentRenderer: ContentRenderer,
        localFileService: LocalFileService,
        theme: AppTheme = .light
    ) {
        self.theme = theme
        self.localFileService = localFileService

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
        let serverStore: ServerStore = (try? FileServerStore()) ?? InMemoryServerStore()
        return AppCoordinator(
            redmineService: redmineService,
            keychainService: SystemKeychainService(),
            serverStore: serverStore,
            cacheStore: cacheStore,
            contentRenderer: CompositeContentRenderer(),
            localFileService: DefaultLocalFileService()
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
        issueViewModel.closeTab(id)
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
}
