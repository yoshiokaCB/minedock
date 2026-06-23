import Foundation

/// Markdown 本文の描画契約実装（タスク 4.1）。
///
/// 見出し・箇条書き・コードブロック・引用・表などのブロック要素を視覚的に描画するため、
/// 生 Markdown を `.markdown` として View 層（MarkdownUI）へ渡す。`AttributedString` は
/// ブロック要素を視覚化できずフラットになるため採用しない。テーマ追従は MarkdownUI が
/// 環境（colorScheme）で自動対応するため、`theme` 引数は描画には使わない（要件 3.2, 4.1, 5.3）。
/// `.markdown` 以外（誤って `.textile` 等）が渡された場合はプレーン整形へフォールバックする。
struct MarkdownRenderer: ContentRenderer {

    init() {}

    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent {
        // Markdown 経路以外（textile 等）はプレーン整形へフォールバックする。
        guard format == .markdown else {
            return .attributed(AttributedString(raw))
        }
        // 生 Markdown を View 層の MarkdownUI で本格描画する。
        return .markdown(raw)
    }
}
