import Foundation
import Security

/// AI 経路で使う Bedrock 認証情報を永続化する契約。
protocol AICredentialStore {
    /// upsert（既存があれば更新）。
    func store(_ credential: BedrockCredential) throws
    /// 未保存なら nil。
    func credential() throws -> BedrockCredential?
    /// 未保存でもエラーにしない（冪等）。
    func delete() throws
}

/// macOS Keychain に Bedrock 認証情報を JSON で保存する実装。
///
/// `kSecClassGenericPassword`（`service = bundleId + ".ai"`, `account = "aws-bedrock"`）で
/// 単一レコードとして保存し、アクセス制御は既存 Keychain 実装と同じ
/// `kSecAttrAccessibleAfterFirstUnlock` を使う。
struct KeychainAICredentialStore: AICredentialStore {
    private let service: String
    private let account: String

    init(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.minedock.MinedockKit",
        account: String = "aws-bedrock"
    ) {
        self.service = "\(bundleIdentifier).ai"
        self.account = account
    }

    func store(_ credential: BedrockCredential) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(credential)
        } catch {
            throw AppError.keychain("Bedrock 認証情報の JSON エンコードに失敗しました")
        }

        let query = baseQuery()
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

    func credential() throws -> BedrockCredential? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else {
                throw AppError.keychain("Keychain データの取得に失敗しました")
            }
            do {
                return try JSONDecoder().decode(BedrockCredential.self, from: data)
            } catch {
                throw AppError.keychain("Bedrock 認証情報の JSON デコードに失敗しました")
            }
        case errSecItemNotFound:
            return nil
        default:
            try Self.throwIfFailed(status)
            return nil
        }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        // 未保存（itemNotFound）は冪等として成功扱い。
        if status == errSecItemNotFound { return }
        try Self.throwIfFailed(status)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func throwIfFailed(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        throw AppError.keychain(message)
    }
}

/// テスト・DI 用のインメモリ実装。プロセス内に 1 件だけ保持する。
final class InMemoryAICredentialStore: AICredentialStore {
    private let lock = NSLock()
    private var storedCredential: BedrockCredential?

    init(credential: BedrockCredential? = nil) {
        self.storedCredential = credential
    }

    func store(_ credential: BedrockCredential) throws {
        lock.lock(); defer { lock.unlock() }
        storedCredential = credential
    }

    func credential() throws -> BedrockCredential? {
        lock.lock(); defer { lock.unlock() }
        return storedCredential
    }

    func delete() throws {
        lock.lock(); defer { lock.unlock() }
        storedCredential = nil
    }
}
