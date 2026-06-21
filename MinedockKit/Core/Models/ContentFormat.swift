import Foundation

/// 本文の記法種別。
///
/// Redmine の text_formatting はインスタンス全体設定であり個別 JSON には含まれないため、
/// サーバー単位（`RedmineServer.contentFormat`、登録時にユーザー指定）で保持する。
/// 本文描画時は `RedmineServerContext.contentFormat` を `ContentRenderer` へ渡す。
enum ContentFormat: String, CaseIterable, Codable, Equatable {
    case markdown
    case textile
}
