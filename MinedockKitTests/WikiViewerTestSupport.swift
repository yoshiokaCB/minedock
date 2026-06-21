import Foundation
@testable import MinedockKit

// タスク 8.1-8.2 の WikiViewModel テスト用の差し替えダブル。

/// Wiki ページ取得結果をタイトル単位で固定し、呼び出しを記録する設定可能なスタブ。
///
/// `loadWikiPage` の引数（projectId / title）を記録し、ナビゲーション・再試行の検証に用いる。
/// 同一タイトルに対し連続して異なる結果を返せるよう、結果キューもサポートする。
final class StubWikiRedmineService: RedmineService, @unchecked Sendable {
    /// タイトル → 固定結果。`queuedResults` が空のときに参照される。
    var wikiPageResults: [String: Result<WikiPage, AppError>] = [:]
    /// タイトル → 結果キュー（呼び出しごとに先頭を消費。再試行の検証に使用）。
    var queuedResults: [String: [Result<WikiPage, AppError>]] = [:]
    var defaultWikiPageResult: Result<WikiPage, AppError> = .failure(.notFound)
    var wikiIndexResult: Result<[WikiPageSummary], AppError> = .success([])

    private(set) var loadWikiPageArguments: [(projectId: String, title: String)] = []
    private(set) var loadWikiIndexProjectIds: [String] = []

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
        loadWikiPageArguments.append((projectId, title))
        if var queue = queuedResults[title], !queue.isEmpty {
            let next = queue.removeFirst()
            queuedResults[title] = queue
            return next
        }
        return wikiPageResults[title] ?? defaultWikiPageResult
    }

    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> {
        .success(IssueFilterMetadata())
    }
}
