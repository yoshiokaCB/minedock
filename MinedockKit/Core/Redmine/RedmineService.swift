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
    func loadWikiIndex(_ ctx: RedmineServerContext, projectId: String) async -> Result<[WikiPageSummary], AppError>
    func loadWikiPage(_ ctx: RedmineServerContext, projectId: String, title: String) async -> Result<WikiPage, AppError>
    func loadFilterMetadata(_ ctx: RedmineServerContext, projectId: String) async -> Result<IssueFilterMetadata, AppError>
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

    // MARK: - チケット詳細

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        await switchContextIfNeeded(ctx)
        let key = CacheKey(serverId: ctx.serverId, identifier: "issue/\(id)")

        if let cached = await cache.value(CodableIssue.self, key: key) {
            return .success(cached.issue)
        }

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
        "issues?s=\(filter.statusId.map(String.init) ?? "")"
            + "&a=\(filter.assignedToId.map(String.init) ?? "")"
            + "&p=\(filter.priorityId.map(String.init) ?? "")"
            + "&pj=\(filter.projectId.map(String.init) ?? "")"
            + "&o=\(page.offset)&l=\(page.limit)"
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
    let journals: [CodableJournal]

    init(issue: Issue) {
        self.id = issue.id
        self.subject = issue.subject
        self.description = issue.description
        self.status = issue.status.map(CodableStatus.init)
        self.assignedTo = issue.assignedTo.map(CodableUser.init)
        self.priorityName = issue.priorityName
        self.dueDate = issue.dueDate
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
    init(_ journal: Journal) {
        self.id = journal.id
        self.author = journal.author.map(CodableUser.init)
        self.notes = journal.notes
        self.createdOn = journal.createdOn
    }
    var value: Journal {
        Journal(id: id, author: author?.value, notes: notes, createdOn: createdOn)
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
