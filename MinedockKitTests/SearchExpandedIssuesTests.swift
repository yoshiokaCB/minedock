import Foundation
import XCTest
@testable import MinedockKit

/// 展開検索の fan-out・候補統合・固定集合取得を HTTP 境界で検証する。
final class SearchExpandedIssuesTests: XCTestCase {
    private let baseURL = URL(string: "https://redmine.example.com")!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    func testFiveQueriesMergeCandidatesAndFetchIssuesOnceWithinURLLimits() async throws {
        let queries = [
            String(repeating: "a", count: 198) + "00",
            "query-01",
            "query-02",
            "query-03",
            "query-04"
        ]
        MockURLProtocol.handler = { request in
            if request.url?.path == "/issues.json" {
                return (
                    200,
                    self.pageData(
                        key: "issues",
                        items: [
                            ["id": 3, "subject": "Third"],
                            ["id": 2, "subject": "Second"],
                            ["id": 1, "subject": "First"]
                        ],
                        totalCount: 3,
                        limit: 100
                    )
                )
            }

            let query = try XCTUnwrap(self.queryItems(request)["q"])
            let queryIndex = try XCTUnwrap(queries.firstIndex(of: query))
            let firstID = queryIndex * 40 + 1
            let results = (firstID..<(firstID + 60)).map { id in
                ["id": id, "title": "Issue \(id)", "type": "issue"] as [String: Any]
            }
            return (
                200,
                self.pageData(
                    key: "results",
                    items: results,
                    totalCount: results.count,
                    limit: 100
                )
            )
        }

        let result = await makeService().searchExpandedIssues(
            makeContext(),
            plan: ExpandedSearchPlan(
                queries: queries,
                candidateLimitPerQuery: 100,
                candidatePoolLimit: 100
            ),
            criteria: IssueSearchCriteria(statusScope: .open)
        )

        guard case .success(let outcome) = result else {
            return XCTFail("success を期待")
        }
        XCTAssertEqual(outcome.issues.map(\.id), [3, 2, 1])
        XCTAssertEqual(outcome.executedQueries, queries)
        XCTAssertTrue(outcome.failedQueries.isEmpty)
        XCTAssertTrue(outcome.didTruncateCandidates)
        XCTAssertEqual(outcome.totalCandidateCount, 220)

        let requests = MockURLProtocol.recordedRequests
        let searchRequests = requests.filter { $0.url?.path.hasSuffix("/search.json") == true }
        let issueRequests = requests.filter { $0.url?.path == "/issues.json" }
        XCTAssertEqual(searchRequests.count, 5)
        XCTAssertEqual(issueRequests.count, 1)
        XCTAssertEqual(
            Set(searchRequests.compactMap { queryItems($0)["q"] }),
            Set(queries)
        )
        XCTAssertTrue(searchRequests.allSatisfy {
            (queryItems($0)["q"]?.count ?? .max) <= 200
        })

        let issueRequest = try XCTUnwrap(issueRequests.first)
        let issueQuery = queryItems(issueRequest)
        let issueIDs = issueQuery["issue_id"]?.split(separator: ",") ?? []
        XCTAssertLessThanOrEqual(issueIDs.count, 100)
        XCTAssertEqual(issueQuery["status_id"], "open")
        XCTAssertEqual(issueQuery["sort"], "updated_on:desc")
        XCTAssertEqual(issueQuery["limit"], "100")
    }

    func testOneUnsupportedQueryContinuesWithRemainingQueries() async {
        let queries = ["unsupported", "auth", "timeout"]
        MockURLProtocol.handler = { request in
            if request.url?.path == "/issues.json" {
                return (
                    200,
                    self.pageData(
                        key: "issues",
                        items: [["id": 8, "subject": "Auth"]],
                        totalCount: 1,
                        limit: 50
                    )
                )
            }
            let query = self.queryItems(request)["q"]
            if query == "unsupported" {
                return (404, Data())
            }
            let id = query == "auth" ? 8 : 9
            return (
                200,
                self.pageData(
                    key: "results",
                    items: [["id": id, "title": query ?? "", "type": "issue"]],
                    totalCount: 1,
                    limit: 20
                )
            )
        }

        let result = await makeService().searchExpandedIssues(
            makeContext(),
            plan: ExpandedSearchPlan(
                queries: queries,
                candidateLimitPerQuery: 20,
                candidatePoolLimit: 50
            ),
            criteria: IssueSearchCriteria()
        )

        guard case .success(let outcome) = result else {
            return XCTFail("部分成功を期待")
        }
        XCTAssertEqual(outcome.executedQueries, ["auth", "timeout"])
        XCTAssertEqual(outcome.failedQueries.map(\.query), ["unsupported"])
        guard case .unsupported = outcome.failedQueries.first?.error else {
            return XCTFail("404 は unsupported として記録されることを期待")
        }
        XCTAssertEqual(
            MockURLProtocol.recordedRequests.filter { $0.url?.path == "/issues.json" }.count,
            1
        )
    }

    func testAllUnsupportedQueriesReturnUnsupportedWithoutFetchingIssues() async {
        MockURLProtocol.handler = { _ in (404, Data()) }

        let result = await makeService().searchExpandedIssues(
            makeContext(),
            plan: ExpandedSearchPlan(
                queries: ["one", "two", "three"],
                candidateLimitPerQuery: 20,
                candidatePoolLimit: 100
            ),
            criteria: IssueSearchCriteria()
        )

        guard case .failure(.unsupported) = result else {
            return XCTFail("unsupported を期待")
        }
        let requests = MockURLProtocol.recordedRequests
        XCTAssertEqual(requests.filter { $0.url?.path.hasSuffix("/search.json") == true }.count, 3)
        XCTAssertFalse(requests.contains { $0.url?.path == "/issues.json" })
    }

    func testFilterOnlySearchSkipsSearchEndpointAndFetchesIssuesOnce() async {
        MockURLProtocol.handler = { request in
            guard request.url?.path == "/issues.json" else {
                return (500, Data())
            }
            return (
                200,
                self.pageData(
                    key: "issues",
                    items: [
                        ["id": 11, "subject": "Newest"],
                        ["id": 10, "subject": "Older"]
                    ],
                    totalCount: 73,
                    limit: 50
                )
            )
        }

        let result = await makeService().searchExpandedIssues(
            makeContext(),
            plan: ExpandedSearchPlan(
                queries: [],
                candidateLimitPerQuery: 20,
                candidatePoolLimit: 50
            ),
            criteria: IssueSearchCriteria(projectId: 7, statusScope: .closed)
        )

        guard case .success(let outcome) = result else {
            return XCTFail("success を期待")
        }
        XCTAssertEqual(outcome.issues.map(\.id), [11, 10])
        XCTAssertEqual(outcome.executedQueries, [])
        XCTAssertEqual(outcome.votesByID, [:])
        XCTAssertTrue(outcome.didTruncateCandidates)
        XCTAssertEqual(outcome.totalCandidateCount, 73)

        let requests = MockURLProtocol.recordedRequests
        XCTAssertFalse(requests.contains { $0.url?.path.hasSuffix("/search.json") == true })
        XCTAssertEqual(requests.filter { $0.url?.path == "/issues.json" }.count, 1)
        guard let issueRequest = requests.first(where: { $0.url?.path == "/issues.json" }) else {
            return XCTFail("issues リクエストを期待")
        }
        let query = queryItems(issueRequest)
        XCTAssertNil(query["issue_id"])
        XCTAssertEqual(query["project_id"], "7")
        XCTAssertEqual(query["status_id"], "closed")
        XCTAssertEqual(query["sort"], "updated_on:desc")
        XCTAssertEqual(query["limit"], "50")
    }

    func testMergedCandidateZeroSkipsIssuesEndpoint() async {
        MockURLProtocol.handler = { _ in
            (
                200,
                self.pageData(
                    key: "results",
                    items: [],
                    totalCount: 0,
                    limit: 20
                )
            )
        }

        let result = await makeService().searchExpandedIssues(
            makeContext(),
            plan: ExpandedSearchPlan(
                queries: ["missing-one", "missing-two"],
                candidateLimitPerQuery: 20,
                candidatePoolLimit: 100
            ),
            criteria: IssueSearchCriteria()
        )

        guard case .success(let outcome) = result else {
            return XCTFail("success を期待")
        }
        XCTAssertTrue(outcome.issues.isEmpty)
        XCTAssertEqual(outcome.executedQueries, ["missing-one", "missing-two"])
        XCTAssertEqual(outcome.totalCandidateCount, 0)
        let requests = MockURLProtocol.recordedRequests
        XCTAssertEqual(requests.filter { $0.url?.path.hasSuffix("/search.json") == true }.count, 2)
        XCTAssertFalse(requests.contains { $0.url?.path == "/issues.json" })
    }

    func testExpandedSearchConcurrencyDoesNotExceedFiveQueries() async {
        XCTAssertEqual(AIInputBudget.searchQueryCandidateMaxCount, 5)
        ConcurrencyTrackingURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConcurrencyTrackingURLProtocol.self]
        let service = DefaultRedmineService(
            clientFactory: DefaultRedmineAPIClientFactory(
                session: URLSession(configuration: configuration)
            ),
            cache: InMemoryCacheStore()
        )
        let queries = (1...AIInputBudget.searchQueryCandidateMaxCount).map { "query-\($0)" }

        let result = await service.searchExpandedIssues(
            makeContext(),
            plan: ExpandedSearchPlan(
                queries: queries,
                candidateLimitPerQuery: 20,
                candidatePoolLimit: 100
            ),
            criteria: IssueSearchCriteria()
        )

        guard case .success = result else {
            return XCTFail("展開検索の成功を期待")
        }
        XCTAssertEqual(ConcurrencyTrackingURLProtocol.searchRequestCount, queries.count)
        XCTAssertGreaterThan(ConcurrencyTrackingURLProtocol.maximumConcurrentSearchCount, 1)
        XCTAssertLessThanOrEqual(
            ConcurrencyTrackingURLProtocol.maximumConcurrentSearchCount,
            AIInputBudget.searchQueryCandidateMaxCount
        )
    }

    private func makeContext() -> RedmineServerContext {
        RedmineServerContext(
            serverId: ServerID(),
            baseURL: baseURL,
            contentFormat: .markdown,
            apiKey: "api-key"
        )
    }

    private func makeService() -> DefaultRedmineService {
        DefaultRedmineService(
            clientFactory: DefaultRedmineAPIClientFactory(session: MockURLProtocol.makeSession()),
            cache: InMemoryCacheStore()
        )
    }

    private func queryItems(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.value.map { (item.name, $0) }
        })
    }

    private func pageData(
        key: String,
        items: [[String: Any]],
        totalCount: Int,
        limit: Int
    ) -> Data {
        try! JSONSerialization.data(
            withJSONObject: [
                key: items,
                "total_count": totalCount,
                "offset": 0,
                "limit": limit
            ]
        )
    }
}

/// 展開検索の実測同時実行数を記録するテスト専用 `URLProtocol`。
private final class ConcurrencyTrackingURLProtocol: URLProtocol {
    nonisolated(unsafe) private static var currentSearchCount = 0
    nonisolated(unsafe) private static var recordedMaximumConcurrentSearchCount = 0
    nonisolated(unsafe) private static var recordedSearchRequestCount = 0
    private static let lock = NSLock()

    static var maximumConcurrentSearchCount: Int {
        lock.withLock { recordedMaximumConcurrentSearchCount }
    }

    static var searchRequestCount: Int {
        lock.withLock { recordedSearchRequestCount }
    }

    static func reset() {
        lock.withLock {
            currentSearchCount = 0
            recordedMaximumConcurrentSearchCount = 0
            recordedSearchRequestCount = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let isSearch = request.url?.path.hasSuffix("/search.json") == true
        guard isSearch else {
            respond(isSearch: false)
            return
        }

        Self.lock.withLock {
            Self.currentSearchCount += 1
            Self.recordedSearchRequestCount += 1
            Self.recordedMaximumConcurrentSearchCount = max(
                Self.recordedMaximumConcurrentSearchCount,
                Self.currentSearchCount
            )
        }
        // `Thread.sleep` でスレッドを塞ぐと URLProtocol のロードが直列化され、
        // 実際には並行に発行されている要求の重なりを観測できない。応答を非同期に
        // 遅延させることで、スレッドを占有せずに在庫（同時実行数）を滞留させる。
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            Self.lock.withLock {
                Self.currentSearchCount -= 1
            }
            self.respond(isSearch: true)
        }
    }

    private func respond(isSearch: Bool) {
        let data = Self.pageData(
            key: isSearch ? "results" : "issues",
            items: [],
            limit: isSearch ? 20 : 100
        )
        let response = HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"),
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func pageData(
        key: String,
        items: [[String: Any]],
        limit: Int
    ) -> Data {
        try! JSONSerialization.data(
            withJSONObject: [
                key: items,
                "total_count": items.count,
                "offset": 0,
                "limit": limit,
            ]
        )
    }
}
