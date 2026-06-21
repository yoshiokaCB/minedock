import Foundation
import os

/// 構造化ログのカテゴリと `os.Logger` を集約するヘルパー。
///
/// API レイテンシ・エラーなどを記録する（要件 6.3）。
/// API キー等の機密値はログへ出力しないこと（呼び出し側の責務）。
enum Log {
    /// ログのサブシステム識別子。
    private static let subsystem = "com.minedock.MinedockKit"

    /// ネットワーク（API リクエスト/レスポンス）。
    static let network = Logger(subsystem: subsystem, category: "network")
    /// セッションキャッシュ。
    static let cache = Logger(subsystem: subsystem, category: "cache")
    /// Keychain 操作。
    static let keychain = Logger(subsystem: subsystem, category: "keychain")
    /// 本文レンダリング。
    static let render = Logger(subsystem: subsystem, category: "render")
}
