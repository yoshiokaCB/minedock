import SwiftUI

/// 編集用 TextEditor の枠・フォント・パディングを統一する。
internal struct EditorFieldStyleModifier: ViewModifier {
    internal let padding: CGFloat = DesignTokens.Spacing.md
    internal let cornerRadius: CGFloat = DesignTokens.Radius.medium

    internal func body(content: Content) -> some View {
        content
            .font(DesignTokens.Typography.editorBody)
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(DesignTokens.Colors.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DesignTokens.Colors.cardBorder)
            )
    }
}

internal extension View {
    /// 編集用 TextEditor の枠・フォント・パディングを適用する（identifier は呼び出し側で付与）。
    func editorFieldStyle() -> some View {
        modifier(EditorFieldStyleModifier())
    }
}

/// エラー/警告/情報のメッセージ行。severity が SF Symbols と色を決める。
internal struct MessageRow: View {
    internal enum Severity: Equatable {
        case error
        case warning
        case info

        internal var systemImage: String {
            switch self {
            case .error:
                return "exclamationmark.triangle.fill"
            case .warning:
                return "exclamationmark.triangle"
            case .info:
                return "info.circle"
            }
        }

        internal var foregroundColor: Color {
            switch self {
            case .error:
                return DesignTokens.Colors.danger
            case .warning:
                return DesignTokens.Colors.warning
            case .info:
                return DesignTokens.Colors.accent
            }
        }
    }

    internal let text: String
    internal let severity: Severity

    internal init(_ text: String, severity: Severity) {
        self.text = text
        self.severity = severity
    }

    internal var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sm) {
            Image(systemName: severity.systemImage)
                .foregroundStyle(severity.foregroundColor)
            Text(text)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
        .font(DesignTokens.Typography.body)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .padding(.horizontal, DesignTokens.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .fill(DesignTokens.Colors.chipNeutralBackground)
        )
    }
}

/// 送信処理中の共通インジケータ。identifier は呼び出し側で付与する。
internal struct SavingIndicator: View {
    internal init() {}

    internal var body: some View {
        ProgressView()
            .controlSize(.small)
            .tint(DesignTokens.Colors.accent)
    }
}

/// サイドバー等のローディング行（スピナー + テキスト）。
internal struct LoadingRow: View {
    internal let text: String

    internal init(_ text: String) {
        self.text = text
    }

    internal var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(DesignTokens.Colors.accent)
            Text(text)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}
