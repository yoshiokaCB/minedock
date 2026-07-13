import Foundation

/// チケットごとの前回閲覧時点を記録する契約。
protocol IssueViewHistoryStore {
    /// 指定チケットの前回閲覧時点。未記録なら `nil`。
    func lastViewedAt(serverId: ServerID, issueId: Int) -> Date?
    /// 指定チケットの閲覧時点を記録する。書き込み失敗はログのみで握りつぶす。
    func markViewed(serverId: ServerID, issueId: Int, at date: Date)
}

/// app-support 内の JSON ファイルへ閲覧履歴を永続化する `IssueViewHistoryStore` 実装。
///
/// 書き込みは内部シリアルキューで直列化し、`Data.write(.atomic)` で置き換える。
/// 読み込み失敗・破損 JSON は空履歴として扱い、閲覧動線を止めない。
final class FileIssueViewHistoryStore: IssueViewHistoryStore {
    private struct HistoryKey: Hashable {
        let serverId: ServerID
        let issueId: Int
    }

    /// ディスク上の永続化スナップショット。
    private struct Snapshot: Codable, Equatable {
        var entries: [Entry]

        static let empty = Snapshot(entries: [])
    }

    /// JSON では `serverId` を UUID 文字列として保存する。
    private struct Entry: Codable, Equatable {
        var serverId: ServerID
        var issueId: Int
        var lastViewedAt: Date

        private enum CodingKeys: String, CodingKey {
            case serverId
            case issueId
            case lastViewedAt
        }

        init(serverId: ServerID, issueId: Int, lastViewedAt: Date) {
            self.serverId = serverId
            self.issueId = issueId
            self.lastViewedAt = lastViewedAt
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let serverIdValue = try container.decode(String.self, forKey: .serverId)
            guard let uuid = UUID(uuidString: serverIdValue) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .serverId,
                    in: container,
                    debugDescription: "serverId が UUID 文字列ではありません"
                )
            }
            self.serverId = ServerID(rawValue: uuid)
            self.issueId = try container.decode(Int.self, forKey: .issueId)
            self.lastViewedAt = try container.decode(Date.self, forKey: .lastViewedAt)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(serverId.description, forKey: .serverId)
            try container.encode(issueId, forKey: .issueId)
            try container.encode(lastViewedAt, forKey: .lastViewedAt)
        }
    }

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.minedock.MinedockKit.IssueViewHistoryStore")
    private var entries: [HistoryKey: Date]

    /// - Parameter directory: 永続化先ディレクトリ（存在しなければ作成）。
    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("issue-view-history.json", isDirectory: false)
        self.entries = Self.load(from: fileURL)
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

    func lastViewedAt(serverId: ServerID, issueId: Int) -> Date? {
        let key = HistoryKey(serverId: serverId, issueId: issueId)
        return queue.sync { entries[key] }
    }

    func markViewed(serverId: ServerID, issueId: Int, at date: Date) {
        let key = HistoryKey(serverId: serverId, issueId: issueId)
        queue.sync {
            entries[key] = date
            do {
                try persist()
            } catch {
                Log.cache.error("チケット閲覧履歴の保存に失敗しました: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Persistence

    /// `queue` 上で呼び出すこと。
    private func persist() throws {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let snapshot = Snapshot(entries: snapshotEntries())
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw AppError.unknown("チケット閲覧履歴の保存に失敗しました: \(error.localizedDescription)")
        }
    }

    private func snapshotEntries() -> [Entry] {
        entries
            .map { key, lastViewedAt in
                Entry(serverId: key.serverId, issueId: key.issueId, lastViewedAt: lastViewedAt)
            }
            .sorted {
                if $0.serverId.description == $1.serverId.description {
                    return $0.issueId < $1.issueId
                }
                return $0.serverId.description < $1.serverId.description
            }
    }

    private static func load(from url: URL) -> [HistoryKey: Date] {
        guard let data = try? Data(contentsOf: url) else { return [:] }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else {
            return [:]
        }

        var values: [HistoryKey: Date] = [:]
        for entry in snapshot.entries {
            let key = HistoryKey(serverId: entry.serverId, issueId: entry.issueId)
            values[key] = entry.lastViewedAt
        }
        return values
    }
}

/// 永続化を伴わないインメモリの `IssueViewHistoryStore` 実装。
final class InMemoryIssueViewHistoryStore: IssueViewHistoryStore {
    private struct HistoryKey: Hashable {
        let serverId: ServerID
        let issueId: Int
    }

    private let queue = DispatchQueue(label: "com.minedock.MinedockKit.InMemoryIssueViewHistoryStore")
    private var entries: [HistoryKey: Date] = [:]

    init() {}

    func lastViewedAt(serverId: ServerID, issueId: Int) -> Date? {
        let key = HistoryKey(serverId: serverId, issueId: issueId)
        return queue.sync { entries[key] }
    }

    func markViewed(serverId: ServerID, issueId: Int, at date: Date) {
        let key = HistoryKey(serverId: serverId, issueId: issueId)
        queue.sync {
            entries[key] = date
        }
    }
}
