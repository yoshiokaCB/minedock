import Foundation
import SwiftUI

/// Markdown 本文を `AttributedString` へレンダリングする実装（タスク 4.1）。
///
/// Foundation の `AttributedString(markdown:)` でネイティブな `AttributedString` を生成し、
/// テーマに応じた既定前景色を全体へ付与する。パースに失敗した（または `.textile` が
/// 渡された）場合はプレーン整形へフォールバックし、クラッシュさせない（要件 3.2, 4.1, 5.3）。
struct MarkdownRenderer: ContentRenderer {

    init() {}

    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent {
        // Markdown 経路以外（textile 等）はプレーン整形へフォールバックする。
        guard format == .markdown else {
            return .attributed(themed(plain(raw), theme: theme))
        }

        let parsed = parseMarkdown(raw)
        return .attributed(themed(parsed, theme: theme))
    }

    /// `AttributedString(markdown:)` で全体パースを試み、失敗時はプレーンへフォールバック。
    private func parseMarkdown(_ raw: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return attributed
        }
        return plain(raw)
    }

    /// 整形なしのプレーンテキストを `AttributedString` 化する。
    private func plain(_ raw: String) -> AttributedString {
        AttributedString(raw)
    }

    /// テーマに応じた既定前景色を付与する。同一入力でもテーマで結果が変わる。
    private func themed(_ string: AttributedString, theme: AppTheme) -> AttributedString {
        var result = string
        result.foregroundColor = Self.primaryColor(for: theme)
        return result
    }

    /// テーマ別の本文既定色（ライト=ほぼ黒 / ダーク=ほぼ白）。
    static func primaryColor(for theme: AppTheme) -> Color {
        switch theme {
        case .light:
            return Color(.sRGB, red: 0.10, green: 0.10, blue: 0.10, opacity: 1)
        case .dark:
            return Color(.sRGB, red: 0.92, green: 0.92, blue: 0.92, opacity: 1)
        }
    }
}
