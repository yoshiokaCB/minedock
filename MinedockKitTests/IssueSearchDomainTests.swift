import Foundation
import XCTest
@testable import MinedockKit

/// ai-search-discovery タスク 1.1: 検索・集約ドメインモデルの検証。
final class IssueSearchDomainTests: XCTestCase {
    func testSearchCriteriaIsEmptyOnlyWhenEveryConditionIsUnspecified() {
        XCTAssertTrue(IssueSearchCriteria().isEmpty)
        XCTAssertFalse(IssueSearchCriteria(keywords: ["認証"]).isEmpty)
        XCTAssertFalse(IssueSearchCriteria(projectId: 7).isEmpty)
        XCTAssertFalse(IssueSearchCriteria(statusScope: .open).isEmpty)
        XCTAssertFalse(IssueSearchCriteria(assignee: .me).isEmpty)
        XCTAssertFalse(IssueSearchCriteria(createdRange: SearchDateRange(from: Date())).isEmpty)
    }

    func testEmptyKeywordsDoNotCountAsSearchCondition() {
        XCTAssertTrue(IssueSearchCriteria(keywords: ["", "  ", "\n"]).isEmpty)
        XCTAssertTrue(IssueSearchCriteria(createdRange: SearchDateRange()).isEmpty)
    }

    func testProjectAggregateIsEmptyWhenTotalCountIsZero() {
        let aggregate = ProjectIssueAggregate(
            projectName: "Alpha",
            totalIssueCount: 0,
            statusDistribution: [],
            recentIssues: [],
            highPriorityOpenIssues: []
        )

        XCTAssertTrue(aggregate.isEmpty)
    }
}
