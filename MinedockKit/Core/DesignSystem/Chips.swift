import SwiftUI

/// チップの意味トーン。配色は DesignTokens 経由で解決する。
internal enum ChipTone: Equatable {
    case neutral
    case accent
    case success
    case warning
    case danger

    internal var foregroundColor: Color {
        switch self {
        case .neutral:
            return DesignTokens.Colors.textSecondary
        case .accent:
            return DesignTokens.Colors.accent
        case .success:
            return DesignTokens.Colors.success
        case .warning:
            return DesignTokens.Colors.warning
        case .danger:
            return DesignTokens.Colors.danger
        }
    }

    internal var backgroundColor: Color {
        switch self {
        case .accent:
            return DesignTokens.Colors.accentMuted
        case .neutral, .success, .warning, .danger:
            return DesignTokens.Colors.chipNeutralBackground
        }
    }

    internal var borderColor: Color {
        switch self {
        case .neutral:
            return DesignTokens.Colors.cardBorder
        case .accent:
            return DesignTokens.Colors.accent
        case .success:
            return DesignTokens.Colors.success
        case .warning:
            return DesignTokens.Colors.warning
        case .danger:
            return DesignTokens.Colors.danger
        }
    }
}

/// トーン解決（純粋関数・単体テスト対象）。
internal enum ChipToneResolver {
    internal static func tone(for status: IssueStatus) -> ChipTone {
        if status.isClosed {
            return .neutral
        }
        // Redmine status names are administrator-defined; without a specified open-status map, stay neutral.
        return .neutral
    }

    internal static func tone(forPriorityName name: String) -> ChipTone {
        switch normalized(name) {
        case "低", "low":
            return .success
        case "通常", "normal":
            return .neutral
        case "高", "high":
            return .warning
        case "急いで", "urgent", "今すぐ", "immediate":
            return .danger
        default:
            return .neutral
        }
    }

    private static func normalized(_ name: String) -> String {
        var start = name.startIndex
        while start < name.endIndex, name[start].isWhitespace {
            start = name.index(after: start)
        }

        var end = name.endIndex
        while end > start {
            let previous = name.index(before: end)
            if !name[previous].isWhitespace {
                break
            }
            end = previous
        }

        return String(name[start..<end]).lowercased()
    }
}

/// ステータスチップ。
internal struct StatusChip: View {
    internal let status: IssueStatus

    internal init(status: IssueStatus) {
        self.status = status
    }

    internal var body: ChipView {
        ChipView(
            text: status.name,
            systemImage: nil,
            tone: ChipToneResolver.tone(for: status)
        )
    }
}

/// 優先度チップ。
internal struct PriorityChip: View {
    internal let name: String

    internal init(name: String) {
        self.name = name
    }

    internal var body: ChipView {
        ChipView(
            text: name,
            systemImage: nil,
            tone: ChipToneResolver.tone(forPriorityName: name)
        )
    }
}

/// 汎用チップ（担当者・期日などのメタデータ表示にも利用可）。
internal struct ChipView: View {
    internal let text: String
    internal let systemImage: String?
    internal let tone: ChipTone

    internal init(text: String, systemImage: String?, tone: ChipTone) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    internal var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            if let systemImage = systemImage {
                Image(systemName: systemImage)
            }
            Text(text)
                .lineLimit(1)
        }
        .font(DesignTokens.Typography.chipLabel)
        .foregroundStyle(tone.foregroundColor)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .padding(.horizontal, DesignTokens.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .fill(tone.backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .stroke(tone.borderColor)
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}
