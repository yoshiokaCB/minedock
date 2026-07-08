import XCTest
@testable import MinedockKit

/// タスク 4.2: TextileRenderer の検証（要件 3.2, 4.1, 4.2, 5.3）。
final class TextileRendererTests: XCTestCase {

    private let renderer = TextileRenderer()

    private func html(_ raw: String, theme: AppTheme = .light) -> String {
        guard case let .html(html) = renderer.render(raw, format: .textile, theme: theme) else {
            XCTFail("textile は .html を返すべき")
            return ""
        }
        return html
    }

    // MARK: - 経路

    func testTextileInputProducesHTML() {
        guard case .html = renderer.render("hello", format: .textile, theme: .light) else {
            return XCTFail("textile は .html を返すべき")
        }
    }

    // MARK: - テーマ CSS

    func testLightAndDarkProduceDifferentCSS() {
        let light = html("text", theme: .light)
        let dark = html("text", theme: .dark)
        XCTAssertNotEqual(light, dark)
        XCTAssertNotEqual(TextileRenderer.css(for: .light), TextileRenderer.css(for: .dark))
        XCTAssertTrue(light.contains("#ffffff"), "ライトは明るい背景を持つべき")
        XCTAssertTrue(dark.contains("#1e1e1e"), "ダークは暗い背景を持つべき")
    }

    func testCSSInjectsTokenPaletteAndTransparentBackground() {
        for theme in AppTheme.allCases {
            let palette = DesignTokens.webPalette(for: theme)
            let css = TextileRenderer.css(for: theme)

            XCTAssertTrue(css.contains("color: \(palette.text)"), "本文色は WebPalette 由来であるべき")
            XCTAssertTrue(css.contains("color: \(palette.heading)"), "見出し色は WebPalette 由来であるべき")
            XCTAssertTrue(css.contains("color: \(palette.link)"), "リンク色は WebPalette 由来であるべき")
            XCTAssertTrue(css.contains("background-color: transparent"), "本文背景は透過であるべき")
        }

        XCTAssertNotEqual(TextileRenderer.css(for: .light), TextileRenderer.css(for: .dark))
    }

    // MARK: - CSP / セキュリティ

    func testHTMLContainsContentSecurityPolicyMeta() {
        let out = html("text")
        XCTAssertTrue(out.contains("http-equiv=\"Content-Security-Policy\""))
        XCTAssertTrue(out.contains("default-src 'none'"), "外部リソースを既定で禁止すべき")
    }

    func testScriptInjectionIsEscaped() {
        let out = html("<script>alert('x')</script>")
        XCTAssertFalse(out.contains("<script>alert"), "生スクリプトは注入されてはならない")
        XCTAssertTrue(out.contains("&lt;script&gt;"), "スクリプトタグはエスケープされるべき")
    }

    func testPlainAngleBracketsAreEscaped() {
        let out = html("a < b > c")
        XCTAssertTrue(out.contains("a &lt; b &gt; c"))
    }

    // MARK: - リンク

    func testTextileLinkProducesAnchor() {
        let out = html("\"Example\":https://example.com")
        XCTAssertTrue(out.contains("<a href=\"https://example.com\">Example</a>"), "Textile リンクは <a href> になるべき: \(out)")
    }

    func testLinkWithJavascriptSchemeIsNotProducedAsAnchor() {
        // http/https/mailto のみ許可。javascript: スキームはアンカー化しない。
        let out = html("\"x\":javascript:alert(1)")
        XCTAssertFalse(out.contains("<a href=\"javascript:"), "危険なスキームはアンカー化しない")
    }

    // MARK: - ブロック変換

    func testHeadingConversion() {
        let out = html("h1. Title")
        XCTAssertTrue(out.contains("<h1>Title</h1>"))
    }

    func testEmphasisConversion() {
        let out = html("this is *bold* and _italic_")
        XCTAssertTrue(out.contains("<strong>bold</strong>"))
        XCTAssertTrue(out.contains("<em>italic</em>"))
    }

    func testListConversion() {
        let out = html("* one\n* two")
        XCTAssertTrue(out.contains("<ul>"))
        XCTAssertTrue(out.contains("<li>one</li>"))
        XCTAssertTrue(out.contains("<li>two</li>"))
    }

    func testParagraphFallbackForPlainText() {
        let out = html("just a sentence")
        XCTAssertTrue(out.contains("<p>just a sentence</p>"))
    }

    // MARK: - フォールバック（非 textile）

    func testNonTextileFormatIsEscapedPlainParagraph() {
        guard case let .html(out) = renderer.render("<b>x</b>", format: .markdown, theme: .light) else {
            return XCTFail("expected .html")
        }
        XCTAssertTrue(out.contains("&lt;b&gt;x&lt;/b&gt;"), "非 textile はエスケープされるべき")
    }

    // MARK: - ナビゲーションイベント型

    func testLinkNavigationEquatable() {
        let url = URL(string: "https://example.com/wiki")!
        XCTAssertEqual(TextileLinkNavigation(url: url), TextileLinkNavigation(url: url))
    }
}
