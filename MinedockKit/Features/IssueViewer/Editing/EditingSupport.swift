import Foundation

/// 競合検知時の確認内容。
struct ConflictPrompt: Equatable {
    let remoteUpdatedOn: Date
}

enum EditingErrorText {
    static func message(for error: AppError) -> String {
        switch error {
        case .unauthorized:
            return "権限がありません。"
        case .notFound:
            return "対象が見つかりません。"
        case .validation(let detail):
            return detail
        case .unsupported(let detail):
            return detail
        case .network(let detail):
            return "ネットワークエラー: \(detail)"
        case .server(let code):
            return "サーバーエラー (\(code))。"
        case .decoding:
            return "レスポンスの解析に失敗しました。"
        case .keychain(let detail):
            return "Keychain エラー: \(detail)"
        case .unknown(let detail):
            return detail
        }
    }
}
