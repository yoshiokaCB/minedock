import XCTest
@testable import MinedockKit

/// タスク 2.1: PreviewDisplayState の検証（要件 3.2, 3.3, 3.4, 3.5, 3.6, 7.1）。
final class PreviewDisplayStateTests: XCTestCase {

    // MARK: - Placeholder

    func testEmptyOrWhitespaceOnlyInputProducesPlaceholderAndDoesNotRender() {
        let renderer = RecordingContentRenderer()

        for text in ["", "   ", "\n\n", "\t \r\n "] {
            let state = PreviewDisplayState.make(
                text: text,
                format: .markdown,
                theme: .light,
                renderer: renderer
            )
            XCTAssertEqual(state, .placeholder)
        }

        XCTAssertTrue(renderer.calls.isEmpty, "空入力ではレンダラを呼ばない")
    }

    // MARK: - Rendered

    func testNonEmptyTextProducesRenderedContent() {
        let renderer = RecordingContentRenderer()

        let state = PreviewDisplayState.make(
            text: "Hello",
            format: .markdown,
            theme: .light,
            renderer: renderer
        )

        XCTAssertEqual(state, .rendered(.markdown("Hello")))
        XCTAssertEqual(renderer.calls, [
            RecordingContentRenderer.Call(raw: "Hello", format: .markdown, theme: .light)
        ])
    }

    func testMarkdownOutputMatchesCompositeRendererRawMarkdownPath() {
        let renderer = CompositeContentRenderer()
        let source = "# Title\n\n- one\n- two\n\n**bold** `code`"

        let state = PreviewDisplayState.make(
            text: source,
            format: .markdown,
            theme: .dark,
            renderer: renderer
        )
        let expected = renderer.render(source, format: .markdown, theme: .dark)

        XCTAssertEqual(state, .rendered(expected))
        guard case let .rendered(.markdown(markdown)) = state else {
            return XCTFail("markdown は .markdown を返すべき")
        }
        XCTAssertEqual(markdown, source, "Markdown は閲覧側と同じく生 Markdown を渡す")
    }

    func testTextileOutputMatchesCompositeRendererThemedHTMLForLightAndDark() {
        let renderer = CompositeContentRenderer()
        let source = "h1. Title\n\n\"Redmine\":https://www.redmine.org\n\n* one\n* two"

        for theme in [AppTheme.light, .dark] {
            let state = PreviewDisplayState.make(
                text: source,
                format: .textile,
                theme: theme,
                renderer: renderer
            )
            let expected = renderer.render(source, format: .textile, theme: theme)

            XCTAssertEqual(state, .rendered(expected))
            guard case let .rendered(.html(html)) = state,
                  case let .html(expectedHTML) = expected else {
                return XCTFail("textile は .html を返すべき")
            }
            XCTAssertEqual(html, expectedHTML)
            XCTAssertTrue(html.contains(TextileRenderer.css(for: theme)), "テーマ CSS を含むべき")
        }
    }

    // MARK: - タスク 7.5: テーマ別レンダリングの拡張検証（要件 3.5）

    /// ライト/ダークで出力 HTML 自体が異なり、それぞれ対応するテーマ CSS を含むことを検証する。
    /// テーマ切替に応じてプレビュー表示が追従する（要件 3.5）ことの補助的カバレッジ。
    func testTextileThemedHTMLDiffersBetweenLightAndDarkAndEachIncludesOwnThemeCSS() {
        let renderer = CompositeContentRenderer()
        let source = "h1. Title\n\n\"Redmine\":https://www.redmine.org\n\n* one\n* two"

        let lightState = PreviewDisplayState.make(
            text: source,
            format: .textile,
            theme: .light,
            renderer: renderer
        )
        let darkState = PreviewDisplayState.make(
            text: source,
            format: .textile,
            theme: .dark,
            renderer: renderer
        )

        guard case let .rendered(.html(lightHTML)) = lightState,
              case let .rendered(.html(darkHTML)) = darkState else {
            return XCTFail("textile は .html を返すべき")
        }

        XCTAssertNotEqual(lightHTML, darkHTML, "テーマが異なれば出力 HTML も異なるべき")
        XCTAssertTrue(
            lightHTML.contains(TextileRenderer.css(for: .light)),
            "light 出力は light テーマ CSS を含むべき"
        )
        XCTAssertTrue(
            darkHTML.contains(TextileRenderer.css(for: .dark)),
            "dark 出力は dark テーマ CSS を含むべき"
        )
        XCTAssertFalse(
            lightHTML.contains(TextileRenderer.css(for: .dark)),
            "light 出力は dark テーマ CSS を含まないべき"
        )
        XCTAssertFalse(
            darkHTML.contains(TextileRenderer.css(for: .light)),
            "dark 出力は light テーマ CSS を含まないべき"
        )
    }

    func testRedmineSpecificNotationDoesNotCrashAndProducesRenderedContent() {
        let renderer = CompositeContentRenderer()
        let source = """
        #123 issue reference
        [[WikiPage]]
        {{toc}}
        {{include(AnotherPage)}}
        """

        for format in ContentFormat.allCases {
            let state = PreviewDisplayState.make(
                text: source,
                format: format,
                theme: .light,
                renderer: renderer
            )

            guard case .rendered = state else {
                return XCTFail("Redmine 固有記法を含む非空入力は .rendered を返すべき")
            }
        }
    }
}
