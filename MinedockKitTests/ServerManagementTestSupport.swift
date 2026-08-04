import Foundation
@testable import MinedockKit

// タスク 5.1 / 5.2 の ViewModel テスト用の差し替えダブル群。

/// 接続テストの結果を任意に固定できるスタブ `RedmineService`。
/// 接続テスト以外のメソッドはこのフィーチャでは未使用のため最小スタブに留める。
final class StubRedmineService: RedmineService, @unchecked Sendable {
    /// `testConnection` が返す結果（テストごとに差し替え）。
    var testConnectionResult: Result<RedmineUser, AppError> = .success(
        RedmineUser(id: 1, displayName: "Tester")
    )
    /// `testConnection` の呼び出し回数。
    private(set) var testConnectionCallCount = 0
    /// 直近の `testConnection` 引数。
    private(set) var lastTestConnection: (baseURL: URL, apiKey: String)?

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        testConnectionCallCount += 1
        lastTestConnection = (baseURL, apiKey)
        return testConnectionResult
    }

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        .success([])
    }

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        .success(Page(items: [], offset: 0, limit: 0, totalCount: 0))
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        .failure(.notFound)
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
        .success(IssueFilterMetadata(statuses: [], assignees: [], priorities: []))
    }
}

extension RedmineService {
    func refreshIssueDetail(
        _ ctx: RedmineServerContext,
        id: Int
    ) async -> Result<Issue, AppError> {
        await loadIssueDetail(ctx, id: id)
    }

    func updateIssueDescription(
        _ ctx: RedmineServerContext,
        issueId: Int,
        description: String
    ) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }

    func addComment(
        _ ctx: RedmineServerContext,
        issueId: Int,
        notes: String
    ) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }

    func updateComment(
        _ ctx: RedmineServerContext,
        issueId: Int,
        journalId: Int,
        notes: String
    ) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }

    func createIssue(
        _ ctx: RedmineServerContext,
        draft: IssueDraft
    ) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }

    func loadIssueCreationMetadata(
        _ ctx: RedmineServerContext,
        projectIdentifier: String
    ) async -> Result<IssueCreationMetadata, AppError> {
        .success(IssueCreationMetadata())
    }

    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError> {
        .success(
            ExpandedSearchOutcome(
                issues: [],
                votesByID: [:],
                executedQueries: [],
                failedQueries: [],
                didTruncateCandidates: false,
                totalCandidateCount: 0
            )
        )
    }

    func searchIssueCandidates(
        _ ctx: RedmineServerContext,
        query: String,
        projectIdentifier: String?,
        limit: Int,
        allWords: Bool
    ) async -> Result<[IssueSearchCandidate], AppError> {
        .success([])
    }

    func loadProjectIssueAggregate(
        _ ctx: RedmineServerContext,
        project: Project
    ) async -> Result<ProjectIssueAggregate, AppError> {
        .success(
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

/// Keychain 保存だけを失敗させられるデコレータ。ロールバック検証に用いる。
final class FailingStoreKeychainService: KeychainService, @unchecked Sendable {
    private let base: KeychainService
    /// `storeAPIKey` を失敗させるか。
    var shouldFailStore: Bool

    init(base: KeychainService = InMemoryKeychainService(), shouldFailStore: Bool = true) {
        self.base = base
        self.shouldFailStore = shouldFailStore
    }

    func storeAPIKey(_ apiKey: String, for serverId: ServerID) throws {
        if shouldFailStore {
            throw AppError.keychain("保存に失敗しました（テスト）")
        }
        try base.storeAPIKey(apiKey, for: serverId)
    }

    func apiKey(for serverId: ServerID) throws -> String? {
        try base.apiKey(for: serverId)
    }

    func deleteAPIKey(for serverId: ServerID) throws {
        try base.deleteAPIKey(for: serverId)
    }
}

/// `invalidateAll(serverId:)` の呼び出しを記録するスパイ `CacheStore`。
actor SpyCacheStore: CacheStore {
    private(set) var invalidatedServerIds: [ServerID] = []
    private var storage: [CacheKey: Data] = [:]

    func value<T: Codable>(_ type: T.Type, key: CacheKey) async -> T? {
        guard let data = storage[key] else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func store<T: Codable>(_ value: T, key: CacheKey, ttl: TimeInterval) async {
        storage[key] = try? JSONEncoder().encode(value)
    }

    func invalidate(key: CacheKey) async {
        storage[key] = nil
    }

    func invalidateAll(serverId: ServerID) async {
        invalidatedServerIds.append(serverId)
        for key in storage.keys where key.serverId == serverId {
            storage[key] = nil
        }
    }

    func invalidate(serverId: ServerID, identifierPrefix: String) async {
        for key in storage.keys
            where key.serverId == serverId && key.identifier.hasPrefix(identifierPrefix) {
            storage[key] = nil
        }
    }
}
