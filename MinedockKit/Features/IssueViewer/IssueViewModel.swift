import Foundation
import Combine

/// レンダリング済みの本文ブロック（説明本文・各コメント）。
///
/// ContentRenderer の出力（`.attributed`/`.html`）を View へそのまま渡すための値。
struct RenderedBody: Identifiable, Equatable {
    /// 表示順を保つための識別子（説明本文は "description"、コメントは "journal/<id>"）。
    let id: String
    let content: RenderedContent
}

/// 開いているチケットタブ 1 件分の状態（要件 3.1, 3.3）。
///
/// チケット詳細の取得状態（`LoadState`）と、レンダリング済みの説明本文/コメントを保持する。
/// 本体テキストの再描画（テーマ変更）は ViewModel 側で差し替える。
@MainActor
final class IssueTab: Identifiable, ObservableObject {
    /// タブの識別子（= チケット ID）。同一チケットは 1 タブに集約する。
    let id: Int
    /// チケット詳細の取得状態（ローディング/エラー+再試行を View へ集約）。
    @Published fileprivate(set) var detailState: LoadState<Issue> = .idle
    /// レンダリング済みの説明本文（未取得時は nil）。
    @Published fileprivate(set) var renderedDescription: RenderedBody?
    /// レンダリング済みのコメント本文（取得順）。
    @Published fileprivate(set) var renderedComments: [RenderedBody] = []
    /// 説明編集セッション（編集中のみ保持）。
    @Published fileprivate(set) var descriptionEdit: DescriptionEditSession?
    /// コメント追加セッション（詳細取得後に常設）。
    @Published fileprivate(set) var commentCompose: CommentComposeSession?
    /// コメント編集セッション（同時 1 件のみ保持）。
    @Published fileprivate(set) var commentEdit: CommentEditSession?
    /// 今回の詳細取得直前に記録されていた閲覧時点（差分要約の既定起点）。
    @Published fileprivate(set) var previousViewedAt: Date?
    /// チケット要約・差分要約の実行状態。
    @Published fileprivate(set) var summarySession: IssueSummarySession?
    /// 表示中チケットに対する関連チケット探索の実行状態。
    @Published fileprivate(set) var relatedIssuesSession: RelatedIssuesSession?

    init(id: Int) {
        self.id = id
    }

    var displayTitle: String {
        guard let issue = detailState.value else { return "#\(id)" }
        let subject = issue.subject
        guard !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "#\(id)"
        }
        return subject
    }

    var hasUnsavedChanges: Bool {
        (descriptionEdit?.hasUnsavedChanges ?? false)
            || (commentCompose?.hasUnsavedChanges ?? false)
            || (commentEdit?.hasUnsavedChanges ?? false)
    }
}

/// チケットの詳細表示・タブ管理・サーバーサイドフィルタを担う ViewModel（要件 3.1-3.5, 6.1）。
///
/// View に依存せずテスト可能。`RedmineService` / `ContentRenderer` はプロトコル経由で注入する。
/// 本文描画はアクティブサーバーの `RedmineServerContext.contentFormat` と現在の `AppTheme` を
/// `ContentRenderer` へ渡す。一覧はサーバーサイドフィルタ + ページネーションで取得する。
@MainActor
final class IssueViewModel: ObservableObject {
    /// 開いているチケットタブ集合（要件 3.3）。
    @Published private(set) var openTabs: [IssueTab] = []
    /// アクティブなタブの ID（無ければ nil）。
    @Published var activeTabId: IssueTab.ID?
    /// 現在適用中のサーバーサイドフィルタ（要件 3.5）。
    @Published private(set) var filter: IssueFilter
    /// 一覧（ページ化）の取得状態（要件 6.1）。
    @Published private(set) var listState: LoadState<Page<Issue>> = .idle
    /// フィルタ UI 用メタデータの取得状態（要件 3.5）。
    @Published private(set) var filterMetadataState: LoadState<IssueFilterMetadata> = .idle

    private let redmineService: RedmineService
    private let contentRenderer: ContentRenderer
    private let aiService: AIService
    private let issueViewHistory: IssueViewHistoryStore
    private var context: RedmineServerContext?
    /// 本文描画に用いる現在テーマ（変更時は再描画）。
    private var theme: AppTheme
    private let pageLimit: Int
    private let now: () -> Date

    init(
        redmineService: RedmineService,
        contentRenderer: ContentRenderer,
        aiService: AIService = DisabledAIService(),
        issueViewHistory: IssueViewHistoryStore = InMemoryIssueViewHistoryStore(),
        theme: AppTheme = .light,
        filter: IssueFilter = IssueFilter(),
        pageLimit: Int = PageRequest.defaultLimit,
        now: @escaping () -> Date = Date.init
    ) {
        self.redmineService = redmineService
        self.contentRenderer = contentRenderer
        self.aiService = aiService
        self.issueViewHistory = issueViewHistory
        self.theme = theme
        self.filter = filter
        self.pageLimit = pageLimit
        self.now = now
    }

    // MARK: - アクティブ化

    /// アクティブな `RedmineServerContext` を設定する（サーバー切替・起動時）。
    func activate(context: RedmineServerContext) {
        if let previousContext = self.context, previousContext.serverId != context.serverId {
            for tab in openTabs {
                tab.relatedIssuesSession?.cancel()
                tab.relatedIssuesSession = nil
            }
        }
        self.context = context
    }

    /// 現在のアクティブタブ（無ければ nil）。
    var activeTab: IssueTab? {
        guard let activeTabId else { return nil }
        return openTabs.first { $0.id == activeTabId }
    }

    var hasUnsavedChanges: Bool {
        openTabs.contains { $0.hasUnsavedChanges }
    }

    // MARK: - 3.1 / 3.2 / 3.4 チケット詳細表示と本文レンダリング

    /// チケットを開く。既存タブがあれば再利用し、無ければ追加して詳細を取得する（要件 3.3）。
    func openIssue(_ id: Int) async {
        if let existing = openTabs.first(where: { $0.id == id }) {
            activeTabId = existing.id
            return
        }
        let tab = IssueTab(id: id)
        openTabs.append(tab)
        activeTabId = tab.id
        await loadDetail(into: tab)
    }

    /// 指定タブの詳細取得を（再）実行する（エラー後の再試行に利用）。
    func retry(tabId: IssueTab.ID) async {
        guard let tab = openTabs.first(where: { $0.id == tabId }) else { return }
        await loadDetail(into: tab)
    }

    /// タブを閉じる。アクティブタブを閉じた場合は隣接タブへ移す。
    func closeTab(_ id: IssueTab.ID) {
        guard let index = openTabs.firstIndex(where: { $0.id == id }) else { return }
        openTabs[index].relatedIssuesSession?.cancel()
        openTabs.remove(at: index)
        guard activeTabId == id else { return }
        if openTabs.isEmpty {
            activeTabId = nil
        } else {
            activeTabId = openTabs[min(index, openTabs.count - 1)].id
        }
    }

    /// テーマを切り替え、開いている全タブの本文を再描画する（要件 5.3）。
    func updateTheme(_ theme: AppTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        for tab in openTabs {
            if let issue = tab.detailState.value {
                renderBodies(of: issue, into: tab)
            }
        }
    }

    private func loadDetail(into tab: IssueTab) async {
        guard let context else { return }
        tab.detailState = .loading
        let result = await redmineService.loadIssueDetail(context, id: tab.id)
        switch result {
        case .success(let issue):
            recordViewHistory(for: tab, serverId: context.serverId)
            configureCommentComposeIfNeeded(for: issue, in: tab)
            configureSummarySession(for: issue, in: tab)
            configureRelatedIssuesSession(for: issue, in: tab, context: context)
            renderBodies(of: issue, into: tab)
            tab.detailState = .loaded(issue)
        case .failure(let error):
            tab.renderedDescription = nil
            tab.renderedComments = []
            tab.detailState = .error(error)
        }
    }

    private func recordViewHistory(for tab: IssueTab, serverId: ServerID) {
        let previousViewedAt = issueViewHistory.lastViewedAt(serverId: serverId, issueId: tab.id)
        tab.previousViewedAt = previousViewedAt
        issueViewHistory.markViewed(serverId: serverId, issueId: tab.id, at: now())
    }

    private func configureSummarySession(for issue: Issue, in tab: IssueTab) {
        tab.summarySession = IssueSummarySession(
            issue: issue,
            previousViewedAt: tab.previousViewedAt,
            service: aiService
        )
    }

    private func configureRelatedIssuesSession(
        for issue: Issue,
        in tab: IssueTab,
        context: RedmineServerContext
    ) {
        tab.relatedIssuesSession?.cancel()
        let session = RelatedIssuesSession(
            context: context,
            issue: issue,
            projectIdentifier: nil,
            redmineService: redmineService,
            runner: AIStructuredTaskRunner(service: aiService)
        )
        session.onOpenIssue = { [weak self] issueID in
            Task { @MainActor [weak self] in
                await self?.openIssue(issueID)
            }
        }
        tab.relatedIssuesSession = session
    }

    /// 説明本文とコメントを `ContentRenderer` でレンダリングしてタブへ格納する。
    private func renderBodies(of issue: Issue, into tab: IssueTab) {
        guard let context else { return }
        let format = context.contentFormat
        tab.renderedDescription = RenderedBody(
            id: "description",
            content: contentRenderer.render(issue.description, format: format, theme: theme)
        )
        tab.renderedComments = issue.journals.map { journal in
            RenderedBody(
                id: "journal/\(journal.id)",
                content: contentRenderer.render(journal.notes, format: format, theme: theme)
            )
        }
    }

    // MARK: - Issue editing

    func beginDescriptionEdit(tabId: IssueTab.ID) {
        guard
            let context,
            let tab = openTabs.first(where: { $0.id == tabId }),
            let issue = tab.detailState.value
        else { return }
        guard tab.descriptionEdit == nil else { return }

        let session = DescriptionEditSession(
            issue: issue,
            context: context,
            service: redmineService,
            aiService: aiService
        )
        session.onSaved = { [weak self, weak tab] issue in
            guard let self, let tab else { return }
            self.applySavedIssue(issue, to: tab)
            tab.descriptionEdit = nil
        }
        tab.descriptionEdit = session
    }

    func cancelDescriptionEdit(tabId: IssueTab.ID) {
        guard let tab = openTabs.first(where: { $0.id == tabId }) else { return }
        tab.descriptionEdit = nil
    }

    func beginCommentEdit(tabId: IssueTab.ID, journalId: Int) {
        guard
            let context,
            let tab = openTabs.first(where: { $0.id == tabId }),
            let issue = tab.detailState.value,
            let journal = issue.journals.first(where: { $0.id == journalId })
        else { return }

        let session = CommentEditSession(
            issueId: issue.id,
            journal: journal,
            context: context,
            service: redmineService,
            aiService: aiService
        )
        session.onSaved = { [weak self, weak tab] issue in
            guard let self, let tab else { return }
            self.applySavedIssue(issue, to: tab)
            tab.commentEdit = nil
        }
        tab.commentEdit = session
    }

    func cancelCommentEdit(tabId: IssueTab.ID) {
        guard let tab = openTabs.first(where: { $0.id == tabId }) else { return }
        tab.commentEdit = nil
    }

    func discardAllEditingSessions() {
        for tab in openTabs {
            tab.descriptionEdit = nil
            tab.commentEdit = nil
            tab.commentCompose?.discardDraft()
        }
    }

    private func configureCommentComposeIfNeeded(for issue: Issue, in tab: IssueTab) {
        guard let context else { return }
        guard tab.commentCompose == nil else { return }
        let session = CommentComposeSession(
            issueId: issue.id,
            context: context,
            service: redmineService,
            aiService: aiService
        )
        session.onSaved = { [weak self, weak tab] issue in
            guard let self, let tab else { return }
            self.applySavedIssue(issue, to: tab)
        }
        tab.commentCompose = session
    }

    private func applySavedIssue(_ issue: Issue, to tab: IssueTab) {
        configureCommentComposeIfNeeded(for: issue, in: tab)
        if let context {
            configureRelatedIssuesSession(for: issue, in: tab, context: context)
        }
        renderBodies(of: issue, into: tab)
        tab.detailState = .loaded(issue)
    }

    // MARK: - 3.5 サーバーサイドフィルタ

    /// フィルタ UI 用メタデータ（ステータス/担当者/優先度）を取得する。
    func loadFilterMetadata(projectId: String) async {
        guard let context else { return }
        filterMetadataState = .loading
        let result = await redmineService.loadFilterMetadata(context, projectId: projectId)
        switch result {
        case .success(let metadata):
            filterMetadataState = .loaded(metadata)
        case .failure(let error):
            filterMetadataState = .error(error)
        }
    }

    /// フィルタを適用し、サーバーサイドで絞り込んだ一覧を先頭ページから取得し直す（要件 3.5）。
    func applyFilter(_ filter: IssueFilter) async {
        self.filter = filter
        await reloadList()
    }

    /// 現在のフィルタで一覧を先頭ページから取得する。
    func reloadList() async {
        guard let context else { return }
        listState = .loading
        let result = await redmineService.loadIssues(
            context,
            filter: filter,
            page: PageRequest(offset: 0, limit: pageLimit)
        )
        switch result {
        case .success(let page):
            listState = .loaded(page)
        case .failure(let error):
            listState = .error(error)
        }
    }

    // MARK: - 6.1 ページネーション

    /// 末尾近くのチケットに到達した際、次ページがあれば取得して一覧へ追記する。
    func loadNextPageIfNeeded(current: Issue) async {
        guard let context else { return }
        guard let page = listState.value else { return }
        guard let nextRequest = page.nextPageRequest else { return }
        guard page.items.last?.id == current.id else { return }

        let result = await redmineService.loadIssues(context, filter: filter, page: nextRequest)
        if case .success(let nextPage) = result {
            listState = .loaded(
                Page(
                    items: page.items + nextPage.items,
                    offset: nextPage.offset,
                    limit: nextPage.limit,
                    totalCount: nextPage.totalCount
                )
            )
        }
    }
}

/// AI 統合前の既存単体テストや直接生成経路で使う無効サービス。
actor DisabledAIService: AIService {
    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        .failure(.disabled)
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        .failure(.disabled)
    }

    func cancelAll() async {}
}
