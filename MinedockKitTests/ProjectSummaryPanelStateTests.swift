import XCTest
@testable import MinedockKit

final class ProjectSummaryPanelStateTests: XCTestCase {
    func testStreamingShowsPartialTextAndProcessing() {
        let state = ProjectSummaryPanelState(
            phase: .streaming(partial: "途中"),
            aggregateState: .loaded(aggregate),
            validationMessage: nil
        )

        XCTAssertEqual(state.resultText, "途中")
        XCTAssertTrue(state.isStreaming)
        XCTAssertTrue(state.isProcessing)
        XCTAssertFalse(state.isCompleted)
    }

    func testCompletedIsMarkedForMarkdownDisplay() {
        let state = ProjectSummaryPanelState(
            phase: .completed(text: "# 完了"),
            aggregateState: .loaded(aggregate),
            validationMessage: nil
        )

        XCTAssertEqual(state.resultText, "# 完了")
        XCTAssertTrue(state.isCompleted)
        XCTAssertFalse(state.isStreaming)
        XCTAssertFalse(state.isProcessing)
    }

    func testAIAndAggregateErrorsExposeRetryability() {
        let aiError = ProjectSummaryPanelState(
            phase: .failed(.rateLimited),
            aggregateState: .loaded(aggregate),
            validationMessage: nil
        )
        XCTAssertEqual(aiError.errorMessage, AIErrorText.message(for: .rateLimited))
        XCTAssertTrue(aiError.canRetry)

        let aggregateError = ProjectSummaryPanelState(
            phase: .idle,
            aggregateState: .error(.unauthorized),
            validationMessage: nil
        )
        XCTAssertEqual(aggregateError.errorMessage, "Redmine の認証に失敗しました。")
        XCTAssertFalse(aggregateError.canRetry)
    }

    func testValidationMessageSuppressesInitialRun() {
        let state = ProjectSummaryPanelState(
            phase: .idle,
            aggregateState: .loaded(aggregate),
            validationMessage: "対象がありません"
        )

        XCTAssertEqual(state.validationMessage, "対象がありません")
        XCTAssertFalse(state.showsInitialRunButton)
    }

    private var aggregate: ProjectIssueAggregate {
        ProjectIssueAggregate(
            projectName: "Alpha",
            totalIssueCount: 1,
            statusDistribution: [StatusCount(statusName: "New", count: 1)],
            recentIssues: [],
            highPriorityOpenIssues: []
        )
    }
}
