import Foundation
@testable import MinedockKit

// タスク 6.1 の ProjectTreeViewModel テスト用の差し替えダブル。

/// プロジェクト/チケット/Wiki 取得の結果を任意に固定し、呼び出しを記録する設定可能なスタブ。
///
/// `ServerManagementTestSupport` の `StubRedmineService` は接続テスト専用の最小スタブのため、
/// ツリー構築・遅延取得・ページネーション検証用に独立したダブルを用意する。
final class ConfigurableRedmineService: RedmineService, @unchecked Sendable {
    var projectsResult: Result<[Project], AppError> = .success([])
    /// `loadIssues` がページごとに返す結果。呼び出し順に消費する。
    var issuePages: [Result<Page<Issue>, AppError>] = []
    var wikiIndexResult: Result<[WikiPageSummary], AppError> = .success([])

    private(set) var loadProjectsCallCount = 0
    private(set) var loadIssuesArguments: [(filter: IssueFilter, page: PageRequest)] = []
    private(set) var loadWikiIndexProjectIds: [String] = []

    /// `loadIssues` の呼び出し完了後に await できる任意フック（loading 状態観測用）。
    var onLoadIssues: (@Sendable () async -> Void)?

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        .success(RedmineUser(id: 1, displayName: "Tester"))
    }

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        loadProjectsCallCount += 1
        return projectsResult
    }

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        loadIssuesArguments.append((filter, page))
        if let hook = onLoadIssues {
            await hook()
        }
        let index = loadIssuesArguments.count - 1
        if index < issuePages.count {
            return issuePages[index]
        }
        return .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }

    func loadWikiIndex(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<[WikiPageSummary], AppError> {
        loadWikiIndexProjectIds.append(projectId)
        return wikiIndexResult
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

extension RedmineServerContext {
    /// テスト用の最小コンテキスト。
    static func stub(
        serverId: ServerID = ServerID(),
        baseURL: URL = URL(string: "https://redmine.example.com")!,
        contentFormat: ContentFormat = .markdown,
        apiKey: String = "key"
    ) -> RedmineServerContext {
        RedmineServerContext(
            serverId: serverId,
            baseURL: baseURL,
            contentFormat: contentFormat,
            apiKey: apiKey
        )
    }
}
