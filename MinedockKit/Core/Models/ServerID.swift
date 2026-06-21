import Foundation

/// サーバー定義を一意に識別する値オブジェクト。
///
/// 永続化（ServerStore）・Keychain（account=serverId）・キャッシュキーで共有する。
struct ServerID: Hashable, Codable {
    let rawValue: UUID

    init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

extension ServerID: CustomStringConvertible {
    var description: String { rawValue.uuidString }
}
