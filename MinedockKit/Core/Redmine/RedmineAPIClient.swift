import Foundation

/// チケット詳細取得時に含めうる関連リソース（`include` クエリ）。
enum IssueInclude: String, CaseIterable {
    case journals
    case attachments
    case children
    case relations
}

/// Redmine API へ送る HTTP メソッド。
enum HTTPMethod: String, Equatable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
}

/// Redmine REST への認証付きアクセス・ページネーション・デコードを集約する actor（タスク 3.1）。
///
/// `X-Redmine-API-Key` をヘッダーで注入し、認証情報をクエリ文字列へ露出させない。
/// `offset/limit`（最大 100）でページ取得し `total_count` を `Page<T>` に集約する。
/// HTTP ステータス/デコード/ネットワーク失敗は `AppError` へ正規化して throw する。
actor RedmineAPIClient {
    private let context: RedmineServerContext
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(context: RedmineServerContext, session: URLSession) {
        self.context = context
        self.session = session
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    // MARK: - エンドポイント

    /// 接続テスト用に現在のユーザーを取得する。
    func currentUser() async throws -> RedmineUserDTO {
        let request = try makeRequest(path: "/users/current.json")
        let response: RedmineUserResponseDTO = try await send(request)
        return response.user
    }

    /// プロジェクト一覧をページ取得する。
    func projects(page: PageRequest) async throws -> Page<ProjectDTO> {
        let request = try makeRequest(path: "/projects.json", queryItems: pageQuery(page))
        return try await sendPaged(request, itemsKey: "projects", page: page)
    }

    /// フィルタ条件付きでチケット一覧をページ取得する。
    func issues(filter: IssueFilter, page: PageRequest) async throws -> Page<IssueDTO> {
        let request = try makeRequest(
            path: "/issues.json",
            queryItems: filterQuery(filter) + pageQuery(page)
        )
        return try await sendPaged(request, itemsKey: "issues", page: page)
    }

    /// チケットに限定した全文検索をページ取得する。
    ///
    /// プロジェクト識別子がある場合はプロジェクト配下の Search API を使用する。
    func search(
        query: String,
        projectIdentifier: String?,
        page: PageRequest,
        allWords: Bool = true
    ) async throws -> Page<SearchResultDTO> {
        let path: String
        if let projectIdentifier, !projectIdentifier.isEmpty {
            path = "/projects/\(projectIdentifier)/search.json"
        } else {
            path = "/search.json"
        }
        var queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "issues", value: "1")
        ]
        if !allWords {
            queryItems.append(URLQueryItem(name: "all_words", value: "0"))
        }
        let request = try makeRequest(
            path: path,
            queryItems: queryItems + pageQuery(page)
        )
        return try await sendPaged(request, itemsKey: "results", page: page)
    }

    /// 検索条件付きでチケット一覧をページ取得する。
    ///
    /// `issueIds` は Search API の候補絞り込み用で、Redmine の上限に合わせ先頭 100 件だけ送る。
    func issues(
        criteria: IssueSearchCriteria,
        page: PageRequest,
        issueIds: [Int] = [],
        subjectContains: String? = nil,
        sort: String? = nil
    ) async throws -> Page<IssueDTO> {
        let request = try makeRequest(
            path: "/issues.json",
            queryItems: searchCriteriaQuery(
                criteria,
                issueIds: issueIds,
                subjectContains: subjectContains,
                sort: sort
            ) + pageQuery(page)
        )
        return try await sendPaged(request, itemsKey: "issues", page: page)
    }

    /// チケット詳細を取得する（`include` で関連リソースを付加）。
    func issue(id: Int, include: [IssueInclude]) async throws -> IssueDTO {
        var query: [URLQueryItem] = []
        if !include.isEmpty {
            let value = include.map(\.rawValue).joined(separator: ",")
            query.append(URLQueryItem(name: "include", value: value))
        }
        let request = try makeRequest(path: "/issues/\(id).json", queryItems: query)
        let response: IssueResponseDTO = try await send(request)
        return response.issue
    }

    /// 説明編集・コメント追加用にチケットを更新する（`PUT /issues/{id}.json`）。
    func updateIssue(id: Int, fields: IssueUpdateRequestDTO) async throws {
        let request = try makeRequest(
            path: "/issues/\(id).json",
            method: .put,
            body: fields
        )
        try await sendNoContent(request)
    }

    /// コメントを更新する（`PUT /journals/{id}.json`）。
    ///
    /// Redmine では空 notes がジャーナル削除相当の挙動になりうるため、
    /// 呼び出し側はトリム後非空の本文だけを渡す。防御的に空文字は送信せず
    /// validation エラーとして扱う。
    func updateJournal(id: Int, notes: String) async throws {
        guard !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.validation("コメント本文を入力してください")
        }

        let request = try makeRequest(
            path: "/journals/\(id).json",
            method: .put,
            body: JournalUpdateRequestDTO(notes: notes)
        )
        try await sendNoContent(request, unsupportedStatusCodes: [404, 405, 406])
    }

    /// チケットを新規作成する（`POST /issues.json`）。
    func createIssue(_ draft: IssueCreateRequestDTO) async throws -> IssueDTO {
        let request = try makeRequest(path: "/issues.json", method: .post, body: draft)
        let response: IssueResponseDTO = try await send(request)
        return response.issue
    }

    /// プロジェクトの Wiki ページ一覧を取得する。
    func wikiIndex(projectId: String) async throws -> [WikiPageSummaryDTO] {
        let request = try makeRequest(path: "/projects/\(projectId)/wiki/index.json")
        let response: WikiIndexResponseDTO = try await send(request)
        return response.wikiPages
    }

    /// 指定タイトルの Wiki ページを取得する。
    func wikiPage(projectId: String, title: String) async throws -> WikiPageDTO {
        let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        let request = try makeRequest(
            path: "/projects/\(projectId)/wiki/\(encoded).json",
            queryItems: [URLQueryItem(name: "include", value: "attachments")]
        )
        let response: WikiPageResponseDTO = try await send(request)
        return response.wikiPage
    }

    /// チケットステータス一覧を取得する。
    func issueStatuses() async throws -> [IssueStatusDTO] {
        struct Response: Decodable { let issueStatuses: [IssueStatusDTO]
            enum CodingKeys: String, CodingKey { case issueStatuses = "issue_statuses" }
        }
        let request = try makeRequest(path: "/issue_statuses.json")
        let response: Response = try await send(request)
        return response.issueStatuses
    }

    /// チケット優先度一覧を取得する。
    func issuePriorities() async throws -> [IssuePriorityDTO] {
        let request = try makeRequest(path: "/enumerations/issue_priorities.json")
        let response: IssuePrioritiesResponseDTO = try await send(request)
        return response.issuePriorities
    }

    /// プロジェクトのメンバーシップ一覧を取得する。
    func memberships(projectId: String) async throws -> [MembershipDTO] {
        struct Response: Decodable { let memberships: [MembershipDTO] }
        let request = try makeRequest(
            path: "/projects/\(projectId)/memberships.json",
            queryItems: pageQuery(PageRequest(offset: 0, limit: PageRequest.maxLimit))
        )
        let response: Response = try await send(request)
        return response.memberships
    }

    /// プロジェクトで利用可能なトラッカー一覧を取得する。
    func projectTrackers(projectId: String) async throws -> [TrackerDTO] {
        let request = try makeRequest(
            path: "/projects/\(projectId).json",
            queryItems: [URLQueryItem(name: "include", value: "trackers")]
        )
        let response: ProjectTrackersResponseDTO = try await send(request)
        return response.project.trackers ?? []
    }

    // MARK: - リクエスト構築

    // `Data` も `Encodable` に適合するため、ボディ引数のラベルを generic 版と分けて
    // オーバーロード解決が generic 版へ再帰的に落ちる事故（無限再帰 → SIGKILL）を防ぐ。
    func makeRequest(
        path: String,
        queryItems: [URLQueryItem] = [],
        method: HTTPMethod = .get,
        rawBody: Data? = nil
    ) throws -> URLRequest {
        guard var components = URLComponents(
            url: context.baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else {
            throw AppError.network("URL の構築に失敗しました: \(path)")
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw AppError.network("URL の構築に失敗しました: \(path)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.httpBody = rawBody
        // 認証情報はヘッダーのみ。クエリ文字列には載せない（不変条件）。
        request.setValue(context.apiKey, forHTTPHeaderField: "X-Redmine-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if rawBody != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    func makeRequest<Body: Encodable>(
        path: String,
        queryItems: [URLQueryItem] = [],
        method: HTTPMethod,
        body: Body
    ) throws -> URLRequest {
        let data = try encoder.encode(body)
        return try makeRequest(path: path, queryItems: queryItems, method: method, rawBody: data)
    }

    private func pageQuery(_ page: PageRequest) -> [URLQueryItem] {
        [
            URLQueryItem(name: "offset", value: String(page.offset)),
            URLQueryItem(name: "limit", value: String(page.limit))
        ]
    }

    private func filterQuery(_ filter: IssueFilter) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let statusId = filter.statusId {
            items.append(URLQueryItem(name: "status_id", value: String(statusId)))
        }
        if let assignedToId = filter.assignedToId {
            items.append(URLQueryItem(name: "assigned_to_id", value: String(assignedToId)))
        }
        if let priorityId = filter.priorityId {
            items.append(URLQueryItem(name: "priority_id", value: String(priorityId)))
        }
        if let projectId = filter.projectId {
            items.append(URLQueryItem(name: "project_id", value: String(projectId)))
        }
        return items
    }

    private func searchCriteriaQuery(
        _ criteria: IssueSearchCriteria,
        issueIds: [Int],
        subjectContains: String?,
        sort: String?
    ) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        let ids = issueIds.prefix(PageRequest.maxLimit)
        if !ids.isEmpty {
            items.append(URLQueryItem(name: "issue_id", value: ids.map(String.init).joined(separator: ",")))
        }
        if let projectId = criteria.projectId {
            items.append(URLQueryItem(name: "project_id", value: String(projectId)))
        }

        switch criteria.statusScope {
        case .any:
            items.append(URLQueryItem(name: "status_id", value: "*"))
        case .open:
            items.append(URLQueryItem(name: "status_id", value: "open"))
        case .closed:
            items.append(URLQueryItem(name: "status_id", value: "closed"))
        case .specific(let id):
            items.append(URLQueryItem(name: "status_id", value: String(id)))
        }

        switch criteria.assignee {
        case .some(.me):
            items.append(URLQueryItem(name: "assigned_to_id", value: "me"))
        case .some(.user(let id)):
            items.append(URLQueryItem(name: "assigned_to_id", value: String(id)))
        case nil:
            break
        }

        if let value = dateRangeQuery(criteria.createdRange) {
            items.append(URLQueryItem(name: "created_on", value: value))
        }
        if let value = dateRangeQuery(criteria.updatedRange) {
            items.append(URLQueryItem(name: "updated_on", value: value))
        }
        if let subjectContains, !subjectContains.isEmpty {
            items.append(URLQueryItem(name: "subject", value: "~\(subjectContains)"))
        }
        if let sort, !sort.isEmpty {
            items.append(URLQueryItem(name: "sort", value: sort))
        }
        return items
    }

    private func dateRangeQuery(_ range: SearchDateRange?) -> String? {
        guard let range else { return nil }
        switch (range.from, range.to) {
        case (.some(let from), .some(let to)):
            return "><\(Self.dateOnlyFormatter.string(from: from))|\(Self.dateOnlyFormatter.string(from: to))"
        case (.some(let from), nil):
            return ">=\(Self.dateOnlyFormatter.string(from: from))"
        case (nil, .some(let to)):
            return "<=\(Self.dateOnlyFormatter.string(from: to))"
        case (nil, nil):
            return nil
        }
    }

    private static let dateOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    // MARK: - 送信とデコード

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data = try await fetch(request)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw AppError.decoding(String(describing: error))
        }
    }

    func sendNoContent(
        _ request: URLRequest,
        unsupportedStatusCodes: Set<Int> = []
    ) async throws {
        _ = try await fetch(
            request,
            successStatusCodes: 204..<205,
            unsupportedStatusCodes: unsupportedStatusCodes
        )
    }

    private func sendPaged<Item: Decodable>(
        _ request: URLRequest,
        itemsKey: String,
        page: PageRequest
    ) async throws -> Page<Item> {
        let data = try await fetch(request)
        do {
            let envelope = try decoder.decode(
                RedminePageEnvelope<Item>.self,
                from: data,
                itemsKey: itemsKey
            )
            // total_count はレスポンス由来。offset/limit はレスポンスに無ければ要求値で補う。
            return Page(
                items: envelope.items,
                offset: envelope.limit > 0 ? envelope.offset : page.offset,
                limit: envelope.limit > 0 ? envelope.limit : page.limit,
                totalCount: envelope.totalCount
            )
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError.decoding(String(describing: error))
        }
    }

    /// HTTP 通信を実行し、ステータスコードを `AppError` へ正規化する。
    private func fetch(
        _ request: URLRequest,
        successStatusCodes: Range<Int> = 200..<300,
        unsupportedStatusCodes: Set<Int> = []
    ) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError {
            throw AppError.network(urlError.localizedDescription)
        } catch {
            throw AppError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppError.network("HTTP レスポンスではありません")
        }

        switch http.statusCode {
        case let status where successStatusCodes.contains(status):
            return data
        case let status where unsupportedStatusCodes.contains(status):
            throw AppError.unsupported("この Redmine サーバーはコメント編集に対応していません")
        case 401, 403:
            throw AppError.unauthorized
        case 404:
            throw AppError.notFound
        case 422:
            throw AppError.validation(Self.bodyMessage(data))
        case 500..<600:
            throw AppError.server(http.statusCode)
        default:
            throw AppError.unknown("予期しない HTTP ステータス: \(http.statusCode)")
        }
    }

    /// レスポンスボディからエラーメッセージ（あれば）を抽出する。
    private static func bodyMessage(_ data: Data) -> String {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let errors = object["errors"] as? [String]
        else {
            return "検証エラー"
        }
        return errors.joined(separator: ", ")
    }
}

// MARK: - itemsKey 指定デコードの補助

private extension JSONDecoder {
    /// 動的な配列キーを持つページエンベロープをデコードする。
    func decode<Item: Decodable>(
        _ type: RedminePageEnvelope<Item>.Type,
        from data: Data,
        itemsKey: String
    ) throws -> RedminePageEnvelope<Item> {
        let wrapper = EnvelopeDecodingWrapper<Item>(itemsKey: itemsKey)
        return try wrapper.decode(from: data, using: self)
    }
}

/// `itemsKey` を渡しつつ `RedminePageEnvelope` をデコードするためのアダプタ。
private struct EnvelopeDecodingWrapper<Item: Decodable> {
    let itemsKey: String

    func decode(from data: Data, using decoder: JSONDecoder) throws -> RedminePageEnvelope<Item> {
        // userInfo 経由で itemsKey を渡し、init(from:) で参照する。
        decoder.userInfo[.redmineItemsKey] = itemsKey
        return try decoder.decode(KeyedEnvelope<Item>.self, from: data).envelope
    }
}

/// `userInfo` から itemsKey を受け取って `RedminePageEnvelope` を構築するラッパー。
private struct KeyedEnvelope<Item: Decodable>: Decodable {
    let envelope: RedminePageEnvelope<Item>

    init(from decoder: Decoder) throws {
        let itemsKey = decoder.userInfo[.redmineItemsKey] as? String ?? ""
        self.envelope = try RedminePageEnvelope(from: decoder, itemsKey: itemsKey)
    }
}

private extension CodingUserInfoKey {
    static let redmineItemsKey = CodingUserInfoKey(rawValue: "redmineItemsKey")!
}
