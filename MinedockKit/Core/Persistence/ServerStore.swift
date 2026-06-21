import Foundation

/// サーバー定義（名前・URL・記法種別）とアクティブ選択状態を永続化する契約（要件 1.1, 1.3, 1.6）。
///
/// API キーは一切保持しない（Keychain が所有）。
protocol ServerStore {
    /// 登録済みサーバーを列挙する。
    func servers() throws -> [RedmineServer]
    /// サーバーを追加または更新する（`id` で一意判定）。
    func upsert(_ server: RedmineServer) throws
    /// 指定サーバーを削除する。削除対象がアクティブならアクティブ選択も解除する。
    func remove(_ serverId: ServerID) throws
    /// アクティブサーバーを設定する。
    func setActive(_ serverId: ServerID) throws
    /// 現在のアクティブサーバー ID（未設定なら `nil`）。
    func activeServerId() -> ServerID?
}

/// app-support 内の JSON ファイルへ永続化する `ServerStore` 実装。
///
/// 書き込みは内部シリアルキューで直列化し、競合を防ぐ。保存先ディレクトリは
/// 注入可能（テストは一時ディレクトリを使用）。API キーはモデルに含まれないため永続化されない。
final class FileServerStore: ServerStore {
    /// ディスク上の永続化スナップショット。
    private struct Snapshot: Codable, Equatable {
        var servers: [RedmineServer]
        var activeServerId: ServerID?

        static let empty = Snapshot(servers: [], activeServerId: nil)
    }

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.minedock.MinedockKit.ServerStore")
    private var snapshot: Snapshot

    /// - Parameter directory: 永続化先ディレクトリ（存在しなければ作成）。
    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("servers.json", isDirectory: false)
        self.snapshot = Self.load(from: fileURL)
    }

    /// 既定の app-support 配下を保存先とするコンビニエンスイニシャライザ。
    convenience init() throws {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try self.init(directory: base.appendingPathComponent("MinedockKit", isDirectory: true))
    }

    func servers() throws -> [RedmineServer] {
        queue.sync { snapshot.servers }
    }

    func upsert(_ server: RedmineServer) throws {
        try queue.sync {
            if let index = snapshot.servers.firstIndex(where: { $0.id == server.id }) {
                snapshot.servers[index] = server
            } else {
                snapshot.servers.append(server)
            }
            try persist()
        }
    }

    func remove(_ serverId: ServerID) throws {
        try queue.sync {
            snapshot.servers.removeAll { $0.id == serverId }
            if snapshot.activeServerId == serverId {
                snapshot.activeServerId = nil
            }
            try persist()
        }
    }

    func setActive(_ serverId: ServerID) throws {
        try queue.sync {
            snapshot.activeServerId = serverId
            try persist()
        }
    }

    func activeServerId() -> ServerID? {
        queue.sync { snapshot.activeServerId }
    }

    // MARK: - Persistence

    /// `queue` 上で呼び出すこと。
    private func persist() throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw AppError.unknown("サーバー定義の保存に失敗しました: \(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> Snapshot {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }
}

/// 永続化を伴わないインメモリの `ServerStore` 実装。
///
/// `FileServerStore` の生成に失敗した場合のフォールバックとして用いる（起動を妨げない）。
/// ディスクへは書き込まないため、アプリ再起動で状態は失われる。
final class InMemoryServerStore: ServerStore {
    private let queue = DispatchQueue(label: "com.minedock.MinedockKit.InMemoryServerStore")
    private var storedServers: [RedmineServer] = []
    private var active: ServerID?

    init() {}

    func servers() throws -> [RedmineServer] {
        queue.sync { storedServers }
    }

    func upsert(_ server: RedmineServer) throws {
        queue.sync {
            if let index = storedServers.firstIndex(where: { $0.id == server.id }) {
                storedServers[index] = server
            } else {
                storedServers.append(server)
            }
        }
    }

    func remove(_ serverId: ServerID) throws {
        queue.sync {
            storedServers.removeAll { $0.id == serverId }
            if active == serverId { active = nil }
        }
    }

    func setActive(_ serverId: ServerID) throws {
        queue.sync { active = serverId }
    }

    func activeServerId() -> ServerID? {
        queue.sync { active }
    }
}
