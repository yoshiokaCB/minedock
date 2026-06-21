import Foundation

/// 接続先 Redmine サーバーの定義（集約ルート・接続境界）。
///
/// 永続化対象は id・name・baseURL・contentFormat のみ。API キーは含めず Keychain に保存する。
/// `contentFormat` は登録時にユーザーが指定する（要件 1.1, 1.6）。
struct RedmineServer: Identifiable, Equatable, Codable {
    let id: ServerID
    var name: String
    var baseURL: URL
    var contentFormat: ContentFormat

    init(id: ServerID = ServerID(), name: String, baseURL: URL, contentFormat: ContentFormat) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.contentFormat = contentFormat
    }
}
