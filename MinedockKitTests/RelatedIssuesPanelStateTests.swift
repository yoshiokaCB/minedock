import XCTest
@testable import MinedockKit

final class RelatedIssuesPanelStateTests: XCTestCase {
    func testIdleOffersRunAndProcessingOffersCancelState() {
        XCTAssertTrue(RelatedIssuesPanelState(phase: .idle).showsRunButton)

        for phase in [RelatedIssuesPhase.searchingCandidates, .ranking] {
            let state = RelatedIssuesPanelState(phase: phase)
            XCTAssertTrue(state.isProcessing)
            XCTAssertFalse(state.showsRunButton)
        }
    }

    func testEmptyAndFailureBranches() {
        let empty = RelatedIssuesPanelState(phase: .empty)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertNil(empty.errorMessage)

        let retryable = RelatedIssuesPanelState(
            phase: .failed(message: "offline", isRetryable: true)
        )
        XCTAssertEqual(retryable.errorMessage, "offline")
        XCTAssertTrue(retryable.canRetry)

        let terminal = RelatedIssuesPanelState(
            phase: .failed(message: "unauthorized", isRetryable: false)
        )
        XCTAssertFalse(terminal.canRetry)
    }

    func testLoadedKeepsRankedRows() {
        let candidate = IssueSearchCandidate(
            id: 4,
            title: "Existing",
            excerpt: "Excerpt",
            isClosed: false,
            updatedOn: nil
        )
        let item = RelatedIssueItem(candidate: candidate, score: 91, reason: "Same failure")
        let state = RelatedIssuesPanelState(phase: .loaded([item]))

        XCTAssertEqual(state.items, [item])
        XCTAssertFalse(state.isEmpty)
        XCTAssertFalse(state.showsRunButton)
    }
}
