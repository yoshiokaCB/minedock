import SwiftUI

/// 差分要約の範囲ピッカーの選択肢。`UpdateRange`（Date を伴う）を
/// Picker で扱えるよう Hashable な列挙へ写像し、変換ロジックを単体検証可能にする。
enum SummaryRangeOption: String, CaseIterable, Identifiable, Hashable {
    case sinceLastViewed
    case last5
    case last10
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sinceLastViewed:
            return "前回閲覧以降"
        case .last5:
            return "直近5件"
        case .last10:
            return "直近10件"
        case .all:
            return "すべて"
        }
    }

    /// 選択肢と前回閲覧時点から差分要約の対象範囲を組み立てる。
    func updateRange(previousViewedAt: Date?) -> UpdateRange {
        switch self {
        case .sinceLastViewed:
            return .sinceLastViewed(previousViewedAt)
        case .last5:
            return .lastJournals(5)
        case .last10:
            return .lastJournals(10)
        case .all:
            return .all
        }
    }
}

/// 要約パネルの表示状態。`phase` から算出し、View 本体に閉じ込めず単体検証できる形にする。
struct AISummaryPanelState: Equatable {
    /// ストリーミング中の逐次テキスト、または完了テキスト（それ以外は空）。
    let resultText: String
    /// ストリーミング（受信）中か。
    let isStreaming: Bool
    /// 結果テキスト領域を表示するか。
    let showsResult: Bool
    /// パネルを閉じる（clear）操作を提示するか（結果ありまたは失敗時）。
    let canClear: Bool
    /// 分類済みのエラーメッセージ（失敗時のみ）。
    let errorMessage: String?
    /// 再試行ボタンを提示するか。
    let isRetryEnabled: Bool
    /// 入力ガード等の案内メッセージ。
    let validationMessage: String?

    init(phase: AIResponsePhase, validationMessage: String?) {
        self.resultText = Self.resultText(for: phase)
        self.isStreaming = Self.isStreaming(phase)
        self.showsResult = !Self.resultText(for: phase).isEmpty
        self.canClear = Self.canClear(phase)
        self.errorMessage = Self.errorMessage(for: phase)
        self.isRetryEnabled = Self.isRetryEnabled(phase)
        self.validationMessage = validationMessage
    }

    /// 実行操作（要約/差分要約）を無効化するか（受信中は多重実行を防ぐ）。
    var isRunDisabled: Bool { isStreaming }

    private static func resultText(for phase: AIResponsePhase) -> String {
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

    private static func canClear(_ phase: AIResponsePhase) -> Bool {
        switch phase {
        case .completed, .failed:
            return true
        case .idle, .streaming:
            return false
        }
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

/// チケット詳細の説明文カード上部に置く AI 要約専用カード。
///
/// チケット本文と視覚的に区別できるアクセント面のカードで、要約/差分要約の実行・
/// 範囲指定・ストリーミング表示・中断・分類別エラー/再試行・結果破棄を内包する。
/// AI OFF 時はカード・アクションとも非表示（1.5）。要約はセッションが非同期に処理し、
/// パネルはインライン表示のため既存の編集/閲覧操作をブロックしない（9.8）。
struct AISummaryPanel: View {
    @EnvironmentObject private var settingsController: AISettingsController
    @ObservedObject var session: IssueSummarySession

    /// 差分要約「前回閲覧以降」の起点（今回オープン直前の閲覧時点）。
    let previousViewedAt: Date?

    @State private var rangeOption: SummaryRangeOption = .sinceLastViewed
    /// 再試行時に再実行するため直近の実行モードを保持する。
    @State private var lastMode: SummaryMode?

    var body: some View {
        // AI OFF 時はパネル・実行アクションとも非表示にする（1.5）。
        if settingsController.isEnabled {
            panel(
                state: AISummaryPanelState(
                    phase: session.phase,
                    validationMessage: session.validationMessage
                )
            )
        }
    }

    private func panel(state: AISummaryPanelState) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            header(state: state)
            transferNotice
            controls(state: state)

            if state.isStreaming {
                streamingRow
            }

            if let validationMessage = state.validationMessage {
                MessageRow(validationMessage, severity: .warning)
                    .accessibilityIdentifier("aiSummaryValidationMessage")
            }

            if let errorMessage = state.errorMessage {
                errorRow(errorMessage, isRetryEnabled: state.isRetryEnabled)
            }

            if state.showsResult {
                resultView(state.resultText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.xl)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.large, style: .continuous)
                .fill(DesignTokens.Colors.accentMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.large, style: .continuous)
                .stroke(DesignTokens.Colors.accent.opacity(0.4))
        )
        .accessibilityIdentifier("aiSummaryPanel")
    }

    private func header(state: AISummaryPanelState) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            Label("AI 要約", systemImage: "sparkles")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Spacer(minLength: DesignTokens.Spacing.md)

            if state.canClear {
                Button {
                    session.clear()
                } label: {
                    Label("閉じる", systemImage: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(DesignTokens.Colors.accent)
                .accessibilityIdentifier("aiSummaryClearButton")
            }
        }
    }

    private var transferNotice: some View {
        Label("この内容は AWS Bedrock に送信されます", systemImage: "cloud")
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .accessibilityIdentifier("aiSummaryTransferNotice")
    }

    private func controls(state: AISummaryPanelState) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            Button {
                run(.fullSummary)
            } label: {
                Label("チケットを要約", systemImage: "doc.text")
            }
            .disabled(state.isRunDisabled)
            .accessibilityIdentifier("aiSummaryRunButton")

            Divider()
                .frame(height: DesignTokens.Spacing.xl)

            Picker("要約範囲", selection: $rangeOption) {
                ForEach(SummaryRangeOption.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(state.isRunDisabled)
            .accessibilityIdentifier("aiSummaryRangePicker")

            Button {
                run(.updates(rangeOption.updateRange(previousViewedAt: previousViewedAt)))
            } label: {
                Label("更新差分を要約", systemImage: "arrow.triangle.branch")
            }
            .disabled(state.isRunDisabled)
            .accessibilityIdentifier("aiSummaryUpdatesButton")
        }
    }

    private var streamingRow: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                ProgressView()
                    .controlSize(.small)
                    .tint(DesignTokens.Colors.accent)
                Text("要約を生成中")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .accessibilityIdentifier("aiSummaryStreamingIndicator")

            Spacer(minLength: DesignTokens.Spacing.md)

            Button {
                session.cancel()
            } label: {
                Label("中断", systemImage: "xmark.circle")
            }
            .accessibilityIdentifier("aiSummaryCancelButton")
        }
    }

    private func errorRow(_ message: String, isRetryEnabled: Bool) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            MessageRow(message, severity: .error)
                .accessibilityIdentifier("aiSummaryErrorMessage")

            if isRetryEnabled {
                Button {
                    retry()
                } label: {
                    Label("再試行", systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("aiSummaryRetryButton")
            }
        }
    }

    private func resultView(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text("要約結果")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            ScrollView {
                Text(text)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                    .padding(DesignTokens.Spacing.md)
            }
            .frame(minHeight: DesignTokens.Spacing.xxl * 4, maxHeight: DesignTokens.Spacing.xxl * 10)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(DesignTokens.Colors.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .stroke(DesignTokens.Colors.cardBorder)
            )
            .accessibilityIdentifier("aiSummaryResultText")
        }
    }

    private func run(_ mode: SummaryMode) {
        lastMode = mode
        Task { await session.run(mode) }
    }

    private func retry() {
        guard let lastMode else { return }
        Task { await session.run(lastMode) }
    }
}
