import Foundation

/// AI 機能のアプリ全体共通設定（非秘密）。既定は OFF（要件 1.3）。
struct AIConfiguration: Codable, Equatable {
    var isEnabled: Bool
    var modelId: String
    var region: String
    /// 初回 ON 時の外部送信同意（要件 8.1）。
    var hasConsentedToExternalTransfer: Bool

    static let `default` = AIConfiguration(
        isEnabled: false,
        modelId: "",
        region: "ap-northeast-1",
        hasConsentedToExternalTransfer: false
    )
}
