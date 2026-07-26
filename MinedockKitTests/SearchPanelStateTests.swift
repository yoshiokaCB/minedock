import XCTest
@testable import MinedockKit

final class SearchPanelStateTests: XCTestCase {
    func testPlaceholderReflectsInputModeAndAIAvailability() {
        XCTAssertEqual(
            SearchPanelState.placeholder(inputMode: .naturalLanguage, isAIEnabled: true),
            "自然な言葉でチケットを検索"
        )
        XCTAssertEqual(
            SearchPanelState.placeholder(inputMode: .keyword, isAIEnabled: true),
            "キーワードでチケットを検索"
        )
        XCTAssertEqual(
            SearchPanelState.placeholder(inputMode: .naturalLanguage, isAIEnabled: false),
            "キーワードでチケットを検索"
        )
    }

    func testLoadedEmptyShowsNoMatchesWithoutDiscardingCriteriaState() {
        let state = SearchPanelState(
            resultsState: .loaded(Page(items: [], offset: 0, limit: 25, totalCount: 0)),
            runPhase: .idle
        )

        XCTAssertTrue(state.showsEmptyState)
        XCTAssertTrue(state.issues.isEmpty)
        XCTAssertFalse(state.isSearching)
        XCTAssertFalse(state.isReranking)
        XCTAssertNil(state.errorMessage)
    }

    func testRunPhaseDerivesSearchingAndRerankingTruthTable() {
        assertProcessing(
            resultsState: .idle,
            runPhase: .idle,
            isSearching: false,
            isReranking: false
        )
        assertProcessing(
            resultsState: .loading,
            runPhase: .idle,
            isSearching: true,
            isReranking: false
        )
        assertProcessing(
            resultsState: .loaded(emptyPage),
            runPhase: .planning,
            isSearching: true,
            isReranking: false
        )
        assertProcessing(
            resultsState: .loaded(emptyPage),
            runPhase: .fetching,
            isSearching: true,
            isReranking: false
        )
        assertProcessing(
            resultsState: .loaded(emptyPage),
            runPhase: .reranking,
            isSearching: false,
            isReranking: true
        )
    }

    func testCancelActionsRemainExclusiveWhenLoadingAndRerankingOverlap() {
        let state = SearchPanelState(
            resultsState: .loading,
            runPhase: .reranking
        )

        XCTAssertTrue(state.isSearching)
        XCTAssertTrue(state.isReranking)
        XCTAssertTrue(state.showsSearchCancelButton)
        XCTAssertFalse(state.showsRerankCancelButton)
    }

    func testPresentationDataIsDerivedWithoutDuplicateNotices() throws {
        let firstNotice = SearchNotice(
            kind: .queryExpansionUnavailable,
            message: "first"
        )
        let duplicateNotice = SearchNotice(
            kind: .queryExpansionUnavailable,
            message: "duplicate"
        )
        let warningNotice = SearchNotice(
            kind: .partialQueryFailure(count: 1),
            message: "warning"
        )
        let relevance = RankedIssue(id: 42, score: 87, reason: "意図に一致")
        let state = SearchPanelState(
            resultsState: .loaded(Page(
                items: [Issue(id: 42, subject: "Result", description: "")],
                offset: 0,
                limit: 25,
                totalCount: 1
            )),
            runPhase: .reranking,
            executedQueries: ["login failure", "authentication error"],
            notices: [firstNotice, duplicateNotice, warningNotice],
            relevanceByID: [42: relevance]
        )

        XCTAssertEqual(state.executedQueries, ["login failure", "authentication error"])
        XCTAssertEqual(state.notices, [firstNotice, warningNotice])
        XCTAssertEqual(try XCTUnwrap(state.relevance(for: 42)), relevance)
        XCTAssertNil(state.relevance(for: 99))
        XCTAssertFalse(state.showsSearchCancelButton)
        XCTAssertTrue(state.showsRerankCancelButton)
    }

    func testErrorAndPagingBranches() {
        let error = SearchPanelState(
            resultsState: .error(.network("offline")),
            runPhase: .idle
        )
        XCTAssertEqual(error.errorMessage, "offline")
        XCTAssertTrue(error.canRetry)

        let page = SearchPanelState(
            resultsState: .loaded(Page(
                items: [Issue(id: 1, subject: "One", description: "")],
                offset: 0,
                limit: 1,
                totalCount: 2
            )),
            runPhase: .idle
        )
        XCTAssertTrue(page.canLoadMore)
        XCTAssertFalse(page.showsEmptyState)
        XCTAssertFalse(page.canRetry)
    }

    private var emptyPage: Page<Issue> {
        Page(items: [], offset: 0, limit: 25, totalCount: 0)
    }

    private func assertProcessing(
        resultsState: LoadState<Page<Issue>>,
        runPhase: SearchRunPhase,
        isSearching: Bool,
        isReranking: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let state = SearchPanelState(resultsState: resultsState, runPhase: runPhase)
        XCTAssertEqual(state.isSearching, isSearching, file: file, line: line)
        XCTAssertEqual(state.isReranking, isReranking, file: file, line: line)
        XCTAssertEqual(state.showsSearchCancelButton, isSearching, file: file, line: line)
        XCTAssertEqual(
            state.showsRerankCancelButton,
            isReranking && !isSearching,
            file: file,
            line: line
        )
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
