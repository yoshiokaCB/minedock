import XCTest
@testable import MinedockKit

/// タスク 1.1: ドメインモデルと共通値オブジェクトの検証。
final class DomainModelTests: XCTestCase {

    // MARK: - ContentFormat

    func testContentFormatHasMarkdownAndTextileCases() {
        // 記法種別は markdown / textile の 2 種を持つ。
        XCTAssertEqual(ContentFormat.allCases.count, 2)
        XCTAssertTrue(ContentFormat.allCases.contains(.markdown))
        XCTAssertTrue(ContentFormat.allCases.contains(.textile))
    }

    // MARK: - RedmineServer

    func testRedmineServerCarriesContentFormat() throws {
        // 記法種別はサーバー単位で保持される（要件 1.6）。
        let url = try XCTUnwrap(URL(string: "https://redmine.example.com"))
        let server = RedmineServer(
            id: ServerID(),
            name: "Example",
            baseURL: url,
            contentFormat: .textile
        )

        XCTAssertEqual(server.name, "Example")
        XCTAssertEqual(server.baseURL, url)
        XCTAssertEqual(server.contentFormat, .textile)
    }

    func testRedmineServerContextDerivesContentFormatFromServer() throws {
        // RedmineServerContext は RedmineServer のメタ + API キーから構築され、
        // contentFormat はサーバー由来である（永続層に API キーを混在させない）。
        let url = try XCTUnwrap(URL(string: "https://redmine.example.com"))
        let server = RedmineServer(
            id: ServerID(),
            name: "Example",
            baseURL: url,
            contentFormat: .markdown
        )
        let context = RedmineServerContext(server: server, apiKey: "secret-key")

        XCTAssertEqual(context.serverId, server.id)
        XCTAssertEqual(context.baseURL, url)
        XCTAssertEqual(context.contentFormat, .markdown)
        XCTAssertEqual(context.apiKey, "secret-key")
    }

    // MARK: - ServerID

    func testServerIDEquatableAndRawValueRoundTrip() {
        let raw = UUID()
        let a = ServerID(rawValue: raw)
        let b = ServerID(rawValue: raw)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.rawValue, raw)
        XCTAssertNotEqual(ServerID(), ServerID())
    }

    // MARK: - Page<T> pagination math

    func testPageHasNextPageWhenMoreItemsRemain() {
        // offset 0, limit 25, total 100 → まだ続きがある。
        let page = Page(items: Array(0..<25), offset: 0, limit: 25, totalCount: 100)
        XCTAssertTrue(page.hasNextPage)
        XCTAssertEqual(page.nextOffset, 25)
    }

    func testPageHasNoNextPageOnLastPage() {
        // offset 75, limit 25, total 100 → 末尾。
        let page = Page(items: Array(75..<100), offset: 75, limit: 25, totalCount: 100)
        XCTAssertFalse(page.hasNextPage)
        XCTAssertNil(page.nextOffset)
    }

    func testPageHasNoNextPageWhenTotalFitsInSinglePage() {
        let page = Page(items: Array(0..<10), offset: 0, limit: 25, totalCount: 10)
        XCTAssertFalse(page.hasNextPage)
        XCTAssertNil(page.nextOffset)
    }

    func testPageNextRequestAdvancesOffset() {
        let page = Page(items: Array(0..<25), offset: 0, limit: 25, totalCount: 100)
        let next = page.nextPageRequest
        XCTAssertEqual(next?.offset, 25)
        XCTAssertEqual(next?.limit, 25)
    }

    // MARK: - PageRequest

    func testPageRequestClampsLimitToMaximum() {
        // Redmine の offset/limit は最大 100。
        let request = PageRequest(offset: 0, limit: 500)
        XCTAssertEqual(request.limit, 100)
    }

    func testPageRequestRejectsNegativeOffset() {
        let request = PageRequest(offset: -10, limit: 25)
        XCTAssertEqual(request.offset, 0)
    }

    // MARK: - IssueFilter

    func testIssueFilterEmptyHasNoCriteria() {
        let filter = IssueFilter()
        XCTAssertNil(filter.statusId)
        XCTAssertNil(filter.assignedToId)
        XCTAssertNil(filter.priorityId)
        XCTAssertNil(filter.projectId)
    }

    // MARK: - Issue editing models

    func testIssueAndJournalCanCarryOptionalUpdatedOn() {
        let updated = Date(timeIntervalSince1970: 1_700_000_000)
        let journal = Journal(
            id: 10,
            author: User(id: 1, name: "Alice"),
            notes: "note",
            createdOn: nil,
            updatedOn: updated
        )
        let issue = Issue(
            id: 20,
            subject: "Subject",
            description: "Body",
            updatedOn: updated,
            journals: [journal]
        )

        XCTAssertEqual(issue.updatedOn, updated)
        XCTAssertEqual(issue.journals.first?.updatedOn, updated)
    }

    func testIssueDraftCarriesCreationFields() {
        let draft = IssueDraft(
            projectIdentifier: "alpha",
            subject: "Bug",
            description: "Detail",
            trackerId: 1,
            priorityId: 2
        )

        XCTAssertEqual(draft.projectIdentifier, "alpha")
        XCTAssertEqual(draft.subject, "Bug")
        XCTAssertEqual(draft.description, "Detail")
        XCTAssertEqual(draft.trackerId, 1)
        XCTAssertEqual(draft.priorityId, 2)
    }

    func testIssueCreationMetadataSelectsDefaultPriority() {
        let metadata = IssueCreationMetadata(
            trackers: [Tracker(id: 1, name: "Bug")],
            priorities: [
                IssuePriority(id: 3, name: "Low"),
                IssuePriority(id: 4, name: "Normal", isDefault: true)
            ]
        )

        XCTAssertEqual(metadata.trackers.first?.name, "Bug")
        XCTAssertEqual(metadata.defaultPriority?.id, 4)
    }
}
