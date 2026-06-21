import Foundation
import Combine

/// レンダリング済みの Wiki ページ（本文ブロック + 元ページのメタ情報）。
///
/// `page` は最終更新日時/更新者（要件 4.3）を、`renderedBody` は
/// `ContentRenderer` の出力（`.attributed`/`.html`）を保持する。
struct RenderedWikiPage: Equatable {
    /// 取得した Wiki ページ（タイトル・本文・更新日時・更新者）。
    let page: WikiPage
    /// レンダリング済みの本文（記法種別 + テーマで描画）。
    let renderedBody: RenderedBody
}

/// Wiki ページの表示・メタ情報提示・内部リンクナビゲーションを担う ViewModel（要件 4.1-4.4）。
///
/// View に依存せずテスト可能。`RedmineService` / `ContentRenderer` はプロトコル経由で注入する。
/// 本文描画はアクティブサーバーの `RedmineServerContext.contentFormat` と現在の `AppTheme` を
/// `ContentRenderer` へ渡す。Wiki 内リンクはレンダラ（`TextileWebView` の `TextileLinkNavigation`）
/// から受け取り、対象ページのタイトルへ解決して同一 ViewModel に読み込む。
@MainActor
final class WikiViewModel: ObservableObject {
    /// 現在表示中ページの取得/描画状態（要件 4.1, 4.4）。
    @Published private(set) var state: LoadState<RenderedWikiPage> = .idle

    private let redmineService: RedmineService
    private let contentRenderer: ContentRenderer
    private var context: RedmineServerContext?
    /// 本文描画に用いる現在テーマ（変更時は再描画）。
    private var theme: AppTheme

    /// 現在表示中（または取得対象）のプロジェクト ID。
    private var currentProjectId: String?
    /// 現在表示中（または取得対象）のページタイトル（再読み込みに利用）。
    private var currentTitle: String?
    /// `navigate(to:)` が起動した取得タスク（テスト/逐次性のため保持）。
    private var pendingNavigation: Task<Void, Never>?

    init(
        redmineService: RedmineService,
        contentRenderer: ContentRenderer,
        theme: AppTheme = .light
    ) {
        self.redmineService = redmineService
        self.contentRenderer = contentRenderer
        self.theme = theme
    }

    // MARK: - アクティブ化

    /// アクティブな `RedmineServerContext` を設定する（サーバー切替・起動時）。
    func activate(context: RedmineServerContext) {
        self.context = context
    }

    // MARK: - 4.1 / 4.3 ページ表示と本文レンダリング

    /// 指定プロジェクトの Wiki ページを取得し、本文をレンダリングして表示する。
    func load(projectId: String, title: String) async {
        currentProjectId = projectId
        currentTitle = title
        await fetchCurrentPage()
    }

    /// 現在のページを再取得する（要件 4.4 のエラー後再読み込み・手動リフレッシュ）。
    func reload() async {
        await fetchCurrentPage()
    }

    private func fetchCurrentPage() async {
        guard let context, let projectId = currentProjectId, let title = currentTitle else { return }
        state = .loading
        let result = await redmineService.loadWikiPage(context, projectId: projectId, title: title)
        switch result {
        case .success(let page):
            state = .loaded(render(page))
        case .failure(let error):
            state = .error(error)
        }
    }

    /// テーマを切り替え、表示中ページがあれば本文を再描画する（要件 5.3）。
    func updateTheme(_ theme: AppTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        if let loaded = state.value {
            state = .loaded(render(loaded.page))
        }
    }

    private func render(_ page: WikiPage) -> RenderedWikiPage {
        let format = context?.contentFormat ?? .markdown
        let body = RenderedBody(
            id: "wiki/\(page.title)",
            content: contentRenderer.render(page.text, format: format, theme: theme)
        )
        return RenderedWikiPage(page: page, renderedBody: body)
    }

    // MARK: - 4.2 内部リンクナビゲーション

    /// レンダラ（`TextileWebView`）からのリンククリックを処理する。
    ///
    /// クリック URL が現在サーバーの Wiki 内リンクであればタイトルへ解決して読み込み、
    /// それ以外（外部リンク等）は無視する。View の `onLinkActivated` から呼び出す同期エントリ。
    func navigate(to navigation: TextileLinkNavigation) {
        guard let target = wikiTarget(for: navigation.url) else { return }
        pendingNavigation = Task { [weak self] in
            await self?.load(projectId: target.projectId, title: target.title)
        }
    }

    /// `navigate(to:)` が起動した取得の完了を待つ（テスト/明示同期用）。
    func waitForPendingNavigation() async {
        await pendingNavigation?.value
    }

    /// 内部 Wiki リンク URL を `(projectId, title)` へ解決する。Wiki 以外/外部は nil。
    ///
    /// 対応パス: `/projects/{projectId}/wiki/{Title}`（Redmine の標準 Wiki URL）。
    private func wikiTarget(for url: URL) -> (projectId: String, title: String)? {
        guard let context else { return nil }
        // 別ホスト（外部リンク）は対象外。
        if let host = url.host, let baseHost = context.baseURL.host, host != baseHost {
            return nil
        }

        var components = url.pathComponents.filter { $0 != "/" }
        guard let projectsIndex = components.firstIndex(of: "projects"),
              projectsIndex + 1 < components.count,
              let wikiIndex = components.firstIndex(of: "wiki"),
              wikiIndex > projectsIndex else { return nil }

        let projectId = components[projectsIndex + 1]
        let titleComponents = Array(components[(wikiIndex + 1)...])
        // タイトル未指定（/wiki のみ）は既定ページ。Redmine 慣習に合わせ "Wiki" を用いる。
        let rawTitle = titleComponents.joined(separator: "/")
        let title = rawTitle.isEmpty ? "Wiki" : (rawTitle.removingPercentEncoding ?? rawTitle)
        return (projectId, title)
    }
}
