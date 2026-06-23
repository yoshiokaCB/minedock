import Foundation

/// 本文描画時に追従するカラースキーム（要件 5.3）。
///
/// `render` はテーマを引数に取る純粋関数とし、テーマ変更時の再描画は
/// ViewModel 側の責務とする（タスク 9.3）。ここではテーマが出力へ影響することのみ保証する。
enum AppTheme: String, CaseIterable, Equatable {
    case light
    case dark
}

/// レンダリング結果。記法種別に応じて描画経路を分岐する。
enum RenderedContent: Equatable {
    /// Markdown 生テキスト。View 層で MarkdownUI により見出し/箇条書き/コード等を本格描画する。
    case markdown(String)
    /// プレーン整形済みの `AttributedString`（フォールバック用）。
    case attributed(AttributedString)
    /// Textile → WKWebView 描画用の HTML 文字列。
    case html(String)
}

/// チケット/Wiki 本文を記法に応じてレンダリングする契約（要件 3.2, 4.1, 4.2, 5.3）。
///
/// - 入力（生テキスト + 記法種別 + テーマ）からレンダリング結果を生成する純粋関数。
/// - Markdown は `.markdown`（View 層で MarkdownUI 描画）、Textile は `.html` を返す。
/// - テーマ追従: Markdown は環境（colorScheme）で自動追従、Textile は CSS をテーマで切替。
/// - 未対応/不明な入力はプレーン整形（`.attributed`）へフォールバックする。
protocol ContentRenderer {
    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent
}
