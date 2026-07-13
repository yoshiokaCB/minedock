import SwiftUI

/// 提案レビューシートの表示判定。View 本体に閉じ込めずテスト可能にする。
struct AIProposalReviewSheetState: Equatable {
    enum DismissAction: Equatable {
        case cancel
        case discard
    }

    let proposedText: String
    let isStreaming: Bool
    let isApplyEnabled: Bool
    let errorMessage: String?
    let isRetryEnabled: Bool
    let validationMessage: String?

    init(phase: AIResponsePhase, validationMessage: String?) {
        self.proposedText = Self.proposedText(for: phase)
        self.isStreaming = Self.isStreaming(phase)
        self.isApplyEnabled = Self.isApplyEnabled(phase)
        self.errorMessage = Self.errorMessage(for: phase)
        self.isRetryEnabled = Self.isRetryEnabled(phase)
        self.validationMessage = validationMessage
    }

    static func dismissAction(for phase: AIResponsePhase) -> DismissAction {
        if isStreaming(phase) {
            return .cancel
        }
        return .discard
    }

    private static func proposedText(for phase: AIResponsePhase) -> String {
        switch phase {
        case .streaming(let partial):
            return partial
        case .completed(let text):
            return text
        case .idle, .failed:
            return ""
        }
    }

    private static func isStreaming(_ phase: AIResponsePhase) -> Bool {
        if case .streaming = phase {
            return true
        }
        return false
    }

    private static func isApplyEnabled(_ phase: AIResponsePhase) -> Bool {
        if case .completed = phase {
            return true
        }
        return false
    }

    private static func errorMessage(for phase: AIResponsePhase) -> String? {
        guard case .failed(let error) = phase else {
            return nil
        }
        return AIErrorText.message(for: error)
    }

    private static func isRetryEnabled(_ phase: AIResponsePhase) -> Bool {
        guard case .failed(let error) = phase else {
            return false
        }
        return AIErrorText.isRetryable(error)
    }
}

/// 原文と AI 提案を見比べ、明示操作でのみ適用するレビューシート。
struct AIProposalReviewSheet: View {
    @ObservedObject var session: AIProposalSession
    @Environment(\.dismiss) private var dismiss
    @State private var didFinishByExplicitAction = false

    var body: some View {
        let state = AIProposalReviewSheetState(
            phase: session.phase,
            validationMessage: session.validationMessage
        )

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            header(state: state)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.lg) {
                    reviewPane(
                        title: "原文",
                        text: session.originalText,
                        accessibilityIdentifier: "aiProposalOriginalText"
                    )
                    reviewPane(
                        title: "提案",
                        text: state.proposedText,
                        placeholder: state.isStreaming ? "受信中..." : "提案はまだありません。",
                        accessibilityIdentifier: "aiProposalProposedText"
                    )
                }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                    reviewPane(
                        title: "原文",
                        text: session.originalText,
                        accessibilityIdentifier: "aiProposalOriginalText"
                    )
                    reviewPane(
                        title: "提案",
                        text: state.proposedText,
                        placeholder: state.isStreaming ? "受信中..." : "提案はまだありません。",
                        accessibilityIdentifier: "aiProposalProposedText"
                    )
                }
            }

            if let validationMessage = state.validationMessage {
                MessageRow(validationMessage, severity: .warning)
                    .accessibilityIdentifier("aiProposalValidationMessage")
            }

            if let errorMessage = state.errorMessage {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
                    MessageRow(errorMessage, severity: .error)
                        .accessibilityIdentifier("aiProposalErrorMessage")

                    if state.isRetryEnabled {
                        Button {
                            Task { await session.retry() }
                        } label: {
                            Label("再試行", systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("aiProposalRetryButton")
                    }
                }
            }

            Divider()

            footer(state: state)
        }
        .padding(DesignTokens.Spacing.xl)
        .frame(
            minWidth: DesignTokens.Spacing.xxl * 30,
            minHeight: DesignTokens.Spacing.xxl * 19
        )
        .interactiveDismissDisabled(true)
        .task {
            await session.start()
        }
        .onDisappear {
            guard !didFinishByExplicitAction else {
                return
            }
            finishForDismiss()
        }
    }

    private func header(state: AIProposalReviewSheetState) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            Label("AI 提案レビュー", systemImage: "sparkles")
                .font(DesignTokens.Typography.pageTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Spacer()

            if state.isStreaming {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(DesignTokens.Colors.accent)
                    Text("受信中")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .accessibilityIdentifier("aiProposalStreamingIndicator")

                Button {
                    finishByCancel()
                } label: {
                    Label("中断", systemImage: "xmark.circle")
                }
                .accessibilityIdentifier("aiProposalCancelButton")
            }
        }
    }

    private func reviewPane(
        title: String,
        text: String,
        placeholder: String? = nil,
        accessibilityIdentifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(title)
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            ScrollView {
                Text(text.isEmpty ? (placeholder ?? "") : text)
                    .font(DesignTokens.Typography.editorBody)
                    .foregroundStyle(
                        text.isEmpty ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                    .padding(DesignTokens.Spacing.md)
            }
            .frame(
                minWidth: DesignTokens.Spacing.xxl * 14,
                minHeight: DesignTokens.Spacing.xxl * 8
            )
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(DesignTokens.Colors.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .stroke(DesignTokens.Colors.cardBorder)
            )
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }

    private func footer(state: AIProposalReviewSheetState) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            Label("この内容は AWS Bedrock に送信されます", systemImage: "cloud")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityIdentifier("aiProposalTransferNotice")

            Spacer()

            Button(role: .cancel) {
                finishForDismiss()
                dismiss()
            } label: {
                Label("破棄", systemImage: "trash")
            }
            .accessibilityIdentifier("aiProposalDiscardButton")

            Button {
                session.apply()
                didFinishByExplicitAction = true
                dismiss()
            } label: {
                Label("適用", systemImage: "checkmark")
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!state.isApplyEnabled)
            .accessibilityIdentifier("aiProposalApplyButton")
        }
    }

    private func finishByCancel() {
        session.cancel()
        didFinishByExplicitAction = true
        dismiss()
    }

    private func finishForDismiss() {
        switch AIProposalReviewSheetState.dismissAction(for: session.phase) {
        case .cancel:
            session.cancel()
        case .discard:
            session.discard()
        }
        didFinishByExplicitAction = true
    }
}
