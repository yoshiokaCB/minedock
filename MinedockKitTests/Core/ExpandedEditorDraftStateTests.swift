import XCTest
@testable import MinedockKit

/// editor-sheet タスク 1.1: 拡大編集シートのワーキングコピー判定の検証。
final class ExpandedEditorDraftStateTests: XCTestCase {

    func testSameTextHasNoUnappliedChangesAndNoCommitValue() {
        let state = ExpandedEditorDraftState(
            originalText: "元の本文",
            workingText: "元の本文"
        )

        XCTAssertFalse(state.hasUnappliedChanges)
        XCTAssertNil(state.commitValue)
    }

    func testDifferentTextHasUnappliedChangesAndCommitValueIsWorkingText() {
        let state = ExpandedEditorDraftState(
            originalText: "元の本文",
            workingText: "更新後の本文"
        )

        XCTAssertTrue(state.hasUnappliedChanges)
        XCTAssertEqual(state.commitValue, "更新後の本文")
    }

    func testReturningToOriginalTextClearsUnappliedChanges() {
        var state = ExpandedEditorDraftState(
            originalText: "元の本文",
            workingText: "更新後の本文"
        )

        state.workingText = "元の本文"

        XCTAssertFalse(state.hasUnappliedChanges)
        XCTAssertNil(state.commitValue)
    }

    func testClearingTextIsCommittedAsEmptyString() {
        let state = ExpandedEditorDraftState(
            originalText: "元の本文",
            workingText: ""
        )

        XCTAssertTrue(state.hasUnappliedChanges)
        XCTAssertEqual(state.commitValue, "")
    }

    func testWhitespaceDifferenceIsTreatedAsUnappliedChange() {
        let state = ExpandedEditorDraftState(
            originalText: "本文",
            workingText: "本文 "
        )

        XCTAssertTrue(state.hasUnappliedChanges)
        XCTAssertEqual(state.commitValue, "本文 ")
    }
}
