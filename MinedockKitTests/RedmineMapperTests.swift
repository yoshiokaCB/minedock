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
            journals: [
                JournalDTO(id: 1, user: RedmineNamedReferenceDTO(id: 7, name: "Alice"),
                           notes: "comment", createdOn: "2024-02-01T10:00:00Z")
            ]
        )

        let issue = RedmineMapper.issue(from: dto)

        XCTAssertEqual(issue.id, 100)
        XCTAssertEqual(issue.subject, "Bug")
        XCTAssertEqual(issue.status?.name, "In Progress")
        XCTAssertEqual(issue.assignedTo?.name, "Alice")
        XCTAssertEqual(issue.priorityName, "High")
        XCTAssertNotNil(issue.dueDate)
        XCTAssertEqual(issue.journals.count, 1)
        XCTAssertEqual(issue.journals.first?.notes, "comment")
        XCTAssertNotNil(issue.journals.first?.createdOn)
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
        XCTAssertTrue(issue.journals.isEmpty)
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
}
