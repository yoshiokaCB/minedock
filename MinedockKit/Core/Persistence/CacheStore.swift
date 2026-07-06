import Foundation

/// キャッシュエントリを一意に識別するキー（要件 6.2）。
///
/// `serverId` を必ず含むことでサーバー間のキャッシュを分離する。
/// `identifier` は論理的な対象（例: "projects", "issue/42"）を表す。
struct CacheKey: Hashable {
    let serverId: ServerID
    let identifier: String

    init(serverId: ServerID, identifier: String) {
        self.serverId = serverId
        self.identifier = identifier
    }
}

/// セッション中のみ有効なインメモリキャッシュの契約（要件 6.2）。
///
/// ディスク永続化は行わない。TTL 超過後の `value` は `nil` を返す。
/// サーバー切替・削除時は当該 `serverId` を全失効する。
protocol CacheStore {
    /// キャッシュ値を取得する。未保存・型不一致・TTL 超過時は `nil`。
    func value<T: Codable>(_ type: T.Type, key: CacheKey) async -> T?
    /// キャッシュ値を保存する。`ttl` 秒経過後は失効する。
    func store<T: Codable>(_ value: T, key: CacheKey, ttl: TimeInterval) async
    /// 指定キーを即時失効する。
    func invalidate(key: CacheKey) async
    /// 指定サーバーのエントリを全失効する。
    func invalidateAll(serverId: ServerID) async
    /// 指定サーバー内で identifier が prefix から始まるエントリを失効する。
    func invalidate(serverId: ServerID, identifierPrefix: String) async
}

/// `actor` による直列化済みインメモリキャッシュ実装。
///
/// 値は `Codable` を `Data` へエンコードして保持し、取得時に対象型へデコードする。
/// `now` はテストで時刻を制御できるよう注入可能。
actor InMemoryCacheStore: CacheStore {
    /// 保存値とその有効期限。
    private struct Entry {
        let data: Data
        let expiresAt: Date
    }

    private var entries: [CacheKey: Entry] = [:]
    private let now: () -> Date
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// - Parameter now: 現在時刻プロバイダ（既定は実時間）。
    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func value<T: Codable>(_ type: T.Type, key: CacheKey) -> T? {
        guard let entry = entries[key] else { return nil }

        // TTL 超過は失効として扱い、エントリを破棄する。
        guard entry.expiresAt > now() else {
            entries[key] = nil
            return nil
        }

        // 型不一致時はミス（nil）として扱う。
        return try? decoder.decode(T.self, from: entry.data)
    }

    func store<T: Codable>(_ value: T, key: CacheKey, ttl: TimeInterval) {
        guard let data = try? encoder.encode(value) else {
            Log.cache.error("キャッシュ値のエンコードに失敗しました")
            return
        }
        entries[key] = Entry(data: data, expiresAt: now().addingTimeInterval(ttl))
    }

    func invalidate(key: CacheKey) {
        entries[key] = nil
    }

    func invalidateAll(serverId: ServerID) {
        entries = entries.filter { $0.key.serverId != serverId }
    }

    func invalidate(serverId: ServerID, identifierPrefix: String) {
        entries = entries.filter { key, _ in
            key.serverId != serverId || !key.identifier.hasPrefix(identifierPrefix)
        }
    }
}
