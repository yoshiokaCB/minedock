import Foundation

/// Textile 本文を WKWebView 描画用の HTML へ変換する実装（タスク 4.2）。
///
/// ローカルで Textile のサブセットを HTML へ変換し、テーマ別のダーク/ライト CSS と
/// 外部スクリプト実行を抑止する CSP メタを注入する（要件 3.2, 4.1, 4.2, 5.3）。
///
/// 対応する記法（サブセット）:
/// - 見出し `h1.` 〜 `h6.`
/// - 強調 `*bold*` / `_italic_`
/// - リンク `"label":url`
/// - 箇条書き `* item`（連続行）
/// - 段落（空行区切り）
///
/// 上記以外の構文はサポート対象外とし、エスケープ済みプレーンテキストとして
/// 段落へフォールバックする（生 HTML 注入を防止）。
struct TextileRenderer: ContentRenderer {

    init() {}

    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent {
        let body: String
        if format == .textile {
            body = Self.textileToHTMLBody(raw)
        } else {
            // textile 以外はフォールバックでエスケープしたプレーン段落にする。
            body = "<p>\(Self.escape(raw))</p>"
        }
        return .html(Self.document(body: body, theme: theme))
    }

    // MARK: - HTML document assembly

    /// 本文 HTML をテーマ CSS・CSP メタで包んだ完全な HTML ドキュメントを生成する。
    static func document(body: String, theme: AppTheme) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <style>
        \(css(for: theme))
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    /// 外部・インラインスクリプト実行を抑止する CSP。XSS 緩和（要件 セキュリティ）。
    static let contentSecurityPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; img-src https: data:; font-src https: data:;"

    /// テーマ別 CSS。ライト/ダークで背景・前景・リンク色を切替える。
    static func css(for theme: AppTheme) -> String {
        switch theme {
        case .light:
            return """
            body { background-color: #ffffff; color: #1a1a1a; font: -apple-system-body; margin: 12px; }
            a { color: #0b66c3; }
            h1, h2, h3, h4, h5, h6 { color: #111111; }
            """
        case .dark:
            return """
            body { background-color: #1e1e1e; color: #e8e8e8; font: -apple-system-body; margin: 12px; }
            a { color: #5aa9ff; }
            h1, h2, h3, h4, h5, h6 { color: #f5f5f5; }
            """
        }
    }

    // MARK: - Textile -> HTML body conversion

    /// Textile サブセットを HTML の本文断片へ変換する。
    static func textileToHTMLBody(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        // 空行で段落ブロックへ分割する。
        let blocks = normalized.components(separatedBy: "\n\n")
        var htmlBlocks: [String] = []

        for block in blocks {
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if let heading = headingBlock(trimmed) {
                htmlBlocks.append(heading)
            } else if let list = listBlock(trimmed) {
                htmlBlocks.append(list)
            } else {
                htmlBlocks.append("<p>\(inline(trimmed))</p>")
            }
        }

        return htmlBlocks.joined(separator: "\n")
    }

    /// `h1.` 〜 `h6.` 見出しブロックを変換する。
    private static func headingBlock(_ block: String) -> String? {
        // 単一行の見出しのみ対象。
        guard !block.contains("\n") else { return nil }
        let pattern = #"^h([1-6])\.\s+(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
              let levelRange = Range(match.range(at: 1), in: block),
              let textRange = Range(match.range(at: 2), in: block) else {
            return nil
        }
        let level = String(block[levelRange])
        let text = String(block[textRange])
        return "<h\(level)>\(inline(text))</h\(level)>"
    }

    /// `* item` の連続行を `<ul>` へ変換する。全行がリスト項目の場合のみ。
    private static func listBlock(_ block: String) -> String? {
        let lines = block.components(separatedBy: "\n")
        var items: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("* ") else { return nil }
            let content = String(trimmed.dropFirst(2))
            items.append("<li>\(inline(content))</li>")
        }
        guard !items.isEmpty else { return nil }
        return "<ul>\(items.joined())</ul>"
    }

    /// インライン変換: まずエスケープ → リンク → 強調の順で安全に適用する。
    static func inline(_ text: String) -> String {
        var escaped = escape(text)
        escaped = applyLinks(escaped)
        escaped = applyEmphasis(escaped)
        return escaped
    }

    /// `"label":url` を `<a href>` へ変換する（url はエスケープ済み文字列上で処理）。
    private static func applyLinks(_ text: String) -> String {
        // エスケープ後の `&quot;` を含む安全な文字集合のみ許可する。
        let pattern = #"&quot;([^&]+?)&quot;:((?:https?|mailto):[^\s<]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text,
            range: range,
            withTemplate: "<a href=\"$2\">$1</a>"
        )
    }

    /// `*bold*` と `_italic_` を変換する（エスケープ済みテキスト上）。
    private static func applyEmphasis(_ text: String) -> String {
        var result = text
        if let bold = try? NSRegularExpression(pattern: #"\*([^*\n]+?)\*"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = bold.stringByReplacingMatches(in: result, range: range, withTemplate: "<strong>$1</strong>")
        }
        if let italic = try? NSRegularExpression(pattern: #"_([^_\n]+?)_"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = italic.stringByReplacingMatches(in: result, range: range, withTemplate: "<em>$1</em>")
        }
        return result
    }

    /// HTML 特殊文字をエスケープし、生 HTML/スクリプト注入を防ぐ。
    static func escape(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "&", with: "&amp;")
        result = result.replacingOccurrences(of: "<", with: "&lt;")
        result = result.replacingOccurrences(of: ">", with: "&gt;")
        result = result.replacingOccurrences(of: "\"", with: "&quot;")
        result = result.replacingOccurrences(of: "'", with: "&#39;")
        return result
    }
}
