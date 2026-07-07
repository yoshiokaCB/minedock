import SwiftUI
import XCTest
@testable import MinedockKit

/// 編集フィールド・メッセージ・処理中表示の共有スタイル契約を検証する。
final class SharedStylesTests: XCTestCase {

    func testEditorFieldStyleModifierUsesDesignTokens() {
        let style = EditorFieldStyleModifier()

        XCTAssertEqual(style.padding, DesignTokens.Spacing.md)
        XCTAssertEqual(style.cornerRadius, DesignTokens.Radius.medium)
    }

    @MainActor
    func testEditorFieldStyleExtensionIsAvailableOnViews() {
        let styled = Text("本文").editorFieldStyle()

        XCTAssertFalse(String(describing: type(of: styled)).isEmpty)
    }

    func testMessageRowStoresProvidedTextForAllSeverities() {
        let cases: [(MessageRow.Severity, String)] = [
            (.error, "exclamationmark.triangle.fill"),
            (.warning, "exclamationmark.triangle"),
            (.info, "info.circle"),
        ]

        for (severity, systemImage) in cases {
            let text = "  raw message \(systemImage)  "
            let row = MessageRow(text, severity: severity)

            XCTAssertEqual(row.text, text)
            XCTAssertEqual(row.severity, severity)
            XCTAssertEqual(row.severity.systemImage, systemImage)
        }
    }

    @MainActor
    func testSavingIndicatorBuildsAsAView() {
        let indicator = SavingIndicator()

        XCTAssertFalse(String(describing: type(of: indicator.body)).isEmpty)
    }

    @MainActor
    func testLoadingRowStoresTextAndBuildsAsAView() {
        let row = LoadingRow("読み込み中")

        XCTAssertEqual(row.text, "読み込み中")
        XCTAssertFalse(String(describing: type(of: row.body)).isEmpty)
    }
}
