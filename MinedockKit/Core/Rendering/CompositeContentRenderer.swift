import Foundation

/// 記法種別に応じて Markdown / Textile の各レンダラへ委譲する複合レンダラ（タスク 9.3）。
///
/// `IssueViewModel` / `WikiViewModel` は単一の `ContentRenderer` を受け取るが、
/// 実アプリでは `.markdown` を `MarkdownRenderer`、`.textile` を `TextileRenderer` に振り分ける。
/// テーマ変更時の再描画トリガは ViewModel 側（`updateTheme`）が担い、本型は純粋関数に徹する。
struct CompositeContentRenderer: ContentRenderer {
    private let markdown: ContentRenderer
    private let textile: ContentRenderer

    init(
        markdown: ContentRenderer = MarkdownRenderer(),
        textile: ContentRenderer = TextileRenderer()
    ) {
        self.markdown = markdown
        self.textile = textile
    }

    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent {
        switch format {
        case .markdown:
            return markdown.render(raw, format: format, theme: theme)
        case .textile:
            return textile.render(raw, format: format, theme: theme)
        }
    }
}
