import Foundation
import XCTest
@testable import MinedockKit

/// ai-search-discovery タスク 1.3: ハイブリッド検索と読み取り専用集約の検証。
final class RedmineSearchServiceTests: XCTestCase {
    private let baseURL = URL(string: "https://redmine.example.com")!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    func testHybridSearchUsesCandidateIDsForSecondRequest() async {
        MockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/search.json":
                return (200, Data(#"{"results":[{"id":12,"title":"Auth","type":"issue","description":"excerpt","datetime":"2026-07-15T01:00:00Z"}],"total_count":1,"offset":0,"limit":100}"#.utf8))
            case "/issues.json":
                return (200, Data(#"{"issues":[{"id":12,"subject":"Auth"}],"total_count":1,"offset":0,"limit":25}"#.utf8))
            default:
                return (404, Data())
            }
        }
        let service = makeService()

        let result = await service.searchIssues(
            makeContext(),
            criteria: IssueSearchCriteria(keywords: ["auth"], statusScope: .open),
            page: .first()
        )

        guard case .success(let page) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(page.items.map(\.id), [12])
        XCTAssertEqual(MockURLProtocol.recordedRequests.count, 2)
        XCTAssertNil(queryItems(MockURLProtocol.recordedRequests[0])["all_words"])
        let secondQuery = queryItems(MockURLProtocol.recordedRequests[1])
        XCTAssertEqual(secondQuery["issue_id"], "12")
        XCTAssertEqual(secondQuery["status_id"], "open")
    }

    func testHybridSearchCandidateZeroSkipsSecondRequest() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"results":[],"total_count":0,"offset":0,"limit":100}"#.utf8))
        }
        let service = makeService()

        let result = await service.searchIssues(
            makeContext(),
            criteria: IssueSearchCriteria(keywords: ["missing"]),
            page: .first()
        )

        guard case .success(let page) = result else { return XCTFail("success を期待") }
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.totalCount, 0)
        XCTAssertEqual(MockURLProtocol.recordedRequests.count, 1)
    }

    func testSearch404FallsBackToSubjectContains() async {
        MockURLProtocol.handler = { request in
            if request.url?.path == "/search.json" {
                return (404, Data())
            }
            return (200, Data(#"{"issues":[{"id":7,"subject":"Auth fallback"}],"total_count":1,"offset":0,"limit":25}"#.utf8))
        }
        let service = makeService()

        let result = await service.searchIssues(
            makeContext(),
            criteria: IssueSearchCriteria(keywords: ["auth", "error"]),
            page: .first()
        )

        guard case .success(let page) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(page.items.map(\.id), [7])
        XCTAssertEqual(MockURLProtocol.recordedRequests.count, 2)
        XCTAssertEqual(queryItems(MockURLProtocol.recordedRequests[1])["subject"], "~auth error")
    }

    func testCandidateSearch404ReturnsUnsupported() async {
        MockURLProtocol.handler = { _ in (404, Data()) }
        let result = await makeService().searchIssueCandidates(
            makeContext(),
            query: "auth",
            projectIdentifier: nil,
            limit: 20,
            allWords: true
        )

        guard case .failure(.unsupported(_)) = result else {
            return XCTFail("unsupported を期待")
        }
    }

    func testCandidateSearchReturnsLightweightDomainModels() async {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"results":[{"id":8,"title":"Closed issue","type":"issue-closed","description":"excerpt","datetime":"2026-07-15T01:00:00Z"}],"total_count":1,"offset":0,"limit":20}"#.utf8))
        }

        let result = await makeService().searchIssueCandidates(
            makeContext(),
            query: "closed",
            projectIdentifier: "alpha",
            limit: 20,
            allWords: false
        )

        guard case .success(let candidates) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(candidates.first?.id, 8)
        XCTAssertEqual(candidates.first?.excerpt, "excerpt")
        XCTAssertTrue(candidates.first?.isClosed == true)
        XCTAssertNotNil(candidates.first?.updatedOn)
        XCTAssertEqual(MockURLProtocol.recordedRequests.first?.url?.path, "/projects/alpha/search.json")
        XCTAssertEqual(queryItems(MockURLProtocol.recordedRequests[0])["all_words"], "0")
    }

    func testProjectAggregateUsesOnlyReadRequestsBuildsDistributionAndDoesNotCache() async {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            let query = self.queryItems(request)
            if query["status_id"] == "open" {
                return (200, Data(#"{"issues":[{"id":3,"subject":"Urgent","status":{"id":1,"name":"New"},"priority":{"id":5,"name":"Urgent"},"updated_on":"2026-07-15T01:00:00Z"}],"total_count":1,"offset":0,"limit":15}"#.utf8))
            }
            return (200, Data(#"{"issues":[{"id":1,"subject":"A","status":{"id":1,"name":"New"},"updated_on":"2026-07-15T02:00:00Z"},{"id":2,"subject":"B","status":{"id":5,"name":"Closed"},"updated_on":"2026-07-14T02:00:00Z"}],"total_count":42,"offset":0,"limit":100}"#.utf8))
        }
        let service = makeService()
        let project = Project(id: 9, identifier: "alpha", name: "Alpha")
        let context = makeContext()

        let result = await service.loadProjectIssueAggregate(context, project: project)
        _ = await service.loadProjectIssueAggregate(context, project: project)

        guard case .success(let aggregate) = result else { return XCTFail("success を期待") }
        XCTAssertEqual(aggregate.totalIssueCount, 42)
        XCTAssertEqual(aggregate.statusDistribution, [
            StatusCount(statusName: "New", count: 1),
            StatusCount(statusName: "Closed", count: 1)
        ])
        XCTAssertEqual(aggregate.recentIssues.map(\.id), [1, 2])
        XCTAssertEqual(aggregate.highPriorityOpenIssues.map(\.id), [3])
        XCTAssertEqual(MockURLProtocol.recordedRequests.count, 4)
        XCTAssertTrue(MockURLProtocol.recordedRequests.allSatisfy { $0.httpMethod == "GET" })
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
}
