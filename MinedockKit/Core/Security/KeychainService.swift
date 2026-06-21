import Foundation
import Security

/// API キーを安全に保存・取得・削除する契約（要件 1.5）。
///
/// 保存対象は API キー本体のみ。サーバーメタデータ（名前/URL）は `ServerStore` が所有する。
/// `serverId` を一意キーとして上書き保存（upsert）する。
protocol KeychainService {
    /// 指定サーバーの API キーを保存する。既存があれば更新（upsert）する。
    func storeAPIKey(_ apiKey: String, for serverId: ServerID) throws
    /// 指定サーバーの API キーを取得する。未保存なら `nil`。
    func apiKey(for serverId: ServerID) throws -> String?
    /// 指定サーバーの API キーを削除する。未保存でもエラーにしない。
    func deleteAPIKey(for serverId: ServerID) throws
}

/// macOS Keychain（Security フレームワーク直叩き）による実装。
///
/// `kSecClassGenericPassword`（`service = bundleId`, `account = serverId`）で保存し、
/// アクセス制御は `kSecAttrAccessibleAfterFirstUnlock`。重複保存は更新として扱う。
///
/// 注意: ヘッドレスなテスト/サンドボックス環境では Keychain が利用できない場合がある。
/// 単体テストはインメモリ実装（`InMemoryKeychainService`）で代替する。
struct SystemKeychainService: KeychainService {
    /// Keychain アイテムの `kSecAttrService`（既定: バンドル ID）。
    private let service: String

    init(service: String = Bundle.main.bundleIdentifier ?? "com.minedock.MinedockKit") {
        self.service = service
    }

    func storeAPIKey(_ apiKey: String, for serverId: ServerID) throws {
        guard let data = apiKey.data(using: .utf8) else {
            throw AppError.keychain("API キーの UTF-8 エンコードに失敗しました")
        }

        let query = baseQuery(for: serverId)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        // 既存があれば更新、なければ追加（upsert）。
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            try Self.throwIfFailed(addStatus)
        default:
            try Self.throwIfFailed(updateStatus)
        }
    }

    func apiKey(for serverId: ServerID) throws -> String? {
        var query = baseQuery(for: serverId)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
                throw AppError.keychain("Keychain データのデコードに失敗しました")
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            try Self.throwIfFailed(status)
            return nil
        }
    }

    func deleteAPIKey(for serverId: ServerID) throws {
        let status = SecItemDelete(baseQuery(for: serverId) as CFDictionary)
        // 未保存（itemNotFound）は冪等として成功扱い。
        if status == errSecItemNotFound { return }
        try Self.throwIfFailed(status)
    }

    private func baseQuery(for serverId: ServerID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverId.description,
        ]
    }

    private static func throwIfFailed(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        throw AppError.keychain(message)
    }
}

/// テスト・DI 用のインメモリ実装。プロセス内辞書に保持する。
final class InMemoryKeychainService: KeychainService {
    private var storage: [ServerID: String] = [:]
    private let lock = NSLock()

    init() {}

    func storeAPIKey(_ apiKey: String, for serverId: ServerID) throws {
        lock.lock(); defer { lock.unlock() }
        storage[serverId] = apiKey
    }

    func apiKey(for serverId: ServerID) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage[serverId]
    }

    func deleteAPIKey(for serverId: ServerID) throws {
        lock.lock(); defer { lock.unlock() }
        storage[serverId] = nil
    }
}
