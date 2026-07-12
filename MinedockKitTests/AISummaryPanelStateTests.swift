import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 6.2: 要約パネルの状態分岐と範囲マッピングの検証。
final class AISummaryPanelStateTests: XCTestCase {
    func testIdleStateHasNoResultErrorOrClear() {
        let state = AISummaryPanelState(phase: .idle, validationMessage: nil)

        XCTAssertEqual(state.resultText, "")
        XCTAssertFalse(state.isStreaming)
        XCTAssertFalse(state.showsResult)
        XCTAssertFalse(state.canClear)
        XCTAssertFalse(state.isRunDisabled)
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isRetryEnabled)
    }

    func testStreamingShowsPartialTextAndDisablesRunWithoutClear() {
        let state = AISummaryPanelState(
            phase: .streaming(partial: "生成途中の要約"),
            validationMessage: nil
        )

        XCTAssertEqual(state.resultText, "生成途中の要約")
        XCTAssertTrue(state.isStreaming)
        XCTAssertTrue(state.showsResult)
        XCTAssertTrue(state.isRunDisabled)
        // 受信中は中断のみ提示し、閉じる（clear）は出さない。
        XCTAssertFalse(state.canClear)
        XCTAssertNil(state.errorMessage)
    }

    func testCompletedShowsResultAndAllowsClear() {
        let state = AISummaryPanelState(
            phase: .completed(text: "完成した要約"),
            validationMessage: nil
        )

        XCTAssertEqual(state.resultText, "完成した要約")
        XCTAssertFalse(state.isStreaming)
        XCTAssertTrue(state.showsResult)
        XCTAssertTrue(state.canClear)
        XCTAssertFalse(state.isRunDisabled)
        XCTAssertNil(state.errorMessage)
    }

    func testStreamingWithEmptyPartialHidesResult() {
        let state = AISummaryPanelState(phase: .streaming(partial: ""), validationMessage: nil)

        XCTAssertFalse(state.showsResult)
        XCTAssertTrue(state.isStreaming)
    }

    func testFailedShowsClassifiedErrorAndClearAndRetryability() {
        let retryableCases: [AIError] = [.rateLimited, .timeout, .network("offline"), .server("busy")]
        let nonRetryableCases: [AIError] = [
            .disabled,
            .notConfigured,
            .authenticationFailed,
            .invalidRequest("bad model"),
            .cancelled,
            .unknown("unknown"),
        ]

        for error in retryableCases {
            let state = AISummaryPanelState(phase: .failed(error), validationMessage: nil)
            XCTAssertEqual(state.errorMessage, AIErrorText.message(for: error))
            XCTAssertTrue(state.isRetryEnabled, "\(error) should be retryable")
            XCTAssertTrue(state.canClear)
            XCTAssertFalse(state.showsResult)
        }

        for error in nonRetryableCases {
            let state = AISummaryPanelState(phase: .failed(error), validationMessage: nil)
            XCTAssertEqual(state.errorMessage, AIErrorText.message(for: error))
            XCTAssertFalse(state.isRetryEnabled, "\(error) should not be retryable")
            XCTAssertTrue(state.canClear)
        }
    }

    func testValidationMessageIsCarriedForWarningDisplay() {
        let state = AISummaryPanelState(
            phase: .idle,
            validationMessage: "要約対象がありません。"
        )

        XCTAssertEqual(state.validationMessage, "要約対象がありません。")
    }

    // MARK: - 範囲マッピング

    func testRangeOptionMapsToUpdateRange() {
        let viewedAt = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(
            SummaryRangeOption.sinceLastViewed.updateRange(previousViewedAt: viewedAt),
            .sinceLastViewed(viewedAt)
        )
        XCTAssertEqual(
            SummaryRangeOption.sinceLastViewed.updateRange(previousViewedAt: nil),
            .sinceLastViewed(nil)
        )
        XCTAssertEqual(SummaryRangeOption.last5.updateRange(previousViewedAt: viewedAt), .lastJournals(5))
        XCTAssertEqual(SummaryRangeOption.last10.updateRange(previousViewedAt: nil), .lastJournals(10))
        XCTAssertEqual(SummaryRangeOption.all.updateRange(previousViewedAt: viewedAt), .all)
    }

    func testAllRangeOptionsAreSelectable() {
        XCTAssertEqual(SummaryRangeOption.allCases.count, 4)
        // Picker タグの一意性（id）を保証する。
        let ids = Set(SummaryRangeOption.allCases.map(\.id))
        XCTAssertEqual(ids.count, SummaryRangeOption.allCases.count)
    }
}
