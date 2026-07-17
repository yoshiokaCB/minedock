import Foundation
import XCTest
@testable import MinedockKit

/// ai-search-discovery タスク 1.2: 検索 API と検索条件クエリの検証。
final class RedmineSearchAPIClientTests: XCTestCase {
    private let baseURL = URL(string: "https://redmine.example.com")!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    func testSearchUsesIssueOnlyProjectScopedEndpointAndClampedPage() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"results":[],"total_count":0,"offset":0,"limit":100}"#.utf8))
        }
        let client = makeClient()

        _ = try await client.search(
            query: "認証 エラー",
            projectIdentifier: "alpha project",
            page: PageRequest(offset: -1, limit: 500)
        )

        let request = try XCTUnwrap(MockURLProtocol.recordedRequests.first)
        XCTAssertEqual(request.url?.path.removingPercentEncoding, "/projects/alpha project/search.json")
        let query = queryItems(request)
        XCTAssertEqual(query["q"], "認証 エラー")
        XCTAssertEqual(query["issues"], "1")
        XCTAssertNil(query["all_words"])
        XCTAssertEqual(query["offset"], "0")
        XCTAssertEqual(query["limit"], "100")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Redmine-API-Key"), "api-key")
    }

    func testSearchAddsAllWordsZeroForORSearch() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"results":[],"total_count":0,"offset":0,"limit":25}"#.utf8))
        }

        _ = try await makeClient().search(
            query: "認証 エラー",
            projectIdentifier: nil,
            page: .first(),
            allWords: false
        )

        let request = try XCTUnwrap(MockURLProtocol.recordedRequests.first)
        XCTAssertEqual(queryItems(request)["all_words"], "0")
    }

    func testSearchOmitsAllWordsForExplicitANDSearch() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"results":[],"total_count":0,"offset":0,"limit":25}"#.utf8))
        }

        _ = try await makeClient().search(
            query: "認証 エラー",
            projectIdentifier: nil,
            page: .first(),
            allWords: true
        )

        let request = try XCTUnwrap(MockURLProtocol.recordedRequests.first)
        XCTAssertNil(queryItems(request)["all_words"])
    }

    func testIssueSearchCriteriaMapsIDsRangesStatusAssigneeSubjectAndSort() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"issues":[],"total_count":0,"offset":0,"limit":25}"#.utf8))
        }
        let client = makeClient()
        let criteria = IssueSearchCriteria(
            projectId: 9,
            statusScope: .open,
            assignee: .me,
            createdRange: SearchDateRange(
                from: utcDate(2026, 7, 1, hour: 23),
                to: utcDate(2026, 7, 15, hour: 12)
            ),
            updatedRange: SearchDateRange(to: utcDate(2026, 7, 10, hour: 8))
        )

        _ = try await client.issues(
            criteria: criteria,
            page: .first(),
            issueIds: Array(1...120),
            subjectContains: "login error",
            sort: "priority:desc,updated_on:desc"
        )

        let request = try XCTUnwrap(MockURLProtocol.recordedRequests.first)
        let query = queryItems(request)
        XCTAssertEqual(query["issue_id"]?.split(separator: ",").count, 100)
        XCTAssertEqual(query["status_id"], "open")
        XCTAssertEqual(query["assigned_to_id"], "me")
        XCTAssertEqual(query["project_id"], "9")
        XCTAssertEqual(query["created_on"], "><2026-07-01|2026-07-15")
        XCTAssertEqual(query["updated_on"], "<=2026-07-10")
        XCTAssertEqual(query["subject"], "~login error")
        XCTAssertEqual(query["sort"], "priority:desc,updated_on:desc")
    }

    func testSingleSidedDateRangesUseComparisonOperators() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"issues":[],"total_count":0,"offset":0,"limit":25}"#.utf8))
        }
        let client = makeClient()
        let criteria = IssueSearchCriteria(
            createdRange: SearchDateRange(from: utcDate(2026, 7, 1)),
            updatedRange: SearchDateRange(to: utcDate(2026, 7, 15))
        )

        _ = try await client.issues(criteria: criteria, page: .first())

        let query = queryItems(try XCTUnwrap(MockURLProtocol.recordedRequests.first))
        XCTAssertEqual(query["created_on"], ">=2026-07-01")
        XCTAssertEqual(query["updated_on"], "<=2026-07-15")
    }

    private func makeClient() -> RedmineAPIClient {
        RedmineAPIClient(
            context: RedmineServerContext(
                serverId: ServerID(),
                baseURL: baseURL,
                contentFormat: .markdown,
                apiKey: "api-key"
            ),
            session: MockURLProtocol.makeSession()
        )
    }

    private func queryItems(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.value.map { (item.name, $0) }
        })
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
}
