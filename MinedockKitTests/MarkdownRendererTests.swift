import XCTest
import SwiftUI
@testable import MinedockKit

/// タスク 4.1: MarkdownRenderer の検証（要件 3.2, 4.1, 5.3）。
final class MarkdownRendererTests: XCTestCase {

    private let renderer = MarkdownRenderer()

    // MARK: - 経路

    func testMarkdownInputProducesAttributed() {
        let result = renderer.render("Hello", format: .markdown, theme: .light)
        guard case .attributed = result else {
            return XCTFail("markdown は .attributed を返すべき")
        }
    }

    // MARK: - パース

    func testBoldMarkdownIsParsed() {
        guard case let .attributed(attr) = renderer.render("**bold**", format: .markdown, theme: .light) else {
            return XCTFail("expected .attributed")
        }
        // 文字列内容から強調マーカーが除去されている（パースされた証拠）。
        XCTAssertEqual(String(attr.characters), "bold")
        // intent ランによる強調属性が存在する。
        let hasBold = attr.runs.contains { run in
            run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        }
        XCTAssertTrue(hasBold, "強調インテントが付与されるべき")
    }

    func testHeadingMarkdownIsParsed() {
        guard case let .attributed(attr) = renderer.render("# Title", format: .markdown, theme: .light) else {
            return XCTFail("expected .attributed")
        }
        XCTAssertEqual(String(attr.characters), "Title")
        let hasHeading = attr.runs.contains { $0.presentationIntent != nil }
        XCTAssertTrue(hasHeading, "見出しのブロックインテントが付与されるべき")
    }

    func testListMarkdownIsParsed() {
        guard case let .attributed(attr) = renderer.render("- a\n- b", format: .markdown, theme: .light) else {
            return XCTFail("expected .attributed")
        }
        let text = String(attr.characters)
        XCTAssertTrue(text.contains("a"))
        XCTAssertTrue(text.contains("b"))
        XCTAssertFalse(text.contains("- a"), "リストマーカーは消費されるべき")
    }

    // MARK: - テーマ

    func testLightAndDarkProduceDifferentForegroundColor() {
        guard case let .attributed(light) = renderer.render("text", format: .markdown, theme: .light),
              case let .attributed(dark) = renderer.render("text", format: .markdown, theme: .dark) else {
            return XCTFail("expected .attributed")
        }
        XCTAssertNotEqual(light.foregroundColor, dark.foregroundColor, "テーマで前景色が変わるべき")
        XCTAssertNotEqual(MarkdownRenderer.primaryColor(for: .light), MarkdownRenderer.primaryColor(for: .dark))
    }

    func testThemeColorIsApplied() {
        guard case let .attributed(attr) = renderer.render("text", format: .markdown, theme: .dark) else {
            return XCTFail("expected .attributed")
        }
        XCTAssertEqual(attr.foregroundColor, MarkdownRenderer.primaryColor(for: .dark))
    }

    // MARK: - フォールバック

    func testMalformedMarkdownDoesNotCrashAndReturnsAttributed() {
        let nasty = "**unterminated [bad](http:// `code"
        let result = renderer.render(nasty, format: .markdown, theme: .light)
        guard case let .attributed(attr) = result else {
            return XCTFail("expected .attributed")
        }
        XCTAssertFalse(String(attr.characters).isEmpty)
    }

    func testEmptyInputDoesNotCrash() {
        let result = renderer.render("", format: .markdown, theme: .light)
        guard case .attributed = result else {
            return XCTFail("expected .attributed")
        }
    }

    func testNonMarkdownFormatFallsBackToPlainAttributed() {
        // textile が誤って渡された場合もプレーン整形でクラッシュしない。
        guard case let .attributed(attr) = renderer.render("*x*", format: .textile, theme: .light) else {
            return XCTFail("expected .attributed")
        }
        XCTAssertEqual(String(attr.characters), "*x*", "プレーン整形では記法は解釈されない")
    }
}
