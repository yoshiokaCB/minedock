import Foundation

/// プレビューの表示状態。View に依存しない純粋な派生状態。
enum PreviewDisplayState: Equatable {
    /// 入力が空または空白のみの場合のプレースホルダ表示。
    case placeholder
    /// レンダリング済み本文の表示。
    case rendered(RenderedContent)

    /// text / format / theme から表示状態を決定する純粋関数。
    static func make(
        text: String,
        format: ContentFormat,
        theme: AppTheme,
        renderer: ContentRenderer
    ) -> PreviewDisplayState {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .placeholder
        }

        return .rendered(renderer.render(text, format: format, theme: theme))
    }
}
