import Foundation
import Combine

/// プロジェクトツリーの 1 ノード（プロジェクト + 遅延取得したチケット/Wiki）。
///
/// `parentId` から親子関係を組み立てた結果を `children` に保持し、`OutlineGroup`/`List` の
/// 階層描画に用いる。チケット/Wiki は展開時に遅延取得し各 `LoadState` で進行状態を表す。
@MainActor
final class ProjectNode: Identifiable, ObservableObject {
    let project: Project
    /// 子プロジェクト（ツリーの下位階層）。
    @Published fileprivate(set) var children: [ProjectNode]
    /// 展開済みか（遅延取得のトリガー兼 UI 状態）。
    @Published fileprivate(set) var isExpanded: Bool = false
    /// 配下チケット一覧の取得状態（要件 2.2, 2.5, 6.1）。
    @Published fileprivate(set) var issuesState: LoadState<Page<Issue>> = .idle
    /// 配下 Wiki 一覧の取得状態（要件 2.2, 2.5）。
    @Published fileprivate(set) var wikiState: LoadState<[WikiPageSummary]> = .idle

    var id: Int { project.id }

    init(project: Project, children: [ProjectNode] = []) {
        self.project = project
        self.children = children
    }
}

/// プロジェクトツリーの構築と遅延取得を担う ViewModel（要件 2.1, 2.2, 2.5, 6.1）。
///
/// View に依存せずテスト可能。`RedmineService` はプロトコル経由で注入する。
/// アクティブサーバーの `RedmineServerContext` で全プロジェクトを取得し、`parentId` から
/// ツリーを構築する。プロジェクト展開時にチケット + Wiki を遅延取得し、`List` の仮想スクロール
/// 向けにページネーション（`loadNextPageIfNeeded`）を提供する。
@MainActor
final class ProjectTreeViewModel: ObservableObject {
    /// プロジェクト一覧取得の進行状態（ローディング/エラー+再試行を View へ集約）。
    @Published private(set) var projectsState: LoadState<[Project]> = .idle
    /// ツリーのルートノード（`parentId` が nil または未取得のプロジェクト）。
    @Published private(set) var rootNodes: [ProjectNode] = []

    private let redmineService: RedmineService
    private var context: RedmineServerContext?
    /// projectId → ノードの索引（展開・ページネーションの O(1) 参照用）。
    private var nodeIndex: [Int: ProjectNode] = [:]

    /// 1 ページあたりのチケット取得件数。
    private let pageLimit: Int

    init(redmineService: RedmineService, pageLimit: Int = PageRequest.defaultLimit) {
        self.redmineService = redmineService
        self.pageLimit = pageLimit
    }

    // MARK: - 索引参照

    /// 指定プロジェクトのノードを返す（無ければ nil）。
    func node(projectId: Int) -> ProjectNode? {
        nodeIndex[projectId]
    }

    // MARK: - 2.1 / 1.3 アクティブ化（起動・サーバー切替）

    /// アクティブな `RedmineServerContext` でプロジェクトを取得しツリーを再構築する。
    func activate(context: RedmineServerContext) async {
        self.context = context
        projectsState = .loading
        rootNodes = []
        nodeIndex = [:]

        let result = await redmineService.loadProjects(context)
        switch result {
        case .success(let projects):
            buildTree(from: projects)
            projectsState = .loaded(projects)
        case .failure(let error):
            projectsState = .error(error)
        }
    }

    // MARK: - 2.2 展開で遅延取得

    /// プロジェクトを展開し、未取得ならチケット + Wiki を遅延取得する。
    func expand(projectId: Int) async {
        guard let context, let node = nodeIndex[projectId] else { return }
        node.isExpanded = true

        // 取得済み（idle 以外）なら再取得しない。
        guard node.issuesState.isIdle else { return }

        node.issuesState = .loading
        node.wikiState = .loading

        async let issuesResult = redmineService.loadIssues(
            context,
            filter: IssueFilter(projectId: projectId),
            page: PageRequest(offset: 0, limit: pageLimit)
        )
        async let wikiResult = redmineService.loadWikiIndex(
            context,
            projectId: node.project.identifier
        )

        switch await issuesResult {
        case .success(let page):
            node.issuesState = .loaded(page)
        case .failure(let error):
            node.issuesState = .error(error)
        }

        switch await wikiResult {
        case .success(let summaries):
            node.wikiState = .loaded(summaries)
        case .failure(let error):
            node.wikiState = .error(error)
        }
    }

    /// 展開済みプロジェクトを折りたたむ（取得済みデータは保持）。
    func collapse(projectId: Int) {
        nodeIndex[projectId]?.isExpanded = false
    }

    // MARK: - 6.1 ページネーション（仮想スクロール）

    /// 末尾近くのチケットに到達した際、次ページがあれば追加取得して追記する。
    func loadNextPageIfNeeded(projectId: Int, current: Issue) async {
        guard let context, let node = nodeIndex[projectId] else { return }
        guard let page = node.issuesState.value else { return }
        guard let nextRequest = page.nextPageRequest else { return }
        // 末尾付近（最後のアイテム）でのみ前進する。
        guard page.items.last?.id == current.id else { return }

        let result = await redmineService.loadIssues(
            context,
            filter: IssueFilter(projectId: projectId),
            page: nextRequest
        )
        if case .success(let nextPage) = result {
            let merged = Page(
                items: page.items + nextPage.items,
                offset: nextPage.offset,
                limit: nextPage.limit,
                totalCount: nextPage.totalCount
            )
            node.issuesState = .loaded(merged)
        }
    }

    /// 作成後などに対象プロジェクトのチケット一覧を先頭ページで差し替える。
    func refreshIssues(projectId: Int) async {
        guard let context, let node = nodeIndex[projectId] else { return }

        node.issuesState = .loading
        let result = await redmineService.loadIssues(
            context,
            filter: IssueFilter(projectId: projectId),
            page: PageRequest(offset: 0, limit: pageLimit)
        )

        switch result {
        case .success(let page):
            node.issuesState = .loaded(page)
        case .failure(let error):
            node.issuesState = .error(error)
        }
    }

    // MARK: - ツリー構築

    /// `parentId` の対応からノードのツリーを構築し索引を更新する。
    private func buildTree(from projects: [Project]) {
        var index: [Int: ProjectNode] = [:]
        // 取得順を保つために順序付きのノード配列を作る。
        let nodes = projects.map { ProjectNode(project: $0) }
        for node in nodes {
            index[node.project.id] = node
        }

        var roots: [ProjectNode] = []
        for node in nodes {
            if let parentId = node.project.parentId, let parent = index[parentId] {
                parent.children.append(node)
            } else {
                roots.append(node)
            }
        }

        nodeIndex = index
        rootNodes = roots
    }
}
