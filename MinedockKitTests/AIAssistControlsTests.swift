import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 5.2: AI 支援共通部品の表示ゲートと既定アクションの検証。
final class AIAssistControlsTests: XCTestCase {
    func testVisibilityGateHidesEverythingWhenAIIsDisabled() {
        let state = AIAssistControlsState.make(isAIEnabled: false, isProcessing: true)

        XCTAssertFalse(state.isVisible)
        XCTAssertFalse(state.showsProcessingIndicator)
    }

    func testVisibilityGateShowsMenuAndProcessingIndicatorWhenEnabled() {
        XCTAssertEqual(
            AIAssistControlsState.make(isAIEnabled: true, isProcessing: false),
            AIAssistControlsState(isVisible: true, showsProcessingIndicator: false)
        )
        XCTAssertEqual(
            AIAssistControlsState.make(isAIEnabled: true, isProcessing: true),
            AIAssistControlsState(isVisible: true, showsProcessingIndicator: true)
        )
    }

    func testDefaultProposalActionsMapToExpectedSessionActions() {
        let actions = AIAssistActionItem.defaultProposalActions

        XCTAssertEqual(actions.map(\.title), [
            "校正",
            "丁寧に書き換え",
            "簡潔に書き換え",
            "言い換え",
        ])
        XCTAssertEqual(actions.map(\.action), [
            .proofread,
            .rewrite(.polite),
            .rewrite(.concise),
            .paraphrase,
        ])
        XCTAssertEqual(actions.map(\.accessibilityIdentifier), [
            "aiAssistProofreadAction",
            "aiAssistRewritePoliteAction",
            "aiAssistRewriteConciseAction",
            "aiAssistParaphraseAction",
        ])
    }
}
