import XCTest
@testable import MinedockKit

/// タスク 3.2: RedmineMapper（DTO→ドメイン変換・欠落耐性・フィルタメタデータ）の検証。
final class RedmineMapperTests: XCTestCase {

    // MARK: - プロジェクト

    func testProjectMapping() {
        let dto = ProjectDTO(
            id: 5,
            identifier: "alpha",
            name: "Alpha",
            parent: RedmineNamedReferenceDTO(id: 1, name: "Root")
        )

        let project = RedmineMapper.project(from: dto)

        XCTAssertEqual(project.id, 5)
        XCTAssertEqual(project.identifier, "alpha")
        XCTAssertEqual(project.name, "Alpha")
        XCTAssertEqual(project.parentId, 1)
    }

    func testProjectMappingToleratesMissingFields() {
        // name/identifier 欠落でも id からフォールバックし例外を出さない。
        let dto = ProjectDTO(id: 9, identifier: nil, name: nil, parent: nil)

        let project = RedmineMapper.project(from: dto)

        XCTAssertEqual(project.identifier, "9")
        XCTAssertEqual(project.name, "9")
        XCTAssertNil(project.parentId)
    }

    // MARK: - チケット

    func testIssueMappingFull() {
        let dto = IssueDTO(
            id: 100,
            subject: "Bug",
            description: "Detail",
            status: RedmineNamedReferenceDTO(id: 2, name: "In Progress"),
            assignedTo: RedmineNamedReferenceDTO(id: 7, name: "Alice"),
            priority: RedmineNamedReferenceDTO(id: 4, name: "High"),
            dueDate: "2024-03-01",
            updatedOn: "2024-02-02T10:00:00Z",
            journals: [
                JournalDTO(id: 1, user: RedmineNamedReferenceDTO(id: 7, name: "Alice"),
                           notes: "comment", createdOn: "2024-02-01T10:00:00Z",
                           updatedOn: "2024-02-01T11:00:00Z")
            ]
        )

        let issue = RedmineMapper.issue(from: dto)

        XCTAssertEqual(issue.id, 100)
        XCTAssertEqual(issue.subject, "Bug")
        XCTAssertEqual(issue.status?.name, "In Progress")
        XCTAssertEqual(issue.assignedTo?.name, "Alice")
        XCTAssertEqual(issue.priorityName, "High")
        XCTAssertNotNil(issue.dueDate)
        XCTAssertNotNil(issue.updatedOn)
        XCTAssertEqual(issue.journals.count, 1)
        XCTAssertEqual(issue.journals.first?.notes, "comment")
        XCTAssertNotNil(issue.journals.first?.createdOn)
        XCTAssertNotNil(issue.journals.first?.updatedOn)
    }

    func testIssueMappingToleratesMissingFields() {
        let dto = IssueDTO(
            id: 1, subject: nil, description: nil, status: nil,
            assignedTo: nil, priority: nil, dueDate: nil, journals: nil
        )

        let issue = RedmineMapper.issue(from: dto)

        XCTAssertEqual(issue.id, 1)
        XCTAssertEqual(issue.subject, "")
        XCTAssertEqual(issue.description, "")
        XCTAssertNil(issue.status)
        XCTAssertNil(issue.assignedTo)
        XCTAssertNil(issue.priorityName)
        XCTAssertNil(issue.dueDate)
        XCTAssertNil(issue.updatedOn)
        XCTAssertTrue(issue.journals.isEmpty)
    }

    func testCreationMetadataMappingToleratesMissingNames() {
        let metadata = RedmineMapper.creationMetadata(
            trackers: [TrackerDTO(id: 1, name: nil)],
            priorities: [
                IssuePriorityDTO(id: 2, name: "Normal", isDefault: true),
                IssuePriorityDTO(id: 3, name: nil, isDefault: nil)
            ]
        )

        XCTAssertEqual(metadata.trackers, [Tracker(id: 1, name: "")])
        XCTAssertEqual(metadata.priorities[0], IssuePriority(id: 2, name: "Normal", isDefault: true))
        XCTAssertEqual(metadata.priorities[1], IssuePriority(id: 3, name: "", isDefault: false))
    }

    // MARK: - リクエスト DTO

    func testIssueUpdateRequestOmitsNilFields() throws {
        let request = IssueUpdateRequestDTO(description: "updated")
        let object = try encodeJSONObject(request)
        let issue = try XCTUnwrap(object["issue"] as? [String: Any])

        XCTAssertEqual(issue["description"] as? String, "updated")
        XCTAssertNil(issue["notes"])
    }

    func testJournalUpdateRequestEncodesNotes() throws {
        let request = JournalUpdateRequestDTO(notes: "fixed typo")
        let object = try encodeJSONObject(request)
        let journal = try XCTUnwrap(object["journal"] as? [String: Any])

        XCTAssertEqual(journal["notes"] as? String, "fixed typo")
    }

    func testIssueCreateRequestUsesRedmineKeysAndOmitsNilFields() throws {
        let request = IssueCreateRequestDTO(
            projectIdentifier: "alpha",
            subject: "New issue",
            description: nil,
            trackerId: 1,
            priorityId: nil
        )
        let object = try encodeJSONObject(request)
        let issue = try XCTUnwrap(object["issue"] as? [String: Any])

        XCTAssertEqual(issue["project_id"] as? String, "alpha")
        XCTAssertEqual(issue["subject"] as? String, "New issue")
        XCTAssertEqual(issue["tracker_id"] as? Int, 1)
        XCTAssertNil(issue["description"])
        XCTAssertNil(issue["priority_id"])
    }

    // MARK: - Wiki

    func testWikiPageMapping() {
        let dto = WikiPageDTO(
            title: "Home",
            text: "# Welcome",
            updatedOn: "2024-01-02T03:04:05Z",
            author: RedmineNamedReferenceDTO(id: 1, name: "Alice")
        )

        let page = RedmineMapper.wikiPage(from: dto)

        XCTAssertEqual(page.title, "Home")
        XCTAssertEqual(page.text, "# Welcome")
        XCTAssertEqual(page.author, "Alice")
        XCTAssertNotNil(page.updatedOn)
    }

    func testWikiPageMappingToleratesMissingFields() {
        let dto = WikiPageDTO(title: "Home", text: nil, updatedOn: nil, author: nil)

        let page = RedmineMapper.wikiPage(from: dto)

        XCTAssertEqual(page.title, "Home")
        XCTAssertEqual(page.text, "")
        XCTAssertNil(page.updatedOn)
        XCTAssertNil(page.author)
    }

    // MARK: - フィルタメタデータ

    func testFilterMetadataBuildsStatusesAndDedupedAssignees() {
        let statuses = [
            IssueStatusDTO(id: 1, name: "New", isClosed: false),
            IssueStatusDTO(id: 5, name: "Closed", isClosed: true)
        ]
        let memberships = [
            MembershipDTO(id: 1, user: RedmineNamedReferenceDTO(id: 7, name: "Alice")),
            MembershipDTO(id: 2, user: RedmineNamedReferenceDTO(id: 8, name: "Bob")),
            // 重複ユーザー（同一 id）は排除される。
            MembershipDTO(id: 3, user: RedmineNamedReferenceDTO(id: 7, name: "Alice")),
            // ユーザー無し（グループ等）は無視される。
            MembershipDTO(id: 4, user: nil)
        ]

        let metadata = RedmineMapper.filterMetadata(
            statuses: statuses,
            memberships: memberships,
            priorities: ["Low", "High"]
        )

        XCTAssertEqual(metadata.statuses.map(\.name), ["New", "Closed"])
        XCTAssertTrue(metadata.statuses[1].isClosed)
        XCTAssertEqual(metadata.assignees.map(\.id), [7, 8])
        XCTAssertEqual(metadata.priorities, ["Low", "High"])
    }

    private func encodeJSONObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
