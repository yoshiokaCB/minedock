import XCTest
@testable import MinedockKit

/// タスク 4.1: 編集/プレビュー表示モードと切替アクションの検証（要件 2.1）。
final class EditorPreviewModeTests: XCTestCase {

    // MARK: - Mode

    func testToggleSwitchesEditToPreviewAndBackToEdit() {
        var mode = EditorPreviewMode.edit

        mode.toggle()
        XCTAssertEqual(mode, .preview)

        mode.toggle()
        XCTAssertEqual(mode, .edit)
    }

    // MARK: - Toggle action

    func testToggleActionEqualityUsesIDOnly() {
        let id = UUID(uuidString: "F90B43D3-3443-447D-BB8D-8C30B09D45B5")!
        var firstClosureCalled = false
        var secondClosureCalled = false

        let first = EditorPreviewToggleAction(id: id) {
            firstClosureCalled = true
        }
        let second = EditorPreviewToggleAction(id: id) {
            secondClosureCalled = true
        }

        XCTAssertEqual(first, second)
        XCTAssertFalse(firstClosureCalled, "等値判定で closure を実行しない")
        XCTAssertFalse(secondClosureCalled, "等値判定で closure を実行しない")
    }

    func testToggleActionWithDifferentIDIsNotEqual() {
        let first = EditorPreviewToggleAction(
            id: UUID(uuidString: "33CF790E-2F52-4248-91EE-182819E91156")!,
            toggle: {}
        )
        let second = EditorPreviewToggleAction(
            id: UUID(uuidString: "81DB7D61-A870-4A70-B968-3E940E4B42F3")!,
            toggle: {}
        )

        XCTAssertNotEqual(first, second)
    }
}
