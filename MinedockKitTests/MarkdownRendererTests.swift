import XCTest
@testable import MinedockKit

/// タスク 4.1: MarkdownRenderer の検証（要件 3.2, 4.1, 5.3）。
///
/// MarkdownRenderer は生 Markdown を `.markdown` として渡し、見出し/箇条書き/コード等の
/// 本格描画は View 層（MarkdownUI）が担う。よってここでは経路選択・パススルー・
/// テーマ非依存・フォールバックを検証する（記法パース自体は MarkdownUI の責務）。
final class MarkdownRendererTests: XCTestCase {

    private let renderer = MarkdownRenderer()

    // MARK: - 経路 / パススルー

    func testMarkdownInputProducesMarkdownCase() {
        let result = renderer.render("Hello", format: .markdown, theme: .light)
        guard case .markdown = result else {
            return XCTFail("markdown は .markdown を返すべき")
        }
    }

    func testMarkdownPayloadIsRawPassthrough() {
        let source = "# Title\n\n- a\n- b\n\n**bold** `code`"
        guard case let .markdown(text) = renderer.render(source, format: .markdown, theme: .light) else {
            return XCTFail("expected .markdown")
        }
        // 生 Markdown をそのまま渡す（View 層 MarkdownUI が描画する）。
        XCTAssertEqual(text, source)
    }

    // MARK: - テーマ非依存（描画は環境追従）

    func testMarkdownOutputIsThemeIndependent() {
        let light = renderer.render("# H\n- x", format: .markdown, theme: .light)
        let dark = renderer.render("# H\n- x", format: .markdown, theme: .dark)
        XCTAssertEqual(light, dark, "Markdown 出力はテーマ非依存（描画側で colorScheme 追従）")
    }

    // MARK: - フォールバック

    func testMalformedMarkdownDoesNotCrashAndPassesThrough() {
        let nasty = "**unterminated [bad](http:// `code"
        guard case let .markdown(text) = renderer.render(nasty, format: .markdown, theme: .light) else {
            return XCTFail("expected .markdown")
        }
        XCTAssertEqual(text, nasty)
    }

    func testEmptyInputDoesNotCrash() {
        guard case let .markdown(text) = renderer.render("", format: .markdown, theme: .light) else {
            return XCTFail("expected .markdown")
        }
        XCTAssertEqual(text, "")
    }

    func testNonMarkdownFormatFallsBackToPlainAttributed() {
        // textile が誤って渡された場合はプレーン整形（.attributed）でクラッシュしない。
        guard case let .attributed(attr) = renderer.render("*x*", format: .textile, theme: .light) else {
            return XCTFail("expected .attributed fallback")
        }
        XCTAssertEqual(String(attr.characters), "*x*", "プレーン整形では記法は解釈されない")
    }
}
