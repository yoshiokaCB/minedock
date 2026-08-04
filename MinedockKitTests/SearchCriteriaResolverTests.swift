import XCTest
@testable import MinedockKit

final class SearchCriteriaResolverTests: XCTestCase {
    private let projects = [
        Project(id: 1, identifier: "api", name: "API"),
        Project(id: 2, identifier: "backend", name: "Backend API")
    ]
    private let metadata = IssueFilterMetadata(
        statuses: [IssueStatus(id: 3, name: "New"), IssueStatus(id: 4, name: "New Review")],
        assignees: [User(id: 5, name: "Alice Smith"), User(id: 6, name: "Alice")]
    )

    func testExactMatchWinsBeforePartialMatchCaseInsensitively() {
        let interpretation = SearchInterpretation(
            keywords: ["auth"], projectNameHint: "api", statusHint: .named("NEW"),
            assigneeHint: .named("ALICE"), createdRange: nil, updatedRange: nil
        )

        let result = SearchCriteriaResolver.resolve(
            interpretation, projects: projects, metadata: metadata
        )

        XCTAssertEqual(result.criteria.projectId, 1)
        XCTAssertEqual(result.criteria.statusScope, .specific(id: 3))
        XCTAssertEqual(result.criteria.assignee, .user(id: 6))
        XCTAssertTrue(result.unresolvedHints.isEmpty)
    }

    func testPartialMatchIsUsedWhenNoExactMatchExists() {
        let interpretation = SearchInterpretation(
            keywords: [], projectNameHint: "backend", statusHint: .named("review"),
            assigneeHint: .named("smith"), createdRange: nil, updatedRange: nil
        )

        let result = SearchCriteriaResolver.resolve(
            interpretation, projects: projects, metadata: metadata
        )

        XCTAssertEqual(result.criteria.projectId, 2)
        XCTAssertEqual(result.criteria.statusScope, .specific(id: 4))
        XCTAssertEqual(result.criteria.assignee, .user(id: 5))
    }

    func testUnresolvedHintsAreSeparatedAndNotApplied() {
        let interpretation = SearchInterpretation(
            keywords: ["x"], projectNameHint: "missing project", statusHint: .named("missing status"),
            assigneeHint: .named("missing user"), createdRange: nil, updatedRange: nil
        )

        let result = SearchCriteriaResolver.resolve(
            interpretation, projects: projects, metadata: metadata
        )

        XCTAssertNil(result.criteria.projectId)
        XCTAssertEqual(result.criteria.statusScope, .any)
        XCTAssertNil(result.criteria.assignee)
        XCTAssertEqual(result.unresolvedHints, ["missing project", "missing status", "missing user"])
    }

    func testMeDesignationNeedsNoUserResolution() {
        let interpretation = SearchInterpretation(
            keywords: [], projectNameHint: nil, statusHint: .open,
            assigneeHint: .me, createdRange: nil, updatedRange: nil
        )

        let result = SearchCriteriaResolver.resolve(
            interpretation, projects: [], metadata: IssueFilterMetadata()
        )

        XCTAssertEqual(result.criteria.assignee, .me)
        XCTAssertTrue(result.unresolvedHints.isEmpty)
    }
}

