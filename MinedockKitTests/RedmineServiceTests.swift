import XCTest
@testable import MinedockKit

/// タスク 3.3: RedmineService（リード/ライトスルーキャッシュ・コンテキスト切替破棄）の検証。
final class RedmineServiceTests: XCTestCase {

    private let baseURL = URL(string: "https://redmine.example.com")!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeContext(serverId: ServerID = ServerID()) -> RedmineServerContext {
        RedmineServerContext(
            serverId: serverId,
            baseURL: baseURL,
            contentFormat: .markdown,
            apiKey: "key-\(serverId.rawValue.uuidString.prefix(4))"
        )
    }

    private func makeService() -> DefaultRedmineService {
        let factory = DefaultRedmineAPIClientFactory(session: MockURLProtocol.makeSession())
        return DefaultRedmineService(clientFactory: factory, cache: InMemoryCacheStore())
    }

    /// /issues.json へのリクエスト回数。
    private func issuesRequestCount() -> Int {
        MockURLProtocol.recordedRequests.filter {
            $0.url?.path.contains("/issues.json") == true
        }.count
    }

    private func issueDetailRequestCount(id: Int) -> Int {
        MockURLProtocol.recordedRequests.filter {
            $0.url?.path == "/issues/\(id).json" && $0.httpMethod == "GET"
        }.count
    }

    // MARK: - キャッシュ ミス → ヒット

    func testIssuesCacheMissThenHitDoesNotRefetch() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"issues":[{"id":1,"subject":"A"}],"total_count":1,"offset":0,"limit":25}"#.utf8))
        }
        let service = makeService()
        let ctx = makeContext()
        let filter = IssueFilter()
        let page = PageRequest()

        // 1 回目: ミス → API 取得。
        let first = await service.loadIssues(ctx, filter: filter, page: page)
        // 2 回目: ヒット → API を呼ばない。
        let second = await service.loadIssues(ctx, filter: filter, page: page)

        guard case .success(let firstPage) = first, case .success(let secondPage) = second else {
            return XCTFail("両方 success を期待")
        }
        XCTAssertEqual(firstPage.items.first?.subject, "A")
        XCTAssertEqual(secondPage.items.first?.subject, "A")
        // 2 回目はキャッシュ経由のため API リクエストは 1 回のみ。
        XCTAssertEqual(issuesRequestCount(), 1)
    }

    func testLoadIssuesReturnsDomainModels() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"issues":[{"id":9,"subject":"Domain","status":{"id":2,"name":"WIP"}}],"total_count":1,"offset":0,"limit":25}"#.utf8))
        }
        let service = makeService()

        let result = await service.loadIssues(makeContext(), filter: IssueFilter(), page: PageRequest())

        guard case .success(let page) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(page.items.first?.status?.name, "WIP")
    }

    func testTestConnectionSuccess() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"user":{"id":1,"login":"alice","firstname":"Alice"}}"#.utf8))
        }
        let service = makeService()

        let result = await service.testConnection(baseURL: baseURL, apiKey: "k")

        guard case .success(let user) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(user.displayName, "Alice")
    }

    func testTestConnectionUnauthorized() async {
        MockURLProtocol.handler = { _ in (401, Data("{}".utf8)) }
        let service = makeService()

        let result = await service.testConnection(baseURL: baseURL, apiKey: "bad")

        guard case .failure(let error) = result else { return XCTFail("failure を期待") }
        XCTAssertEqual(error, .unauthorized)
    }

    func testErrorReturnedAsFailureResult() async {
        MockURLProtocol.handler = { _ in (500, Data("{}".utf8)) }
        let service = makeService()

        let result = await service.loadIssueDetail(makeContext(), id: 1)

        guard case .failure(let error) = result else { return XCTFail("failure を期待") }
        XCTAssertEqual(error, .server(500))
    }

    // MARK: - チケット詳細再取得と書き込みファサード

    func testRefreshIssueDetailBypassesCachedDetailAndUpdatesCache() async {
        var detailLoads = 0
        MockURLProtocol.handler = { request in
            guard request.url?.path == "/issues/42.json" else {
                return (404, Data())
            }
            detailLoads += 1
            if detailLoads == 1 {
                return (200, Data(#"{"issue":{"id":42,"subject":"Old"}}"#.utf8))
            }
            return (200, Data(#"{"issue":{"id":42,"subject":"Fresh"}}"#.utf8))
        }
        let service = makeService()
        let ctx = makeContext()

        _ = await service.loadIssueDetail(ctx, id: 42)
        let refreshed = await service.refreshIssueDetail(ctx, id: 42)
        let cachedAgain = await service.loadIssueDetail(ctx, id: 42)

        guard
            case .success(let refreshedIssue) = refreshed,
            case .success(let cachedIssue) = cachedAgain
        else {
            return XCTFail("success を期待")
        }
        XCTAssertEqual(refreshedIssue.subject, "Fresh")
        XCTAssertEqual(cachedIssue.subject, "Fresh")
        XCTAssertEqual(issueDetailRequestCount(id: 42), 2)
    }

    func testUpdateIssueDescriptionInvalidatesAndRefreshesDetail() async throws {
        MockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("PUT", "/issues/42.json"):
                let body = try XCTUnwrap(MockURLProtocol.bodyData(of: request))
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let issue = try XCTUnwrap(object["issue"] as? [String: Any])
                XCTAssertEqual(issue["description"] as? String, "Updated")
                return (204, Data())
            case ("GET", "/issues/42.json"):
                return (200, Data(#"{"issue":{"id":42,"subject":"S","description":"Updated"}}"#.utf8))
            default:
                return (404, Data())
            }
        }
        let service = makeService()

        let result = await service.updateIssueDescription(
            makeContext(),
            issueId: 42,
            description: "Updated"
        )

        guard case .success(let issue) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(issue.description, "Updated")
    }

    func testAddCommentInvalidatesAndRefreshesDetail() async throws {
        MockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("PUT", "/issues/42.json"):
                let body = try XCTUnwrap(MockURLProtocol.bodyData(of: request))
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let issue = try XCTUnwrap(object["issue"] as? [String: Any])
                XCTAssertEqual(issue["notes"] as? String, "New note")
                return (204, Data())
            case ("GET", "/issues/42.json"):
                return (200, Data(#"{"issue":{"id":42,"subject":"S","journals":[{"id":7,"notes":"New note"}]}}"#.utf8))
            default:
                return (404, Data())
            }
        }
        let service = makeService()

        let result = await service.addComment(makeContext(), issueId: 42, notes: "New note")

        guard case .success(let issue) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(issue.journals.first?.notes, "New note")
    }

    func testUpdateCommentInvalidatesAndRefreshesDetail() async throws {
        MockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("PUT", "/journals/7.json"):
                let body = try XCTUnwrap(MockURLProtocol.bodyData(of: request))
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let journal = try XCTUnwrap(object["journal"] as? [String: Any])
                XCTAssertEqual(journal["notes"] as? String, "Fixed")
                return (204, Data())
            case ("GET", "/issues/42.json"):
                return (200, Data(#"{"issue":{"id":42,"subject":"S","journals":[{"id":7,"notes":"Fixed"}]}}"#.utf8))
            default:
                return (404, Data())
            }
        }
        let service = makeService()

        let result = await service.updateComment(
            makeContext(),
            issueId: 42,
            journalId: 7,
            notes: "Fixed"
        )

        guard case .success(let issue) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(issue.journals.first?.notes, "Fixed")
    }

    func testWriteFailureLeavesCachedDetailUntouched() async {
        var getCount = 0
        MockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/issues/42.json"):
                getCount += 1
                return (200, Data(#"{"issue":{"id":42,"subject":"Cached"}}"#.utf8))
            case ("PUT", "/issues/42.json"):
                return (500, Data())
            default:
                return (404, Data())
            }
        }
        let service = makeService()
        let ctx = makeContext()

        _ = await service.loadIssueDetail(ctx, id: 42)
        let update = await service.updateIssueDescription(ctx, issueId: 42, description: "Updated")
        let cached = await service.loadIssueDetail(ctx, id: 42)

        guard case .failure(let error) = update else { return XCTFail("failure を期待") }
        XCTAssertEqual(error, .server(500))
        guard case .success(let cachedIssue) = cached else { return XCTFail("cached success を期待") }
        XCTAssertEqual(cachedIssue.subject, "Cached")
        XCTAssertEqual(getCount, 1)
    }

    func testRefreshFailureAfterSuccessfulWriteInvalidatesCachedDetail() async {
        var getCount = 0
        MockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/issues/42.json"):
                getCount += 1
                if getCount == 1 {
                    return (200, Data(#"{"issue":{"id":42,"subject":"Cached"}}"#.utf8))
                }
                return (500, Data())
            case ("PUT", "/issues/42.json"):
                return (204, Data())
            default:
                return (404, Data())
            }
        }
        let service = makeService()
        let ctx = makeContext()

        _ = await service.loadIssueDetail(ctx, id: 42)
        let update = await service.updateIssueDescription(ctx, issueId: 42, description: "Updated")
        let afterFailure = await service.loadIssueDetail(ctx, id: 42)

        guard case .failure(let updateError) = update else { return XCTFail("failure を期待") }
        XCTAssertEqual(updateError, .server(500))
        guard case .failure(let reloadError) = afterFailure else {
            return XCTFail("キャッシュ失効後の再取得 failure を期待")
        }
        XCTAssertEqual(reloadError, .server(500))
        XCTAssertEqual(getCount, 3)
    }

    // MARK: - コンテキスト切替でのキャッシュ破棄

    func testContextSwitchDiscardsOtherServerCache() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"issues":[{"id":1,"subject":"A"}],"total_count":1,"offset":0,"limit":25}"#.utf8))
        }
        let service = makeService()
        let serverA = makeContext()
        let serverB = makeContext()
        let filter = IssueFilter()
        let page = PageRequest()

        // A をロード（キャッシュ格納）。
        _ = await service.loadIssues(serverA, filter: filter, page: page)
        XCTAssertEqual(issuesRequestCount(), 1)

        // B へ切替（A のキャッシュは破棄される）。
        _ = await service.loadIssues(serverB, filter: filter, page: page)
        XCTAssertEqual(issuesRequestCount(), 2)

        // 再び A をロード → A のキャッシュは破棄済みなので再取得が発生する。
        _ = await service.loadIssues(serverA, filter: filter, page: page)
        XCTAssertEqual(issuesRequestCount(), 3)
    }

    func testSameContextRepeatedDoesNotDiscardCache() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"issues":[],"total_count":0,"offset":0,"limit":25}"#.utf8))
        }
        let service = makeService()
        let ctx = makeContext()

        _ = await service.loadIssues(ctx, filter: IssueFilter(), page: PageRequest())
        _ = await service.loadIssues(ctx, filter: IssueFilter(), page: PageRequest())

        // 同一コンテキストの 2 回目はキャッシュヒットで API 呼び出しは 1 回。
        XCTAssertEqual(issuesRequestCount(), 1)
    }

    // MARK: - プロジェクト（ページネーション集約）

    func testLoadProjectsAggregatesPages() async {
        // total_count=150, limit=100 → 2 ページ取得して集約する（offset で分岐）。
        MockURLProtocol.handler = { request in
            let isSecondPage = request.url?.query?.contains("offset=100") == true
            if isSecondPage {
                return (200, Data(#"{"projects":[{"id":3,"identifier":"c","name":"C"}],"total_count":150,"offset":100,"limit":100}"#.utf8))
            } else {
                return (200, Data(#"{"projects":[{"id":1,"identifier":"a","name":"A"},{"id":2,"identifier":"b","name":"B"}],"total_count":150,"offset":0,"limit":100}"#.utf8))
            }
        }
        let service = makeService()

        let result = await service.loadProjects(makeContext())

        guard case .success(let projects) = result else { return XCTFail("success を期待") }
        // 1 ページ目(offset=0)で hasNextPage、2 ページ目(offset=100)を取得して集約する。
        XCTAssertEqual(projects.map(\.id), [1, 2, 3])
    }

    // MARK: - チケット作成と作成メタデータ

    func testCreateIssueInvalidatesIssueListCacheForServer() async throws {
        var listLoads = 0
        MockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/issues.json"):
                listLoads += 1
                let subject = listLoads == 1 ? "Before" : "After"
                return (
                    200,
                    Data(#"{"issues":[{"id":1,"subject":"\#(subject)"}],"total_count":1,"offset":0,"limit":25}"#.utf8)
                )
            case ("POST", "/issues.json"):
                let body = try XCTUnwrap(MockURLProtocol.bodyData(of: request))
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let issue = try XCTUnwrap(object["issue"] as? [String: Any])
                XCTAssertEqual(issue["project_id"] as? String, "alpha")
                XCTAssertEqual(issue["subject"] as? String, "Created")
                return (201, Data(#"{"issue":{"id":99,"subject":"Created"}}"#.utf8))
            default:
                return (404, Data())
            }
        }
        let service = makeService()
        let ctx = makeContext()
        let filter = IssueFilter()
        let page = PageRequest()

        _ = await service.loadIssues(ctx, filter: filter, page: page)
        let created = await service.createIssue(
            ctx,
            draft: IssueDraft(projectIdentifier: "alpha", subject: "Created")
        )
        let reloaded = await service.loadIssues(ctx, filter: filter, page: page)

        guard case .success(let issue) = created else { return XCTFail("create success を期待") }
        XCTAssertEqual(issue.id, 99)
        guard case .success(let issuePage) = reloaded else {
            return XCTFail("reload success を期待")
        }
        XCTAssertEqual(issuePage.items.first?.subject, "After")
        XCTAssertEqual(listLoads, 2)
    }

    func testLoadIssueCreationMetadataCachesTrackersAndPriorities() async {
        var prioritiesLoads = 0
        var trackersLoads = 0
        MockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/enumerations/issue_priorities.json":
                prioritiesLoads += 1
                return (
                    200,
                    Data(#"{"issue_priorities":[{"id":2,"name":"Normal","is_default":true}]}"#.utf8)
                )
            case "/projects/alpha.json":
                trackersLoads += 1
                XCTAssertEqual(request.url?.query, "include=trackers")
                return (
                    200,
                    Data(#"{"project":{"id":1,"identifier":"alpha","trackers":[{"id":1,"name":"Bug"}]}}"#.utf8)
                )
            default:
                return (404, Data())
            }
        }
        let service = makeService()
        let ctx = makeContext()

        let first = await service.loadIssueCreationMetadata(ctx, projectIdentifier: "alpha")
        let second = await service.loadIssueCreationMetadata(ctx, projectIdentifier: "alpha")

        guard
            case .success(let firstMetadata) = first,
            case .success(let secondMetadata) = second
        else {
            return XCTFail("success を期待")
        }
        XCTAssertEqual(firstMetadata.trackers, [Tracker(id: 1, name: "Bug")])
        XCTAssertEqual(firstMetadata.priorities, [
            IssuePriority(id: 2, name: "Normal", isDefault: true)
        ])
        XCTAssertEqual(secondMetadata, firstMetadata)
        XCTAssertEqual(prioritiesLoads, 1)
        XCTAssertEqual(trackersLoads, 1)
    }
}
