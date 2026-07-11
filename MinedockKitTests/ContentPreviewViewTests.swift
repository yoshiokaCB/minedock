import SwiftUI
import XCTest
@testable import MinedockKit

/// タスク 2.2: ContentPreviewView のテスト可能なロジックを検証する。
final class ContentPreviewViewTests: XCTestCase {

    func testAppThemeDerivesFromColorScheme() {
        XCTAssertEqual(AppTheme(.light), .light)
        XCTAssertEqual(AppTheme(.dark), .dark)
    }

    func testContentPreviewViewCanBeConstructedWithTextAndFormatOnly() {
        let view = ContentPreviewView(text: "# Title", format: .markdown)

        XCTAssertEqual(Mirror(reflecting: view).displayStyle, .struct)
    }

    func testContentPreviewViewAcceptsInjectedRenderer() {
        let renderer = RecordingContentRenderer()
        let view = ContentPreviewView(text: "h1. Title", format: .textile, renderer: renderer)

        XCTAssertEqual(Mirror(reflecting: view).displayStyle, .struct)
    }
}
