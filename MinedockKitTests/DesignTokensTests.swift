import XCTest
@testable import MinedockKit

/// DesignTokens の Web パレット契約を検証する。
final class DesignTokensTests: XCTestCase {

    func testWebPaletteDiffersBetweenLightAndDark() {
        XCTAssertNotEqual(DesignTokens.webPalette(for: .light), DesignTokens.webPalette(for: .dark))
    }

    func testWebPaletteHexValuesAreNonEmpty() {
        let palettes = [
            DesignTokens.webPalette(for: .light),
            DesignTokens.webPalette(for: .dark),
        ]

        for palette in palettes {
            XCTAssertFalse(palette.text.isEmpty)
            XCTAssertFalse(palette.heading.isEmpty)
            XCTAssertFalse(palette.link.isEmpty)
        }
    }

    func testWebPaletteBackgroundIsTransparent() {
        XCTAssertEqual(DesignTokens.webPalette(for: .light).background, "transparent")
        XCTAssertEqual(DesignTokens.webPalette(for: .dark).background, "transparent")
    }
}
