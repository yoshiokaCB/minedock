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
}
