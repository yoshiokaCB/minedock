import SwiftUI

struct IssueComposerView: View {
    @ObservedObject var viewModel: IssueComposerViewModel

    var body: some View {
        Form {
            Section("作成先") {
                Text(viewModel.project.name)
            }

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

                Button {
                    Task { await viewModel.create() }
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
        .formStyle(.grouped)
        .padding(DesignTokens.Spacing.xl)
        .frame(minWidth: 480, minHeight: 520)
        .task {
            await viewModel.loadMetadata()
        }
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
