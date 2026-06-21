import XCTest
@testable import MinedockKit

/// タスク 3.1: RedmineAPIClient（認証ヘッダー・ページネーション・エラー正規化・デコード）の検証。
final class RedmineAPIClientTests: XCTestCase {

    private let baseURL = URL(string: "https://redmine.example.com")!
    private let apiKey = "secret-api-key-123"

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeClient() -> RedmineAPIClient {
        let context = RedmineServerContext(
            serverId: ServerID(),
            baseURL: baseURL,
            contentFormat: .markdown,
            apiKey: apiKey
        )
        return RedmineAPIClient(context: context, session: MockURLProtocol.makeSession())
    }

    private func respond(status: Int, json: String) {
        MockURLProtocol.handler = { _ in (status, Data(json.utf8)) }
    }

    // MARK: - 認証ヘッダー

    func testInjectsAPIKeyHeaderAndKeepsItOutOfURL() async throws {
        respond(status: 200, json: #"{"user":{"id":1,"login":"alice"}}"#)
        let client = makeClient()

        _ = try await client.currentUser()

        let request = try XCTUnwrap(MockURLProtocol.recordedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Redmine-API-Key"), apiKey)
        // API キーが URL（クエリ含む）に露出していないこと。
        let urlString = try XCTUnwrap(request.url?.absoluteString)
        XCTAssertFalse(urlString.contains(apiKey))
    }

    func testCurrentUserDecodesUser() async throws {
        respond(status: 200, json: #"{"user":{"id":42,"login":"bob","firstname":"Bob","lastname":"Smith","mail":"bob@example.com"}}"#)
        let client = makeClient()

        let user = try await client.currentUser()

        XCTAssertEqual(user.id, 42)
        XCTAssertEqual(user.mail, "bob@example.com")
        XCTAssertEqual(user.displayName, "Bob Smith")
    }

    // MARK: - ページネーション

    func testProjectsPaginationParsesTotalCount() async throws {
        let json = #"""
        {
          "projects": [
            {"id": 1, "identifier": "alpha", "name": "Alpha"},
            {"id": 2, "identifier": "beta", "name": "Beta"}
          ],
          "total_count": 57,
          "offset": 0,
          "limit": 25
        }
        """#
        respond(status: 200, json: json)
        let client = makeClient()

        let page = try await client.projects(page: PageRequest(offset: 0, limit: 25))

        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.totalCount, 57)
        XCTAssertEqual(page.offset, 0)
        XCTAssertEqual(page.limit, 25)
        XCTAssertTrue(page.hasNextPage)
        XCTAssertEqual(page.nextOffset, 25)
    }

    func testPageRequestSendsOffsetAndLimitQuery() async throws {
        respond(status: 200, json: #"{"projects":[],"total_count":0,"offset":50,"limit":100}"#)
        let client = makeClient()

        _ = try await client.projects(page: PageRequest(offset: 50, limit: 100))

        let request = try XCTUnwrap(MockURLProtocol.recordedRequests.first)
        let query = try XCTUnwrap(request.url?.query)
        XCTAssertTrue(query.contains("offset=50"))
        XCTAssertTrue(query.contains("limit=100"))
    }

    func testIssuesFilterMapsToQueryParameters() async throws {
        respond(status: 200, json: #"{"issues":[],"total_count":0,"offset":0,"limit":25}"#)
        let client = makeClient()
        let filter = IssueFilter(statusId: 3, assignedToId: 7, priorityId: 4, projectId: 9)

        _ = try await client.issues(filter: filter, page: PageRequest())

        let query = try XCTUnwrap(MockURLProtocol.recordedRequests.first?.url?.query)
        XCTAssertTrue(query.contains("status_id=3"))
        XCTAssertTrue(query.contains("assigned_to_id=7"))
        XCTAssertTrue(query.contains("priority_id=4"))
        XCTAssertTrue(query.contains("project_id=9"))
    }

    // MARK: - エラー正規化

    func testUnauthorizedMapsTo401() async {
        respond(status: 401, json: "{}")
        let client = makeClient()

        await assertThrows(.unauthorized) { try await client.currentUser() }
    }

    func testForbiddenMapsToUnauthorized() async {
        respond(status: 403, json: "{}")
        let client = makeClient()

        await assertThrows(.unauthorized) { try await client.currentUser() }
    }

    func testNotFoundMapsTo404() async {
        respond(status: 404, json: "{}")
        let client = makeClient()

        await assertThrows(.notFound) { try await client.wikiIndex(projectId: "alpha") }
    }

    func testValidationMapsTo422() async {
        respond(status: 422, json: #"{"errors":["status_id is invalid"]}"#)
        let client = makeClient()

        do {
            _ = try await client.issues(filter: IssueFilter(statusId: 999), page: PageRequest())
            XCTFail("422 で throw されるべき")
        } catch let error as AppError {
            guard case .validation(let message) = error else {
                return XCTFail("validation を期待: \(error)")
            }
            XCTAssertTrue(message.contains("status_id"))
        } catch {
            XCTFail("AppError を期待: \(error)")
        }
    }

    func testServerErrorMapsTo5xx() async {
        respond(status: 503, json: "{}")
        let client = makeClient()

        await assertThrows(.server(503)) { try await client.currentUser() }
    }

    // MARK: - デコード耐性

    func testDecodesIssueWithMissingOptionalFields() async throws {
        // subject 以外の多くのフィールドが欠落していてもデコードできること。
        respond(status: 200, json: #"{"issue":{"id":100,"subject":"Minimal"}}"#)
        let client = makeClient()

        let issue = try await client.issue(id: 100, include: [])

        XCTAssertEqual(issue.id, 100)
        XCTAssertEqual(issue.subject, "Minimal")
        XCTAssertNil(issue.status)
        XCTAssertNil(issue.assignedTo)
        XCTAssertNil(issue.journals)
    }

    func testDecodesWikiPageWithMissingOptionalFields() async throws {
        // Alpha リソースのため text/updated_on/author が欠落しても耐えること。
        respond(status: 200, json: #"{"wiki_page":{"title":"Home"}}"#)
        let client = makeClient()

        let page = try await client.wikiPage(projectId: "alpha", title: "Home")

        XCTAssertEqual(page.title, "Home")
        XCTAssertNil(page.text)
        XCTAssertNil(page.author)
    }

    func testDecodeFailureMapsToDecodingError() async {
        // issue キーが無い不正な JSON → decoding エラー。
        respond(status: 200, json: #"{"unexpected":true}"#)
        let client = makeClient()

        do {
            _ = try await client.issue(id: 1, include: [])
            XCTFail("デコード失敗で throw されるべき")
        } catch let error as AppError {
            guard case .decoding = error else {
                return XCTFail("decoding を期待: \(error)")
            }
        } catch {
            XCTFail("AppError を期待: \(error)")
        }
    }

    // MARK: - 補助

    private func assertThrows(
        _ expected: AppError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("throw されるべき", file: file, line: line)
        } catch let error as AppError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("AppError を期待: \(error)", file: file, line: line)
        }
    }
}
