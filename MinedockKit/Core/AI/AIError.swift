import Foundation

/// AI リクエストの正規化エラー（discriminated union）。
enum AIError: Error, Equatable {
    /// AI 機能が OFF（送信前ガード）。
    case disabled
    /// 認証情報またはモデル ID が未設定。
    case notConfigured
    /// AWS 認証失敗（AccessDenied / UnrecognizedClient 等）。
    case authenticationFailed
    /// スロットリング（ThrottlingException）。
    case rateLimited
    /// タイムアウト（ModelTimeout / URLError.timedOut）。
    case timeout
    /// 接続不可などのネットワーク失敗。
    case network(String)
    /// モデル ID・リージョン不整合などのリクエスト不正（Validation / ResourceNotFound）。
    case invalidRequest(String)
    /// Bedrock 側の一時障害（ServiceUnavailable / InternalServer）。
    case server(String)
    /// ユーザー中断。
    case cancelled
    case unknown(String)
}

/// ユーザー向けメッセージ変換（EditingErrorText と同型）。
enum AIErrorText {
    static func message(for error: AIError) -> String {
        switch error {
        case .disabled:
            return "AI 機能が無効です。"
        case .notConfigured:
            return "AI 設定の認証情報またはモデル ID が未設定です。"
        case .authenticationFailed:
            return "認証に失敗しました。AI 設定の認証情報を確認してください。"
        case .rateLimited:
            return "レート制限中です。しばらく待って再試行してください。"
        case .timeout:
            return "AI リクエストがタイムアウトしました。再試行してください。"
        case .network(let detail):
            return "ネットワーク接続を確認してください: \(detail)"
        case .invalidRequest(let detail):
            return "モデル ID・リージョンの設定を確認してください: \(detail)"
        case .server(let detail):
            return "Bedrock 側で一時的な障害が発生しています: \(detail)"
        case .cancelled:
            return "AI 支援を中断しました。"
        case .unknown(let detail):
            return "AI 支援で不明なエラーが発生しました: \(detail)"
        }
    }

    /// 再試行が有効なエラーか（timeout / rateLimited / network / server）。
    static func isRetryable(_ error: AIError) -> Bool {
        switch error {
        case .timeout, .rateLimited, .network, .server:
            return true
        case .disabled, .notConfigured, .authenticationFailed, .invalidRequest, .cancelled, .unknown:
            return false
        }
    }
}
