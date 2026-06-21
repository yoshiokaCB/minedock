import Foundation
@testable import MinedockKit

// タスク 7.1-7.3 の IssueViewModel テスト用の差し替えダブル。

/// チケット詳細/一覧/フィルタメタデータの結果を固定し、呼び出しを記録する設定可能なスタブ。
///
/// `ConfigurableRedmineService` は詳細/メタデータをスタブ化していないため、IssueViewModel の
/// 検証用に独立したダブルを用意する。
final class StubIssueRedmineService: RedmineService, @unchecked Sendable {
    var issueDetailResults: [Int: Result<Issue, AppError>] = [:]
    var defaultIssueDetailResult: Result<Issue, AppError> = .failure(.notFound)
    var issuePages: [Result<Page<Issue>, AppError>] = []
    var filterMetadataResult: Result<IssueFilterMetadata, AppError> = .success(IssueFilterMetadata())

    private(set) var loadIssueDetailIds: [Int] = []
    private(set) var loadIssuesArguments: [(filter: IssueFilter, page: PageRequest)] = []
    private(set) var loadFilterMetadataProjectIds: [String] = []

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
        loadIssuesArguments.append((filter, page))
        let index = loadIssuesArguments.count - 1
        if index < issuePages.count {
            return issuePages[index]
        }
        return .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        loadIssueDetailIds.append(id)
        return issueDetailResults[id] ?? defaultIssueDetailResult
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
        loadFilterMetadataProjectIds.append(projectId)
        return filterMetadataResult
    }
}

/// `render` の呼び出し（入力テキスト・記法種別・テーマ）を記録するスタブレンダラ。
///
/// 出力は入力をそのまま包んだ `.attributed`/`.html` を返し、ViewModel が
/// 正しい `ContentFormat`/`AppTheme` を渡したかを検証可能にする。
final class RecordingContentRenderer: ContentRenderer, @unchecked Sendable {
    struct Call: Equatable {
        let raw: String
        let format: ContentFormat
        let theme: AppTheme
    }

    private(set) var calls: [Call] = []

    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent {
        calls.append(Call(raw: raw, format: format, theme: theme))
        switch format {
        case .markdown:
            return .attributed(AttributedString(raw))
        case .textile:
            return .html("<p>\(raw)</p>")
        }
    }
}
