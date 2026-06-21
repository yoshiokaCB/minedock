import Foundation

/// 実行時に Service へ渡すサーバーコンテキスト（値オブジェクト）。
///
/// `RedmineServer`（メタ + contentFormat）と Keychain 由来の API キーから実行時に構築する。
/// 永続層には API キーを混在させないため、本型は永続化しない（セッション内でのみ生成）。
struct RedmineServerContext: Equatable {
    let serverId: ServerID
    let baseURL: URL
    let contentFormat: ContentFormat
    let apiKey: String

    init(serverId: ServerID, baseURL: URL, contentFormat: ContentFormat, apiKey: String) {
        self.serverId = serverId
        self.baseURL = baseURL
        self.contentFormat = contentFormat
        self.apiKey = apiKey
    }

    /// `RedmineServer` のメタ情報と API キーからコンテキストを構築する。
    init(server: RedmineServer, apiKey: String) {
        self.init(
            serverId: server.id,
            baseURL: server.baseURL,
            contentFormat: server.contentFormat,
            apiKey: apiKey
        )
    }
}
