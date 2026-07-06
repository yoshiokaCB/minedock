import Foundation

/// アプリ全体で正規化された単一のエラー型。
///
/// ネットワーク/永続化/デコードなどのあらゆる失敗をこの discriminated な型へ
/// 集約し、ViewModel の `LoadState.error` で扱う（要件 1.4, 3.4, 4.4）。
enum AppError: Error, Equatable {
    /// 401/403: API キー無効・認証失敗。
    case unauthorized
    /// 404: リソースが存在しない。
    case notFound
    /// 422: フィルタ条件などの検証エラー。
    case validation(String)
    /// サーバーが要求された機能に対応していない。
    case unsupported(String)
    /// タイムアウト・接続不可などのネットワークエラー。
    case network(String)
    /// 5xx: サーバー側エラー（ステータスコードを保持）。
    case server(Int)
    /// DTO デコード失敗。
    case decoding(String)
    /// Keychain 操作の失敗。
    case keychain(String)
    /// 上記に分類できない不明なエラー。
    case unknown(String)
}
