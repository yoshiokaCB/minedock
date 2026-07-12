import Foundation

/// AI 機能の非秘密設定を永続化する契約。
protocol AIConfigurationStore {
    /// 保存済み設定。読み込み失敗時は既定値を返す。
    func load() -> AIConfiguration
    /// 設定を保存する。秘密情報は含めない。
    func save(_ configuration: AIConfiguration) throws
}

/// app-support 内の JSON ファイルへ AI 設定を永続化する `AIConfigurationStore` 実装。
///
/// 書き込みは内部シリアルキューで直列化し、`Data.write(.atomic)` で置き換える。
/// 読み込み失敗・破損 JSON は既定値へフォールバックし、起動を妨げない。
final class FileAIConfigurationStore: AIConfigurationStore {
    /// 欠損キーを `AIConfiguration.default` で補完する保存スナップショット。
    private struct Snapshot: Codable, Equatable {
        var isEnabled: Bool
        var modelId: String
        var region: String
        var hasConsentedToExternalTransfer: Bool

        private enum CodingKeys: String, CodingKey {
            case isEnabled
            case modelId
            case region
            case hasConsentedToExternalTransfer
        }

        init(configuration: AIConfiguration) {
            self.isEnabled = configuration.isEnabled
            self.modelId = configuration.modelId
            self.region = configuration.region
            self.hasConsentedToExternalTransfer = configuration.hasConsentedToExternalTransfer
        }

        init(from decoder: Decoder) throws {
            let defaults = AIConfiguration.default
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
            self.modelId = try container.decodeIfPresent(String.self, forKey: .modelId) ?? defaults.modelId
            self.region = try container.decodeIfPresent(String.self, forKey: .region) ?? defaults.region
            self.hasConsentedToExternalTransfer = try container.decodeIfPresent(
                Bool.self,
                forKey: .hasConsentedToExternalTransfer
            ) ?? defaults.hasConsentedToExternalTransfer
        }

        var configuration: AIConfiguration {
            AIConfiguration(
                isEnabled: isEnabled,
                modelId: modelId,
                region: region,
                hasConsentedToExternalTransfer: hasConsentedToExternalTransfer
            )
        }
    }

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.minedock.MinedockKit.AIConfigurationStore")
    private var configuration: AIConfiguration

    /// - Parameter directory: 永続化先ディレクトリ（存在しなければ作成）。
    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("ai-settings.json", isDirectory: false)
        self.configuration = Self.load(from: fileURL)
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

    func load() -> AIConfiguration {
        queue.sync { configuration }
    }

    func save(_ configuration: AIConfiguration) throws {
        try queue.sync {
            self.configuration = configuration
            try persist()
        }
    }

    // MARK: - Persistence

    /// `queue` 上で呼び出すこと。
    private func persist() throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(Snapshot(configuration: configuration))
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw AppError.unknown("AI 設定の保存に失敗しました: \(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> AIConfiguration {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return .default
        }
        return snapshot.configuration
    }
}

/// 永続化を伴わないインメモリの `AIConfigurationStore` 実装。
final class InMemoryAIConfigurationStore: AIConfigurationStore {
    private let queue = DispatchQueue(label: "com.minedock.MinedockKit.InMemoryAIConfigurationStore")
    private var configuration: AIConfiguration

    init(configuration: AIConfiguration = .default) {
        self.configuration = configuration
    }

    func load() -> AIConfiguration {
        queue.sync { configuration }
    }

    func save(_ configuration: AIConfiguration) throws {
        queue.sync {
            self.configuration = configuration
        }
    }
}
