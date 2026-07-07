import SwiftUI
import XCTest
@testable import MinedockKit

/// Card とカード面スタイルの共有契約を検証する。
final class CardTests: XCTestCase {

    func testCardStoresViewBuilderContent() {
        let card = Card {
            Text("説明")
        }

        XCTAssertEqual(String(describing: type(of: card.content)), "Text")
    }

    func testCardStyleModifierUsesDesignTokens() {
        let style = CardSurfaceStyle()

        XCTAssertEqual(style.padding, DesignTokens.Spacing.xl)
        XCTAssertEqual(style.cornerRadius, DesignTokens.Radius.large)
    }

    @MainActor
    func testCardStyleExtensionIsAvailableOnViews() {
        let styled = Text("説明").cardStyle()

        XCTAssertFalse(String(describing: type(of: styled)).isEmpty)
    }
}
