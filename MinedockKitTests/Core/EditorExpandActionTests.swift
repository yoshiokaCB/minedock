import SwiftUI
import XCTest
@testable import MinedockKit

/// editor-sheet タスク 1.2: 拡大アクションの FocusedValue 連携基盤の検証。
final class EditorExpandActionTests: XCTestCase {

    func testExpandActionEqualityUsesIDOnly() {
        let id = UUID(uuidString: "BE7EAD75-28B1-4E43-BA1D-0E56C6B23AD1")!
        var firstClosureCalled = false
        var secondClosureCalled = false

        let first = EditorExpandAction(id: id) {
            firstClosureCalled = true
        }
        let second = EditorExpandAction(id: id) {
            secondClosureCalled = true
        }

        XCTAssertEqual(first, second)
        XCTAssertFalse(firstClosureCalled, "等値判定で closure を実行しない")
        XCTAssertFalse(secondClosureCalled, "等値判定で closure を実行しない")
    }

    func testExpandActionWithDifferentIDIsNotEqual() {
        let first = EditorExpandAction(
            id: UUID(uuidString: "FA370155-C3E7-4218-8FA9-2864B0084F3E")!,
            expand: {}
        )
        let second = EditorExpandAction(
            id: UUID(uuidString: "AF1AF870-AF30-4E2B-AD0D-0C0677DF9402")!,
            expand: {}
        )

        XCTAssertNotEqual(first, second)
    }

    func testFocusedValuesEditorExpandKeyIsWritable() {
        let id = UUID(uuidString: "0B786963-1029-4D72-87E5-2FC1557C1CA7")!
        let action = EditorExpandAction(id: id, expand: {})
        let keyPath: WritableKeyPath<FocusedValues, EditorExpandAction?> = \.editorExpand

        XCTAssertEqual(keyPath, \.editorExpand)
        _ = EmptyView().focusedValue(keyPath, action)
        _ = EmptyView().focusedValue(keyPath, Optional<EditorExpandAction>.none)
    }
}
