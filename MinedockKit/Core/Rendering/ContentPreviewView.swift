import MarkdownUI
import SwiftUI

/// テキストと記法種別だけを入力に持つ、編集画面用の独立プレビュー View。
struct ContentPreviewView: View {
    @Environment(\.colorScheme) private var colorScheme

    private let text: String
    private let format: ContentFormat
    private let renderer: ContentRenderer

    init(text: String, format: ContentFormat, renderer: ContentRenderer = CompositeContentRenderer()) {
        self.text = text
        self.format = format
        self.renderer = renderer
    }

    var body: some View {
        let state = PreviewDisplayState.make(
            text: text,
            format: format,
            theme: AppTheme(colorScheme),
            renderer: renderer
        )

        switch state {
        case .placeholder:
            placeholder
        case .rendered(let content):
            rendered(content)
        }
    }

    private var placeholder: some View {
        Text("プレビューする内容がありません")
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func rendered(_ content: RenderedContent) -> some View {
        switch content {
        case .markdown(let text):
            ScrollView {
                Markdown(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.openURL, OpenURLAction { _ in .handled })
        case .attributed(let attributed):
            ScrollView {
                Text(attributed)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .html(let html):
            TextileWebView(html: html)
                .frame(minHeight: 120)
        }
    }
}
