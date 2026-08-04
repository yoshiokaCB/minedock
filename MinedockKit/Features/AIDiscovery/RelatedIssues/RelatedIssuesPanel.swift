import SwiftUI

struct RelatedIssuesPanelState: Equatable {
    let items: [RelatedIssueItem]
    let isProcessing: Bool
    let isEmpty: Bool
    let errorMessage: String?
    let canRetry: Bool

    init(phase: RelatedIssuesPhase) {
        switch phase {
        case .idle:
            items = []
            isProcessing = false
            isEmpty = false
            errorMessage = nil
            canRetry = false
        case .searchingCandidates, .ranking:
            items = []
            isProcessing = true
            isEmpty = false
            errorMessage = nil
            canRetry = false
        case .loaded(let items):
            self.items = items
            isProcessing = false
            isEmpty = false
            errorMessage = nil
            canRetry = false
        case .empty:
            items = []
            isProcessing = false
            isEmpty = true
            errorMessage = nil
            canRetry = false
        case .failed(let message, let isRetryable):
            items = []
            isProcessing = false
            isEmpty = false
            errorMessage = message
            canRetry = isRetryable
        }
    }

    var showsRunButton: Bool {
        !isProcessing && items.isEmpty && !isEmpty && errorMessage == nil
    }
}

/// チケット詳細内で明示実行する、折りたたみ式の関連チケットパネル。
struct RelatedIssuesPanel: View {
    @EnvironmentObject private var settingsController: AISettingsController
    @ObservedObject var session: RelatedIssuesSession
    @State private var isExpanded = false

    var body: some View {
        if settingsController.isEnabled {
            DisclosureGroup(isExpanded: $isExpanded) {
                content(state: RelatedIssuesPanelState(phase: session.phase))
                    .padding(.top, DesignTokens.Spacing.lg)
            } label: {
                Label("関連チケット", systemImage: "link")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            .padding(DesignTokens.Spacing.xl)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.large, style: .continuous)
                    .fill(DesignTokens.Colors.accentMuted)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.large, style: .continuous)
                    .stroke(DesignTokens.Colors.accent.opacity(0.4))
            )
            .accessibilityIdentifier("relatedIssuesPanel")
        }
    }

    @ViewBuilder
    private func content(state: RelatedIssuesPanelState) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            Label("チケットの題名と説明文が AWS Bedrock に送信されます", systemImage: "cloud")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            if state.showsRunButton {
                Button {
                    Task { await session.run() }
                } label: {
                    Label("関連チケットを探す", systemImage: "sparkles")
                }
                .accessibilityIdentifier("relatedIssuesRunButton")
            }

            if state.isProcessing {
                HStack(spacing: DesignTokens.Spacing.md) {
                    LoadingRow("関連チケットを分析中...")
                    Spacer(minLength: DesignTokens.Spacing.md)
                    Button {
                        session.cancel()
                    } label: {
                        Label("中断", systemImage: "xmark.circle")
                    }
                    .accessibilityIdentifier("relatedIssuesCancelButton")
                }
            }

            if state.isEmpty {
                MessageRow("関連チケットは見つかりませんでした。", severity: .info)
                    .accessibilityIdentifier("relatedIssuesEmptyMessage")
            }

            if let errorMessage = state.errorMessage {
                HStack(spacing: DesignTokens.Spacing.md) {
                    MessageRow(errorMessage, severity: .error)
                        .accessibilityIdentifier("relatedIssuesErrorMessage")
                    if state.canRetry {
                        Button {
                            Task { await session.run() }
                        } label: {
                            Label("再試行", systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("relatedIssuesRetryButton")
                    }
                }
            }

            ForEach(state.items) { item in
                Button {
                    session.select(item)
                } label: {
                    Card {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                            Text(item.candidate.title)
                                .font(DesignTokens.Typography.body.weight(.semibold))
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ChipView(
                                text: "関連度 \(item.score)%",
                                systemImage: "chart.bar.fill",
                                tone: .accent
                            )
                            Text(item.reason)
                                .font(DesignTokens.Typography.body)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("relatedIssue-\(item.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
