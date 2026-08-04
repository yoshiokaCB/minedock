import Foundation

/// API クライアントとセッションキャッシュを束ねる Service ファサード（タスク 3.3）。
///
/// 各メソッドはドメインモデルを `Result<_, AppError>` で返し、ViewModel へ DTO を漏らさない。
/// 一覧/詳細はリード/ライトスルーキャッシュ（ヒット即時返却、ミス時 API 取得 → 変換 → 格納）。
/// キャッシュキーは `serverId` を含み、サーバー切替時は非アクティブ `serverId` を破棄する。
protocol RedmineService {
    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError>
    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError>
    func loadIssues(_ ctx: RedmineServerContext, filter: IssueFilter, page: PageRequest) async -> Result<Page<Issue>, AppError>
    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError>
    func refreshIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError>
    func updateIssueDescription(_ ctx: RedmineServerContext, issueId: Int, description: String) async -> Result<Issue, AppError>
    func addComment(_ ctx: RedmineServerContext, issueId: Int, notes: String) async -> Result<Issue, AppError>
    func updateComment(_ ctx: RedmineServerContext, issueId: Int, journalId: Int, notes: String) async -> Result<Issue, AppError>
    func createIssue(_ ctx: RedmineServerContext, draft: IssueDraft) async -> Result<Issue, AppError>
    func loadIssueCreationMetadata(_ ctx: RedmineServerContext, projectIdentifier: String) async -> Result<IssueCreationMetadata, AppError>
    func loadWikiIndex(_ ctx: RedmineServerContext, projectId: String) async -> Result<[WikiPageSummary], AppError>
    func loadWikiPage(_ ctx: RedmineServerContext, projectId: String, title: String) async -> Result<WikiPage, AppError>
    func loadFilterMetadata(_ ctx: RedmineServerContext, projectId: String) async -> Result<IssueFilterMetadata, AppError>
    func searchIssues(_ ctx: RedmineServerContext, criteria: IssueSearchCriteria, page: PageRequest) async -> Result<Page<Issue>, AppError>
    func searchExpandedIssues(_ ctx: RedmineServerContext, plan: ExpandedSearchPlan, criteria: IssueSearchCriteria) async -> Result<ExpandedSearchOutcome, AppError>
    func searchIssueCandidates(_ ctx: RedmineServerContext, query: String, projectIdentifier: String?, limit: Int, allWords: Bool) async -> Result<[IssueSearchCandidate], AppError>
    func loadProjectIssueAggregate(_ ctx: RedmineServerContext, project: Project) async -> Result<ProjectIssueAggregate, AppError>
}

/// `RedmineAPIClient` を `RedmineServerContext` から生成する抽象（テストで差し替え可能）。
protocol RedmineAPIClientFactory {
    func makeClient(for context: RedmineServerContext) -> RedmineAPIClient
}

/// 共有 `URLSession` から各コンテキスト用のクライアントを生成する既定ファクトリ。
struct DefaultRedmineAPIClientFactory: RedmineAPIClientFactory {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func makeClient(for context: RedmineServerContext) -> RedmineAPIClient {
        RedmineAPIClient(context: context, session: session)
    }
}

/// `RedmineService` の既定実装（API + キャッシュ統合）。
actor DefaultRedmineService: RedmineService {
    private let clientFactory: RedmineAPIClientFactory
    private let cache: CacheStore
    private let defaultTTL: TimeInterval
    /// 直近にアクセスしたアクティブ `serverId`。切替検知に用いる。
    private var activeServerId: ServerID?

    /// 既定キャッシュ TTL（目安 5 分）。
    init(
        clientFactory: RedmineAPIClientFactory,
        cache: CacheStore,
        defaultTTL: TimeInterval = 300
    ) {
        self.clientFactory = clientFactory
        self.cache = cache
        self.defaultTTL = defaultTTL
    }

    /// 共有セッションから組み立てる簡易イニシャライザ。
    init(session: URLSession = .shared, cache: CacheStore = InMemoryCacheStore()) {
        self.init(
            clientFactory: DefaultRedmineAPIClientFactory(session: session),
            cache: cache
        )
    }

    // MARK: - 接続テスト（キャッシュ対象外）

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        // 接続テスト用の一時コンテキスト（記法種別は描画に無関係のため markdown 固定）。
        let context = RedmineServerContext(
            serverId: ServerID(),
            baseURL: baseURL,
            contentFormat: .markdown,
            apiKey: apiKey
        )
        let client = clientFactory.makeClient(for: context)
        do {
            let dto = try await client.currentUser()
            return .success(RedmineMapper.user(from: dto))
        } catch {
            return .failure(normalize(error))
        }
    }

    // MARK: - プロジェクト

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(serverId: ctx.serverId, identifier: "projects")

        if let cached = await cache.value([Project].self, key: key) {
            return .success(cached)
        }

        let client = clientFactory.makeClient(for: ctx)
        do {
            // ページネーションを集約し全プロジェクトを取得する。
            var collected: [Project] = []
            var request = PageRequest(offset: 0, limit: PageRequest.maxLimit)
            while true {
                let page = try await client.projects(page: request)
                collected.append(contentsOf: RedmineMapper.projects(from: page).items)
                guard let next = page.nextPageRequest else { break }
                request = next
            }
            await cache.store(collected, key: key, ttl: defaultTTL)
            return .success(collected)
        } catch {
            return .failure(normalize(error))
        }
    }

    // MARK: - チケット一覧

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(serverId: ctx.serverId, identifier: issuesIdentifier(filter, page))

        if let cached = await cache.value(CodableIssuePage.self, key: key) {
            return .success(cached.page)
        }

        let client = clientFactory.makeClient(for: ctx)
        do {
            let dtoPage = try await client.issues(filter: filter, page: page)
            let domain = RedmineMapper.issues(from: dtoPage)
            await cache.store(CodableIssuePage(page: domain), key: key, ttl: defaultTTL)
            return .success(domain)
        } catch {
            return .failure(normalize(error))
        }
    }

    // MARK: - 検索・発見（鮮度優先のためキャッシュ対象外）

    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        let keywords = normalizedKeywords(criteria.keywords)

        do {
            guard !keywords.isEmpty else {
                let dtoPage = try await client.issues(criteria: criteria, page: page)
                return .success(RedmineMapper.issues(from: dtoPage))
            }

            do {
                let candidates = try await client.search(
                    query: keywords,
                    projectIdentifier: criteria.projectId.map(String.init),
                    page: .first(limit: PageRequest.maxLimit)
                )
                let ids = candidates.items.map(\.id)
                guard !ids.isEmpty else {
                    return .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
                }
                let dtoPage = try await client.issues(
                    criteria: criteria,
                    page: page,
                    issueIds: ids,
                    sort: "updated_on:desc"
                )
                return .success(RedmineMapper.issues(from: dtoPage))
            } catch AppError.notFound {
                // Search API 未対応時だけ件名部分一致へ透過的に縮退する。
                Log.network.notice("Redmine Search API is unavailable; falling back to subject matching")
                let dtoPage = try await client.issues(
                    criteria: criteria,
                    page: page,
                    subjectContains: keywords,
                    sort: "updated_on:desc"
                )
                return .success(RedmineMapper.issues(from: dtoPage))
            }
        } catch {
            return .failure(normalize(error))
        }
    }

    /// 展開クエリを並列実行し、条件フィルタ適用済みの固定候補集合を返す。
    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        let candidatePage = PageRequest.first(limit: plan.candidatePoolLimit)

        guard !plan.queries.isEmpty else {
            do {
                let page = try await client.issues(
                    criteria: criteria,
                    page: candidatePage,
                    sort: "updated_on:desc"
                )
                Log.network.notice(
                    "Expanded search completed: queryCount=0, partialFailureCount=0"
                )
                if page.totalCount > plan.candidatePoolLimit {
                    Log.network.notice(
                        "Expanded search candidates truncated: uniqueCandidateCount=\(page.totalCount, privacy: .public)"
                    )
                }
                return .success(
                    ExpandedSearchOutcome(
                        issues: RedmineMapper.issues(from: page).items,
                        votesByID: [:],
                        executedQueries: [],
                        failedQueries: [],
                        didTruncateCandidates: page.totalCount > plan.candidatePoolLimit,
                        totalCandidateCount: page.totalCount
                    )
                )
            } catch {
                return .failure(normalize(error))
            }
        }

        typealias IndexedSearchResult = (
            index: Int,
            query: String,
            result: Result<QueryCandidateResult, AppError>
        )

        let indexedResults = await withTaskGroup(
            of: IndexedSearchResult.self,
            returning: [IndexedSearchResult].self
        ) { group in
            for (index, query) in plan.queries.enumerated() {
                group.addTask {
                    do {
                        let page = try await client.search(
                            query: query,
                            projectIdentifier: criteria.projectId.map(String.init),
                            page: .first(limit: plan.candidateLimitPerQuery)
                        )
                        return (
                            index,
                            query,
                            .success(
                                QueryCandidateResult(
                                    query: query,
                                    candidateIDs: page.items.map(\.id)
                                )
                            )
                        )
                    } catch AppError.notFound {
                        return (
                            index,
                            query,
                            .failure(
                                .unsupported("この Redmine サーバーは全文検索 API に対応していません")
                            )
                        )
                    } catch let error as AppError {
                        return (index, query, .failure(error))
                    } catch {
                        return (index, query, .failure(.unknown(error.localizedDescription)))
                    }
                }
            }

            var completed: [IndexedSearchResult] = []
            for await result in group {
                completed.append(result)
            }
            return completed.sorted { $0.index < $1.index }
        }

        var successfulResults: [QueryCandidateResult] = []
        var failedQueries: [FailedSearchQuery] = []
        for indexedResult in indexedResults {
            switch indexedResult.result {
            case .success(let result):
                successfulResults.append(result)
            case .failure(let error):
                failedQueries.append(FailedSearchQuery(query: indexedResult.query, error: error))
            }
        }
        Log.network.notice(
            "Expanded search completed: queryCount=\(plan.queries.count, privacy: .public), partialFailureCount=\(failedQueries.count, privacy: .public)"
        )

        guard !successfulResults.isEmpty else {
            guard let firstFailure = failedQueries.first else {
                return .failure(.unknown("展開検索の実行結果がありません"))
            }
            // 全クエリが失敗した場合は最初の失敗を返す。全て全文検索 API 非対応なら
            // この値が `.unsupported` となり、呼び出し側の縮退契機になる。
            return .failure(firstFailure.error)
        }

        let merged = SearchCandidateMerger.merge(
            successfulResults,
            limit: plan.candidatePoolLimit
        )
        if merged.didTruncate {
            Log.network.notice(
                "Expanded search candidates truncated: uniqueCandidateCount=\(merged.totalCandidateCount, privacy: .public)"
            )
        }
        let executedQueries = successfulResults.map(\.query)

        guard !merged.orderedIDs.isEmpty else {
            return .success(
                ExpandedSearchOutcome(
                    issues: [],
                    votesByID: merged.votesByID,
                    executedQueries: executedQueries,
                    failedQueries: failedQueries,
                    didTruncateCandidates: merged.didTruncate,
                    totalCandidateCount: merged.totalCandidateCount
                )
            )
        }

        do {
            let page = try await client.issues(
                criteria: criteria,
                page: candidatePage,
                issueIds: merged.orderedIDs,
                sort: "updated_on:desc"
            )
            return .success(
                ExpandedSearchOutcome(
                    issues: RedmineMapper.issues(from: page).items,
                    votesByID: merged.votesByID,
                    executedQueries: executedQueries,
                    failedQueries: failedQueries,
                    didTruncateCandidates: merged.didTruncate,
                    totalCandidateCount: merged.totalCandidateCount
                )
            )
        } catch {
            return .failure(normalize(error))
        }
    }

    func searchIssueCandidates(
        _ ctx: RedmineServerContext,
        query: String,
        projectIdentifier: String?,
        limit: Int,
        allWords: Bool
    ) async -> Result<[IssueSearchCandidate], AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalizedQuery.isEmpty else {
            return .failure(.validation("検索キーワードを入力してください"))
        }

        do {
            let page = try await client.search(
                query: normalizedQuery,
                projectIdentifier: projectIdentifier,
                page: .first(limit: min(max(1, limit), PageRequest.maxLimit)),
                allWords: allWords
            )
            return .success(RedmineMapper.searchCandidates(from: page))
        } catch AppError.notFound {
            return .failure(.unsupported("この Redmine サーバーは全文検索 API に対応していません"))
        } catch {
            return .failure(normalize(error))
        }
    }

    func loadProjectIssueAggregate(
        _ ctx: RedmineServerContext,
        project: Project
    ) async -> Result<ProjectIssueAggregate, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)

        do {
            let recentPage = try await client.issues(
                criteria: IssueSearchCriteria(projectId: project.id, statusScope: .any),
                page: .first(limit: PageRequest.maxLimit),
                sort: "updated_on:desc"
            )
            let highPriorityOpenPage = try await client.issues(
                criteria: IssueSearchCriteria(projectId: project.id, statusScope: .open),
                page: .first(limit: 15),
                sort: "priority:desc,updated_on:desc"
            )
            return .success(
                RedmineMapper.projectIssueAggregate(
                    projectName: project.name,
                    recentPage: recentPage,
                    highPriorityOpenPage: highPriorityOpenPage
                )
            )
        } catch {
            return .failure(normalize(error))
        }
    }

    // MARK: - チケット詳細

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        let key = issueDetailKey(ctx, id: id)

        if let cached = await cache.value(CodableIssue.self, key: key) {
            return .success(cached.issue)
        }

        return await fetchAndCacheIssueDetail(ctx, id: id)
    }

    func refreshIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        return await fetchAndCacheIssueDetail(ctx, id: id)
    }

    func updateIssueDescription(
        _ ctx: RedmineServerContext,
        issueId: Int,
        description: String
    ) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        do {
            try await client.updateIssue(
                id: issueId,
                fields: IssueUpdateRequestDTO(description: description)
            )
        } catch {
            return .failure(normalize(error))
        }
        return await invalidateAndRefreshIssueDetail(ctx, id: issueId)
    }

    func addComment(
        _ ctx: RedmineServerContext,
        issueId: Int,
        notes: String
    ) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        do {
            try await client.updateIssue(id: issueId, fields: IssueUpdateRequestDTO(notes: notes))
        } catch {
            return .failure(normalize(error))
        }
        return await invalidateAndRefreshIssueDetail(ctx, id: issueId)
    }

    func updateComment(
        _ ctx: RedmineServerContext,
        issueId: Int,
        journalId: Int,
        notes: String
    ) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        do {
            try await client.updateJournal(id: journalId, notes: notes)
        } catch {
            return .failure(normalize(error))
        }
        return await invalidateAndRefreshIssueDetail(ctx, id: issueId)
    }

    func createIssue(
        _ ctx: RedmineServerContext,
        draft: IssueDraft
    ) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        let client = clientFactory.makeClient(for: ctx)
        do {
            let dto = try await client.createIssue(IssueCreateRequestDTO(draft: draft))
            let domain = RedmineMapper.issue(from: dto)
            await cache.invalidate(serverId: ctx.serverId, identifierPrefix: issuesIdentifierPrefix)
            return .success(domain)
        } catch {
            return .failure(normalize(error))
        }
    }

    func loadIssueCreationMetadata(
        _ ctx: RedmineServerContext,
        projectIdentifier: String
    ) async -> Result<IssueCreationMetadata, AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(
            serverId: ctx.serverId,
            identifier: "creation-meta/\(projectIdentifier)"
        )

        if let cached = await cache.value(IssueCreationMetadata.self, key: key) {
            return .success(cached)
        }

        let client = clientFactory.makeClient(for: ctx)
        do {
            let priorities = try await client.issuePriorities()
            let trackers = try await client.projectTrackers(projectId: projectIdentifier)
            let metadata = RedmineMapper.creationMetadata(
                trackers: trackers,
                priorities: priorities
            )
            await cache.store(metadata, key: key, ttl: defaultTTL)
            return .success(metadata)
        } catch {
            return .failure(normalize(error))
        }
    }

    private func fetchAndCacheIssueDetail(
        _ ctx: RedmineServerContext,
        id: Int
    ) async -> Result<Issue, AppError> {
        let key = issueDetailKey(ctx, id: id)
        let client = clientFactory.makeClient(for: ctx)
        do {
            let dto = try await client.issue(id: id, include: [.journals, .attachments, .relations])
            let domain = RedmineMapper.issue(from: dto)
            await cache.store(CodableIssue(issue: domain), key: key, ttl: defaultTTL)
            return .success(domain)
        } catch {
            return .failure(normalize(error))
        }
    }

    private func invalidateAndRefreshIssueDetail(
        _ ctx: RedmineServerContext,
        id: Int
    ) async -> Result<Issue, AppError> {
        await cache.invalidate(key: issueDetailKey(ctx, id: id))
        return await fetchAndCacheIssueDetail(ctx, id: id)
    }

    // MARK: - Wiki

    func loadWikiIndex(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<[WikiPageSummary], AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(serverId: ctx.serverId, identifier: "wiki-index/\(projectId)")

        if let cached = await cache.value([CodableWikiSummary].self, key: key) {
            return .success(cached.map(\.summary))
        }

        let client = clientFactory.makeClient(for: ctx)
        do {
            let dtos = try await client.wikiIndex(projectId: projectId)
            let domain = dtos.map(RedmineMapper.wikiSummary)
            await cache.store(domain.map(CodableWikiSummary.init), key: key, ttl: defaultTTL)
            return .success(domain)
        } catch {
            return .failure(normalize(error))
        }
    }

    func loadWikiPage(
        _ ctx: RedmineServerContext,
        projectId: String,
        title: String
    ) async -> Result<WikiPage, AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(serverId: ctx.serverId, identifier: "wiki/\(projectId)/\(title)")

        if let cached = await cache.value(CodableWikiPage.self, key: key) {
            return .success(cached.page)
        }

        let client = clientFactory.makeClient(for: ctx)
        do {
            let dto = try await client.wikiPage(projectId: projectId, title: title)
            let domain = RedmineMapper.wikiPage(from: dto)
            await cache.store(CodableWikiPage(page: domain), key: key, ttl: defaultTTL)
            return .success(domain)
        } catch {
            return .failure(normalize(error))
        }
    }

    // MARK: - フィルタメタデータ

    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(serverId: ctx.serverId, identifier: "filter-meta/\(projectId)")

        if let cached = await cache.value(CodableFilterMetadata.self, key: key) {
            return .success(cached.metadata)
        }

        let client = clientFactory.makeClient(for: ctx)
        do {
            let statuses = try await client.issueStatuses()
            let memberships = try await client.memberships(projectId: projectId)
            let metadata = RedmineMapper.filterMetadata(
                statuses: statuses,
                memberships: memberships
            )
            await cache.store(CodableFilterMetadata(metadata: metadata), key: key, ttl: defaultTTL)
            return .success(metadata)
        } catch {
            return .failure(normalize(error))
        }
    }

    // MARK: - コンテキスト切替

    /// アクティブ `serverId` が変わった場合、旧サーバーのキャッシュを破棄する。
    private func switchContextIfNeeded(_ ctx: RedmineServerContext) async {
        guard activeServerId != ctx.serverId else { return }
        if let previous = activeServerId {
            await cache.invalidateAll(serverId: previous)
        }
        activeServerId = ctx.serverId
    }

    // MARK: - 補助

    private func issuesIdentifier(_ filter: IssueFilter, _ page: PageRequest) -> String {
        "\(issuesIdentifierPrefix)s=\(filter.statusId.map(String.init) ?? "")"
            + "&a=\(filter.assignedToId.map(String.init) ?? "")"
            + "&p=\(filter.priorityId.map(String.init) ?? "")"
            + "&pj=\(filter.projectId.map(String.init) ?? "")"
            + "&o=\(page.offset)&l=\(page.limit)"
    }

    private var issuesIdentifierPrefix: String { "issues?" }

    private func normalizedKeywords(_ keywords: [String]) -> String {
        keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func issueDetailKey(_ ctx: RedmineServerContext, id: Int) -> CacheKey {
        CacheKey(serverId: ctx.serverId, identifier: "issue/\(id)")
    }

    /// throw された任意のエラーを `AppError` へ正規化する。
    private func normalize(_ error: Error) -> AppError {
        if let appError = error as? AppError { return appError }
        return .unknown(error.localizedDescription)
    }
}

// MARK: - キャッシュ用 Codable ラッパー

/// `Page<Issue>` はそのまま Codable にできないため、キャッシュ保存用にラップする。
private struct CodableIssuePage: Codable {
    let items: [CodableIssue]
    let offset: Int
    let limit: Int
    let totalCount: Int

    init(page: Page<Issue>) {
        self.items = page.items.map(CodableIssue.init)
        self.offset = page.offset
        self.limit = page.limit
        self.totalCount = page.totalCount
    }

    var page: Page<Issue> {
        Page(
            items: items.map(\.issue),
            offset: offset,
            limit: limit,
            totalCount: totalCount
        )
    }
}

private struct CodableIssue: Codable {
    let id: Int
    let subject: String
    let description: String
    let status: CodableStatus?
    let assignedTo: CodableUser?
    let priorityName: String?
    let dueDate: Date?
    let updatedOn: Date?
    let journals: [CodableJournal]

    init(issue: Issue) {
        self.id = issue.id
        self.subject = issue.subject
        self.description = issue.description
        self.status = issue.status.map(CodableStatus.init)
        self.assignedTo = issue.assignedTo.map(CodableUser.init)
        self.priorityName = issue.priorityName
        self.dueDate = issue.dueDate
        self.updatedOn = issue.updatedOn
        self.journals = issue.journals.map(CodableJournal.init)
    }

    var issue: Issue {
        Issue(
            id: id,
            subject: subject,
            description: description,
            status: status?.value,
            assignedTo: assignedTo?.value,
            priorityName: priorityName,
            dueDate: dueDate,
            updatedOn: updatedOn,
            journals: journals.map(\.value)
        )
    }
}

private struct CodableStatus: Codable {
    let id: Int
    let name: String
    let isClosed: Bool
    init(_ status: IssueStatus) {
        self.id = status.id
        self.name = status.name
        self.isClosed = status.isClosed
    }
    var value: IssueStatus { IssueStatus(id: id, name: name, isClosed: isClosed) }
}

private struct CodableUser: Codable {
    let id: Int
    let name: String
    init(_ user: User) {
        self.id = user.id
        self.name = user.name
    }
    var value: User { User(id: id, name: name) }
}

private struct CodableJournal: Codable {
    let id: Int
    let author: CodableUser?
    let notes: String
    let createdOn: Date?
    let updatedOn: Date?
    init(_ journal: Journal) {
        self.id = journal.id
        self.author = journal.author.map(CodableUser.init)
        self.notes = journal.notes
        self.createdOn = journal.createdOn
        self.updatedOn = journal.updatedOn
    }
    var value: Journal {
        Journal(id: id, author: author?.value, notes: notes, createdOn: createdOn, updatedOn: updatedOn)
    }
}

private struct CodableWikiSummary: Codable {
    let title: String
    let parentTitle: String?
    let updatedOn: Date?
    init(_ summary: WikiPageSummary) {
        self.title = summary.title
        self.parentTitle = summary.parentTitle
        self.updatedOn = summary.updatedOn
    }
    var summary: WikiPageSummary {
        WikiPageSummary(title: title, parentTitle: parentTitle, updatedOn: updatedOn)
    }
}

private struct CodableWikiPage: Codable {
    let title: String
    let text: String
    let updatedOn: Date?
    let author: String?
    init(page: WikiPage) {
        self.title = page.title
        self.text = page.text
        self.updatedOn = page.updatedOn
        self.author = page.author
    }
    var page: WikiPage {
        WikiPage(title: title, text: text, updatedOn: updatedOn, author: author)
    }
}

private struct CodableFilterMetadata: Codable {
    let statuses: [CodableStatus]
    let assignees: [CodableUser]
    let priorities: [String]
    init(metadata: IssueFilterMetadata) {
        self.statuses = metadata.statuses.map(CodableStatus.init)
        self.assignees = metadata.assignees.map(CodableUser.init)
        self.priorities = metadata.priorities
    }
    var metadata: IssueFilterMetadata {
        IssueFilterMetadata(
            statuses: statuses.map(\.value),
            assignees: assignees.map(\.value),
            priorities: priorities
        )
    }
}
