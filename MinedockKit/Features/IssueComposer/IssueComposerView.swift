import SwiftUI

struct IssueComposerView: View {
    @ObservedObject var viewModel: IssueComposerViewModel
    /// 説明文欄で選択された AI アクションの提案セッション（提示中のみ保持）。
    @State private var descriptionProposalSession: AIProposalSession?

    var body: some View {
        Form {
            Section("作成先") {
                Text(viewModel.project.name)
            }

            AIDraftAssistSection(
                session: viewModel.draftAssistSession,
                isBusy: viewModel.saveState.isSaving
            )

            Section("チケット") {
                // macOS の grouped Form はラベル付き TextField の値を右寄せに描画するため、
                // ラベルを隠しプレースホルダ表示にして左寄せにする
                TextField("題名", text: $viewModel.draft.subject, prompt: Text("題名"))
                    .labelsHidden()
                    .font(DesignTokens.Typography.body)
                    .disabled(viewModel.saveState.isSaving)

                EditorPreviewContainer(
                    text: $viewModel.draft.description,
                    format: viewModel.contentFormat,
                    minHeight: 140,
                    expandDisabled: viewModel.saveState.isSaving,
                    onExpandedDirtyChanged: { viewModel.expandedEditorHasUnappliedChanges = $0 }
                ) {
                    TextEditor(text: $viewModel.draft.description)
                        .frame(minHeight: 140)
                        .editorFieldStyle()
                        .disabled(viewModel.saveState.isSaving)
                        .accessibilityIdentifier("composerDescriptionField")
                }

                // 説明文欄への AI アクション（校正/文体/言い換え）。AI OFF 時は自動的に非表示。
                AIAssistControls { action in
                    descriptionProposalSession = viewModel.makeDescriptionProposalSession(action: action)
                }
                .disabled(viewModel.saveState.isSaving)
            }

            Section("選択肢") {
                metadataContent
            }

            Section {
                if let validationMessage = viewModel.validationMessage {
                    MessageRow(validationMessage, severity: .warning)
                }

                if let blockMessage = viewModel.creationBlockMessage {
                    MessageRow(blockMessage, severity: .warning)
                }

                if let error = viewModel.saveState.error {
                    MessageRow(message(for: error), severity: .error)
                }

                if let warning = viewModel.duplicateWarning {
                    DuplicateWarningView(
                        state: warning,
                        onCreateAnyway: {
                            Task { await viewModel.confirmCreateDespiteDuplicates() }
                        },
                        onOpenExistingIssue: {
                            viewModel.openExistingIssueFromWarning()
                        },
                        onBack: {
                            viewModel.dismissDuplicateWarning()
                        }
                    )
                } else if viewModel.isCheckingDuplicates {
                    HStack(spacing: DesignTokens.Spacing.md) {
                        LoadingRow("重複チケットを確認中...")
                            .accessibilityIdentifier("duplicateDetectionIndicator")
                        Spacer(minLength: DesignTokens.Spacing.md)
                        Button {
                            viewModel.cancelDuplicateDetection()
                        } label: {
                            Label("中断", systemImage: "xmark.circle")
                        }
                        .accessibilityIdentifier("duplicateDetectionCancelButton")
                    }
                } else {
                    Button {
                        Task { await viewModel.requestCreate() }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.saveState.isSaving {
                                SavingIndicator()
                            } else {
                                Text(viewModel.saveState.error == nil ? "作成" : "再試行")
                            }
                            Spacer()
                        }
                    }
                    .disabled(!viewModel.isCreateActionAvailable)
                }
            }
        }
        .formStyle(.grouped)
        .padding(DesignTokens.Spacing.xl)
        .frame(minWidth: 480, minHeight: 520)
        .task {
            await viewModel.loadMetadata()
        }
        .onChange(of: viewModel.draft) { _ in
            viewModel.draftDidChange()
        }
        .sheet(isPresented: descriptionProposalPresented) {
            if let session = descriptionProposalSession {
                AIProposalReviewSheet(session: session)
            }
        }
    }

    private var descriptionProposalPresented: Binding<Bool> {
        Binding(
            get: { descriptionProposalSession != nil },
            set: { newValue in
                if !newValue {
                    descriptionProposalSession = nil
                }
            }
        )
    }

    @ViewBuilder
    private var metadataContent: some View {
        switch viewModel.metadataState {
        case .idle:
            Button("選択肢を取得") {
                Task { await viewModel.loadMetadata() }
            }
        case .loading:
            LoadingRow("選択肢を読み込み中...")
        case .error(let error):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                MessageRow(message(for: error), severity: .error)
                Button("再試行") {
                    Task { await viewModel.loadMetadata() }
                }
            }
        case .loaded(let metadata):
            loadedMetadataContent(metadata)
        }
    }

    @ViewBuilder
    private func loadedMetadataContent(_ metadata: IssueCreationMetadata) -> some View {
        if metadata.trackers.isEmpty {
            MessageRow(
                "このプロジェクトではトラッカーが利用できません。",
                severity: .warning
            )
        } else {
            Picker("トラッカー", selection: $viewModel.draft.trackerId) {
                ForEach(metadata.trackers) { tracker in
                    Text(tracker.name).tag(Int?.some(tracker.id))
                }
            }
            .disabled(!viewModel.canEditSelections)
        }

        if metadata.priorities.isEmpty {
            MessageRow(
                "優先度の選択肢がありません。",
                severity: .warning
            )
        } else {
            Picker("優先度", selection: $viewModel.draft.priorityId) {
                ForEach(metadata.priorities) { priority in
                    Text(priority.name).tag(Int?.some(priority.id))
                }
            }
            .disabled(!viewModel.canEditSelections)
        }
    }

    private func message(for error: AppError) -> String {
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

/// AI 下書き支援欄（短い記述 → 件名・説明文を生成）。AI ON のときのみ表示する（要件 1.5, 7.1）。
private struct AIDraftAssistSection: View {
    @EnvironmentObject private var settingsController: AISettingsController
    @ObservedObject var session: IssueDraftAssistSession
    /// チケット作成の保存中は入力・生成を無効化する。
    let isBusy: Bool

    var body: some View {
        if settingsController.isEnabled {
            Section("AI 下書き支援") {
                // ラベル付き TextField の右寄せを避けるためラベルを隠しプレースホルダにする
                TextField(
                    "短い記述",
                    text: $session.brief,
                    prompt: Text("実現したいことを短く記述")
                )
                .labelsHidden()
                .font(DesignTokens.Typography.body)
                .disabled(isBusy || isStreaming)
                .accessibilityIdentifier("aiDraftBriefField")

                HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
                    Label("この内容は AWS Bedrock に送信されます", systemImage: "cloud")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .accessibilityIdentifier("aiDraftTransferNotice")

                    Spacer()

                    Button {
                        Task { await session.generate() }
                    } label: {
                        Label(regenerationLabel, systemImage: "sparkles")
                    }
                    .disabled(isBusy || isStreaming)
                    .accessibilityIdentifier("aiDraftGenerateButton")
                }

                if isStreaming {
                    HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DesignTokens.Colors.accent)
                        Text("受信中")
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)

                        Spacer()

                        Button {
                            session.cancel()
                        } label: {
                            Label("中断", systemImage: "xmark.circle")
                        }
                        .accessibilityIdentifier("aiDraftCancelButton")
                    }
                }

                if let previewText {
                    Text(previewText.isEmpty ? "受信中..." : previewText)
                        .font(DesignTokens.Typography.editorBody)
                        .foregroundStyle(
                            previewText.isEmpty
                                ? DesignTokens.Colors.textSecondary
                                : DesignTokens.Colors.textPrimary
                        )
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("aiDraftPreviewText")
                }

                if isCompleted {
                    HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
                        Spacer()

                        Button(role: .cancel) {
                            session.discard()
                        } label: {
                            Label("破棄", systemImage: "trash")
                        }
                        .accessibilityIdentifier("aiDraftDiscardButton")

                        Button {
                            session.apply()
                        } label: {
                            Label("適用", systemImage: "checkmark")
                        }
                        .accessibilityIdentifier("aiDraftApplyButton")
                    }
                }

                if let errorMessage {
                    MessageRow(errorMessage, severity: .error)
                        .accessibilityIdentifier("aiDraftErrorMessage")
                }

                if let validationMessage = session.validationMessage {
                    MessageRow(validationMessage, severity: .warning)
                        .accessibilityIdentifier("aiDraftValidationMessage")
                }
            }
        }
    }

    private var regenerationLabel: String {
        (isCompleted || errorMessage != nil) ? "再生成" : "生成"
    }

    private var isStreaming: Bool {
        if case .streaming = session.phase { return true }
        return false
    }

    private var isCompleted: Bool {
        if case .completed = session.phase { return true }
        return false
    }

    private var previewText: String? {
        switch session.phase {
        case .streaming(let partial):
            return partial
        case .completed(let text):
            return text
        case .idle, .failed:
            return nil
        }
    }

    private var errorMessage: String? {
        guard case .failed(let error) = session.phase else { return nil }
        return AIErrorText.message(for: error)
    }
}
