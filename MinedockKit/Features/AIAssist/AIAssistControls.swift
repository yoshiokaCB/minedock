import SwiftUI

/// AI 支援ボタンの表示状態。View の環境依存を避けて単体検証できる形にする。
struct AIAssistControlsState: Equatable {
    let isVisible: Bool
    let showsProcessingIndicator: Bool

    static func make(isAIEnabled: Bool, isProcessing: Bool) -> AIAssistControlsState {
        AIAssistControlsState(
            isVisible: isAIEnabled,
            showsProcessingIndicator: isAIEnabled && isProcessing
        )
    }
}

/// AI 支援メニューに表示する 1 アクション。
struct AIAssistActionItem: Identifiable, Equatable {
    let id: String
    let title: String
    let systemImage: String
    let accessibilityIdentifier: String
    let action: ProposalAction

    static let defaultProposalActions: [AIAssistActionItem] = [
        AIAssistActionItem(
            id: "proofread",
            title: "校正",
            systemImage: "checkmark.seal",
            accessibilityIdentifier: "aiAssistProofreadAction",
            action: .proofread
        ),
        AIAssistActionItem(
            id: "rewritePolite",
            title: "丁寧に書き換え",
            systemImage: "text.quote",
            accessibilityIdentifier: "aiAssistRewritePoliteAction",
            action: .rewrite(.polite)
        ),
        AIAssistActionItem(
            id: "rewriteConcise",
            title: "簡潔に書き換え",
            systemImage: "text.alignleft",
            accessibilityIdentifier: "aiAssistRewriteConciseAction",
            action: .rewrite(.concise)
        ),
        AIAssistActionItem(
            id: "paraphrase",
            title: "言い換え",
            systemImage: "arrow.triangle.2.circlepath",
            accessibilityIdentifier: "aiAssistParaphraseAction",
            action: .paraphrase
        ),
    ]
}

/// AI ON のときだけ表示される、校正/書き換えアクションの共通メニュー。
struct AIAssistControls: View {
    @EnvironmentObject private var settingsController: AISettingsController

    let actions: [AIAssistActionItem]
    let isProcessing: Bool
    let onSelect: (ProposalAction) -> Void

    init(
        actions: [AIAssistActionItem] = AIAssistActionItem.defaultProposalActions,
        isProcessing: Bool = false,
        onSelect: @escaping (ProposalAction) -> Void
    ) {
        self.actions = actions
        self.isProcessing = isProcessing
        self.onSelect = onSelect
    }

    var body: some View {
        let state = AIAssistControlsState.make(
            isAIEnabled: settingsController.isEnabled,
            isProcessing: isProcessing
        )

        if state.isVisible {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
                Menu {
                    ForEach(actions) { item in
                        Button {
                            onSelect(item.action)
                        } label: {
                            Label(item.title, systemImage: item.systemImage)
                        }
                        .accessibilityIdentifier(item.accessibilityIdentifier)
                    }
                } label: {
                    HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                        Image(systemName: "sparkles")
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                            Text("AI 支援")
                                .font(DesignTokens.Typography.body)
                            Text("AWS に送信")
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                    }
                }
                .disabled(isProcessing)
                .accessibilityIdentifier("aiAssistMenuButton")

                if state.showsProcessingIndicator {
                    AIAssistProcessingIndicator()
                }
            }
        }
    }
}

/// AI 支援実行中の共通インジケータ。
struct AIAssistProcessingIndicator: View {
    var body: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(DesignTokens.Colors.accent)
            Text("AI 処理中")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .accessibilityIdentifier("aiAssistProcessingIndicator")
    }
}
