import XCTest
@testable import MinedockKit

final class SearchPanelStateTests: XCTestCase {
    func testPlaceholderReflectsAIAvailability() {
        XCTAssertEqual(SearchPanelState.placeholder(isAIEnabled: true), "自然な言葉でチケットを検索")
        XCTAssertEqual(SearchPanelState.placeholder(isAIEnabled: false), "キーワードでチケットを検索")
    }

    func testLoadedEmptyShowsNoMatchesWithoutDiscardingCriteriaState() {
        let state = SearchPanelState(
            resultsState: .loaded(Page(items: [], offset: 0, limit: 25, totalCount: 0)),
            interpretationPhase: .completed(text: "done")
        )

        XCTAssertTrue(state.showsEmptyState)
        XCTAssertTrue(state.issues.isEmpty)
        XCTAssertFalse(state.isProcessing)
        XCTAssertNil(state.errorMessage)
    }

    func testInterpretationAndSearchLoadingBothShowProcessing() {
        XCTAssertTrue(SearchPanelState(
            resultsState: .idle,
            interpretationPhase: .streaming(partial: "")
        ).isProcessing)
        XCTAssertTrue(SearchPanelState(
            resultsState: .loading,
            interpretationPhase: .idle
        ).isProcessing)
    }

    func testErrorAndPagingBranches() {
        let error = SearchPanelState(
            resultsState: .error(.network("offline")),
            interpretationPhase: .idle
        )
        XCTAssertEqual(error.errorMessage, "offline")

        let page = SearchPanelState(
            resultsState: .loaded(Page(
                items: [Issue(id: 1, subject: "One", description: "")],
                offset: 0,
                limit: 1,
                totalCount: 2
            )),
            interpretationPhase: .idle
        )
        XCTAssertTrue(page.canLoadMore)
        XCTAssertFalse(page.showsEmptyState)
    }

    func testCriteriaChipsCanBeEditedAndRemoved() throws {
        let criteria = IssueSearchCriteria(
            keywords: ["auth"],
            projectId: 9,
            statusScope: .open,
            assignee: .me
        )
        let state = SearchCriteriaEditorState(
            criteria: criteria,
            displayNames: SearchCriteriaDisplayNames()
        )

        XCTAssertEqual(state.chips.map(\.id), [.keywords, .project, .status, .assignee])
        XCTAssertEqual(state.removing(.status, from: criteria).statusScope, .any)
        XCTAssertEqual(
            try XCTUnwrap(state.editing(.keywords, value: "login failure", in: criteria)).keywords,
            ["login", "failure"]
        )
        XCTAssertEqual(
            try XCTUnwrap(state.editing(.status, value: "closed", in: criteria)).statusScope,
            .closed
        )
        XCTAssertNil(state.editing(.project, value: "not-an-id", in: criteria))
    }

    func testCriteriaChipsResolveIDsToDisplayNames() {
        let criteria = IssueSearchCriteria(
            projectId: 12,
            statusScope: .specific(id: 3),
            assignee: .user(id: 7)
        )
        let displayNames = SearchCriteriaDisplayNames(
            projects: [12: "開発基盤"],
            statuses: [3: "進行中"],
            assignees: [7: "山田 太郎"]
        )

        let state = SearchCriteriaEditorState(criteria: criteria, displayNames: displayNames)

        XCTAssertEqual(state.chips.map(\.text), [
            "プロジェクト: 開発基盤",
            "ステータス: 進行中",
            "担当者: 山田 太郎"
        ])
    }

    func testCriteriaChipsFallBackToIDsWhenNamesAreUnresolved() {
        let criteria = IssueSearchCriteria(
            projectId: 12,
            statusScope: .specific(id: 3),
            assignee: .user(id: 7)
        )

        let state = SearchCriteriaEditorState(
            criteria: criteria,
            displayNames: SearchCriteriaDisplayNames()
        )

        XCTAssertEqual(state.chips.map(\.text), [
            "プロジェクト: #12",
            "ステータス: #3",
            "担当者: #7"
        ])
    }

    func testCriteriaChipsKeepNonIDScopeLabels() {
        let displayNames = SearchCriteriaDisplayNames(
            statuses: [1: "未使用"],
            assignees: [1: "未使用"]
        )

        let me = SearchCriteriaEditorState(
            criteria: IssueSearchCriteria(assignee: .me),
            displayNames: displayNames
        )
        XCTAssertEqual(me.chips.map(\.text), ["担当者: 自分"])

        let any = SearchCriteriaEditorState(
            criteria: IssueSearchCriteria(statusScope: .any),
            displayNames: displayNames
        )
        XCTAssertFalse(any.chips.contains { $0.id == .status })

        let open = SearchCriteriaEditorState(
            criteria: IssueSearchCriteria(statusScope: .open),
            displayNames: displayNames
        )
        XCTAssertEqual(open.chips.map(\.text), ["ステータス: 未完了"])

        let closed = SearchCriteriaEditorState(
            criteria: IssueSearchCriteria(statusScope: .closed),
            displayNames: displayNames
        )
        XCTAssertEqual(closed.chips.map(\.text), ["ステータス: 完了"])
    }
}
