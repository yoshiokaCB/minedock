import SwiftUI

struct DuplicateWarningState: Equatable {
    let finding: DuplicateFinding
    let candidate: IssueSearchCandidate

    var confidenceText: String {
        switch finding.confidence {
        case .high: return "High confidence"
        case .medium: return "Medium confidence"
        case .low: return "Low confidence"
        }
    }

    var confidenceTone: ChipTone {
        switch finding.confidence {
        case .high: return .danger
        case .medium: return .warning
        case .low: return .neutral
        }
    }
}

/// 起票を妨げず、疑わしい既存チケットと三つの選択肢だけを提示する警告。
struct DuplicateWarningView: View {
    let state: DuplicateWarningState
    let onCreateAnyway: () -> Void
    let onOpenExistingIssue: () -> Bool
    let onBack: () -> Void

    @State private var didOpenExistingIssue = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                Label("重複している可能性があります", systemImage: "exclamationmark.triangle.fill")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(DesignTokens.Colors.warning)

                Text(state.candidate.title)
                    .font(DesignTokens.Typography.body.weight(.semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)

                ChipView(
                    text: state.confidenceText,
                    systemImage: "scope",
                    tone: state.confidenceTone
                )

                Text(state.finding.reason)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)

                if didOpenExistingIssue {
                    MessageRow(
                        "既存チケットをタブで開きました。コンポーザの入力内容は保持されています。",
                        severity: .info
                    )
                    .accessibilityIdentifier("duplicateOpenedInTabNote")
                }

                HStack(spacing: DesignTokens.Spacing.md) {
                    Button("Create anyway") {
                        onCreateAnyway()
                    }
                    .accessibilityIdentifier("duplicateCreateAnywayButton")

                    Button("Open existing issue") {
                        didOpenExistingIssue = onOpenExistingIssue()
                    }
                    .accessibilityIdentifier("duplicateOpenExistingButton")

                    Spacer(minLength: DesignTokens.Spacing.md)

                    Button("Back", role: .cancel) {
                        onBack()
                    }
                    .accessibilityIdentifier("duplicateBackButton")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("duplicateWarning")
    }
}
