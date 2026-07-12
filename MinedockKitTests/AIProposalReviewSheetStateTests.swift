import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 5.2: 提案レビュー UI の状態分岐の検証。
final class AIProposalReviewSheetStateTests: XCTestCase {
    func testStreamingStateShowsPartialTextAndCancelOnlyDismissAction() {
        let state = AIProposalReviewSheetState(
            phase: .streaming(partial: "途中までの提案"),
            validationMessage: nil
        )

        XCTAssertEqual(state.proposedText, "途中までの提案")
        XCTAssertTrue(state.isStreaming)
        XCTAssertFalse(state.isApplyEnabled)
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isRetryEnabled)
        XCTAssertEqual(
            AIProposalReviewSheetState.dismissAction(for: .streaming(partial: "途中")),
            .cancel
        )
    }

    func testApplyIsEnabledOnlyForCompletedProposal() {
        XCTAssertFalse(
            AIProposalReviewSheetState(phase: .idle, validationMessage: nil).isApplyEnabled
        )
        XCTAssertFalse(
            AIProposalReviewSheetState(
                phase: .streaming(partial: "途中"),
                validationMessage: nil
            ).isApplyEnabled
        )
        XCTAssertTrue(
            AIProposalReviewSheetState(
                phase: .completed(text: "完成した提案"),
                validationMessage: nil
            ).isApplyEnabled
        )
        XCTAssertFalse(
            AIProposalReviewSheetState(
                phase: .failed(.timeout),
                validationMessage: nil
            ).isApplyEnabled
        )
    }

    func testRetryButtonFollowsAIErrorTextRetryability() {
        let retryableCases: [AIError] = [
            .rateLimited,
            .timeout,
            .network("offline"),
            .server("busy"),
        ]
        let nonRetryableCases: [AIError] = [
            .disabled,
            .notConfigured,
            .authenticationFailed,
            .invalidRequest("bad model"),
            .cancelled,
            .unknown("unknown"),
        ]

        for error in retryableCases {
            let state = AIProposalReviewSheetState(phase: .failed(error), validationMessage: nil)

            XCTAssertEqual(state.errorMessage, AIErrorText.message(for: error))
            XCTAssertTrue(state.isRetryEnabled, "\(error) should be retryable")
        }

        for error in nonRetryableCases {
            let state = AIProposalReviewSheetState(phase: .failed(error), validationMessage: nil)

            XCTAssertEqual(state.errorMessage, AIErrorText.message(for: error))
            XCTAssertFalse(state.isRetryEnabled, "\(error) should not be retryable")
        }
    }

    func testNonStreamingDismissUsesDiscardPath() {
        XCTAssertEqual(AIProposalReviewSheetState.dismissAction(for: .idle), .discard)
        XCTAssertEqual(
            AIProposalReviewSheetState.dismissAction(for: .completed(text: "提案")),
            .discard
        )
        XCTAssertEqual(
            AIProposalReviewSheetState.dismissAction(for: .failed(.timeout)),
            .discard
        )
    }

    func testValidationMessageIsCarriedForWarningDisplay() {
        let state = AIProposalReviewSheetState(
            phase: .idle,
            validationMessage: "AI 支援の対象テキストを入力してください。"
        )

        XCTAssertEqual(state.validationMessage, "AI 支援の対象テキストを入力してください。")
    }
}
