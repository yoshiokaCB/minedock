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
    /// Markdown ネイティブ描画用の `AttributedString`。
    case attributed(AttributedString)
    /// Textile → WKWebView 描画用の HTML 文字列。
    case html(String)
}

/// チケット/Wiki 本文を記法に応じてレンダリングする契約（要件 3.2, 4.1, 4.2, 5.3）。
///
/// - 入力（生テキスト + 記法種別 + テーマ）からレンダリング結果を生成する純粋関数。
/// - Markdown は `.attributed`、Textile は `.html` を返す。
/// - 未対応/不明な入力はプレーン整形へフォールバックする。
protocol ContentRenderer {
    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent
}
