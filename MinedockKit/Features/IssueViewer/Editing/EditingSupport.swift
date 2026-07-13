import Foundation
import SwiftUI

/// 競合検知時の確認内容。
struct ConflictPrompt: Equatable {
    let remoteUpdatedOn: Date
}

/// AI 提案レビューシートを任意のホスト編集 View へ取り付ける共通修飾子。
///
/// `session` が非 nil の間だけモーダル提示し、閉じられたら nil に戻す。
/// 破棄/中断の副作用は `AIProposalReviewSheet` 側が担う。
struct AIProposalSheetModifier: ViewModifier {
    @Binding var session: AIProposalSession?

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { session != nil },
                set: { isPresented in
                    if !isPresented { session = nil }
                }
            )
        ) {
            if let session {
                AIProposalReviewSheet(session: session)
            }
        }
    }
}

extension View {
    /// `AIProposalSession?` を駆動元にレビューシートを取り付ける。
    func aiProposalSheet(_ session: Binding<AIProposalSession?>) -> some View {
        modifier(AIProposalSheetModifier(session: session))
    }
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
