import MarkdownUI
import SwiftUI

struct ProjectSummaryPanelState: Equatable {
    let resultText: String
    let isStreaming: Bool
    let isCompleted: Bool
    let isProcessing: Bool
    let errorMessage: String?
    let canRetry: Bool
    let validationMessage: String?

    init(
        phase: AIResponsePhase,
        aggregateState: LoadState<ProjectIssueAggregate>,
        validationMessage: String?
    ) {
        self.validationMessage = validationMessage

        switch phase {
        case .idle:
            resultText = ""
            isStreaming = false
            isCompleted = false
        case .streaming(let partial):
            resultText = partial
            isStreaming = true
            isCompleted = false
        case .completed(let text):
            resultText = text
            isStreaming = false
            isCompleted = true
        case .failed:
            resultText = ""
            isStreaming = false
            isCompleted = false
        }

        let isLoadingAggregate = aggregateState.isLoading
        isProcessing = isLoadingAggregate || isStreaming

        if case .error(let error) = aggregateState {
            errorMessage = Self.message(for: error)
            canRetry = Self.isRetryable(error)
        } else if case .failed(let error) = phase {
            errorMessage = AIErrorText.message(for: error)
            canRetry = AIErrorText.isRetryable(error)
        } else {
            errorMessage = nil
            canRetry = false
        }
    }

    var showsInitialRunButton: Bool {
        !isProcessing && !isCompleted && errorMessage == nil && validationMessage == nil
    }

    private static func message(for error: AppError) -> String {
        switch error {
        case .unauthorized: return "Redmine の認証に失敗しました。"
        case .notFound: return "対象プロジェクトが見つかりません。"
        case .server(let code): return "Redmine サーバーでエラーが発生しました（\(code)）。"
        case .validation(let detail), .unsupported(let detail), .network(let detail),
             .decoding(let detail), .keychain(let detail), .unknown(let detail): return detail
        }
    }

    private static func isRetryable(_ error: AppError) -> Bool {
        switch error {
        case .network, .server, .unknown: return true
        case .unauthorized, .notFound, .validation, .unsupported, .decoding, .keychain: return false
        }
    }
}

/// プロジェクト集約を逐次表示し、完了後だけ Markdown として描画するシート内容。
struct ProjectSummaryPanel: View {
    @EnvironmentObject private var settingsController: AISettingsController
    @ObservedObject var session: ProjectSummarySession

    var body: some View {
        if settingsController.isEnabled {
            let state = ProjectSummaryPanelState(
                phase: session.phase,
                aggregateState: session.aggregateState,
                validationMessage: session.validationMessage
            )
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xl) {
                Label("プロジェクトサマリー", systemImage: "sparkles")
                    .font(DesignTokens.Typography.pageTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)

                Label("プロジェクトの集約情報は AWS Bedrock に送信されます", systemImage: "cloud")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)

                MessageRow(
                    "ステータス分布は、更新日時が新しい最新100件のチケットを基準にしています。",
                    severity: .info
                )
                .accessibilityIdentifier("projectSummaryHundredIssueNote")

                if state.showsInitialRunButton {
                    Button {
                        run()
                    } label: {
                        Label("サマリーを生成", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("projectSummaryRunButton")
                }

                if state.isProcessing {
                    HStack(spacing: DesignTokens.Spacing.md) {
                        LoadingRow(state.isStreaming ? "サマリーを生成中..." : "チケットを集計中...")
                            .accessibilityIdentifier("projectSummaryProgress")
                        Spacer(minLength: DesignTokens.Spacing.md)
                        Button {
                            session.cancel()
                        } label: {
                            Label("中断", systemImage: "xmark.circle")
                        }
                        .accessibilityIdentifier("projectSummaryCancelButton")
                    }
                }

                if let validationMessage = state.validationMessage {
                    MessageRow(validationMessage, severity: .warning)
                        .accessibilityIdentifier("projectSummaryValidationMessage")
                }

                if let errorMessage = state.errorMessage {
                    HStack(spacing: DesignTokens.Spacing.md) {
                        MessageRow(errorMessage, severity: .error)
                            .accessibilityIdentifier("projectSummaryErrorMessage")
                        if state.canRetry {
                            Button {
                                run()
                            } label: {
                                Label("再試行", systemImage: "arrow.clockwise")
                            }
                            .accessibilityIdentifier("projectSummaryRetryButton")
                        }
                    }
                }

                if state.isStreaming && !state.resultText.isEmpty {
                    ScrollView {
                        Text(state.resultText)
                            .font(DesignTokens.Typography.body)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .textSelection(.enabled)
                    }
                    .accessibilityIdentifier("projectSummaryStreamingText")
                } else if state.isCompleted {
                    ScrollView {
                        Markdown(state.resultText)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .textSelection(.enabled)
                    }
                    .accessibilityIdentifier("projectSummaryMarkdown")
                }
            }
            .padding(DesignTokens.Spacing.xl)
            .frame(
                minWidth: DesignTokens.Spacing.xxl * 26,
                minHeight: DesignTokens.Spacing.xxl * 20
            )
        }
    }

    private func run() {
        Task { await session.run() }
    }
}
