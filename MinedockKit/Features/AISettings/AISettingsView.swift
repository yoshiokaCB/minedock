import SwiftUI

/// AI 設定画面。表示と確認ダイアログのみを担う。
struct AISettingsView: View {
    @ObservedObject var viewModel: AISettingsViewModel
    @State private var isDeleteCredentialConfirmationPresented = false

    private let bedrockRegions = [
        "us-east-1",
        "us-west-2",
        "ap-northeast-1",
        "ap-southeast-1",
        "ap-southeast-2",
        "eu-central-1",
        "eu-west-1",
    ]

    var body: some View {
        Form {
            Section {
                Toggle(isOn: enabledBinding) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                        Text("AI 入力支援")
                            .font(DesignTokens.Typography.sectionHeader)
                        Text("有効化すると、明示的に操作した内容のみ AWS Bedrock へ送信します。")
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                .accessibilityIdentifier("aiSettingsEnabledToggle")
            }

            Section("モデル") {
                labeledField("モデル ID") {
                    TextField(
                        text: $viewModel.modelIdInput,
                        prompt: Text("anthropic.claude-3-5-sonnet-20240620-v1:0")
                    ) {
                        Text("モデル ID")
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("aiSettingsModelIdField")
                }

                labeledField("リージョン") {
                    HStack(spacing: DesignTokens.Spacing.md) {
                        TextField(
                            text: $viewModel.regionInput,
                            prompt: Text("ap-northeast-1")
                        ) {
                            Text("リージョン")
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("aiSettingsRegionField")

                        Menu {
                            ForEach(bedrockRegions, id: \.self) { region in
                                Button(region) {
                                    viewModel.regionInput = region
                                }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .help("リージョン候補")
                    }
                }

                Button {
                    viewModel.saveModelAndRegion()
                } label: {
                    Label("モデル設定を保存", systemImage: "square.and.arrow.down")
                }
                .disabled(!viewModel.isModelAndRegionSaveEnabled)
                .accessibilityIdentifier("aiSettingsSaveModelRegionButton")
            }

            Section("AWS 認証情報") {
                if viewModel.hasCredential {
                    MessageRow("認証情報は設定済みです。秘密情報は表示されません。", severity: .info)
                }

                labeledField("アクセスキー ID") {
                    SecureField(
                        text: $viewModel.accessKeyIdInput,
                        prompt: Text(viewModel.hasCredential ? "更新する場合のみ入力" : "AKIA...")
                    ) {
                        Text("アクセスキー ID")
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("aiSettingsAccessKeyIdField")
                }

                labeledField("シークレットアクセスキー") {
                    SecureField(
                        text: $viewModel.secretAccessKeyInput,
                        prompt: Text(viewModel.hasCredential ? "設定済み（更新する場合のみ入力）" : "シークレットアクセスキー")
                    ) {
                        Text("シークレットアクセスキー")
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("aiSettingsSecretAccessKeyField")
                }

                labeledField("セッショントークン") {
                    SecureField(
                        text: $viewModel.sessionTokenInput,
                        prompt: Text("任意")
                    ) {
                        Text("セッショントークン")
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("aiSettingsSessionTokenField")
                }

                HStack(spacing: DesignTokens.Spacing.md) {
                    Button {
                        viewModel.saveCredential()
                    } label: {
                        Label(
                            viewModel.hasCredential ? "認証情報を更新" : "認証情報を保存",
                            systemImage: "key"
                        )
                    }
                    .disabled(!viewModel.isCredentialSaveEnabled)
                    .accessibilityIdentifier("aiSettingsSaveCredentialButton")

                    Button {
                        Task { await viewModel.verifyConnection() }
                    } label: {
                        if viewModel.verifyState.isVerifying {
                            HStack(spacing: DesignTokens.Spacing.sm) {
                                SavingIndicator()
                                Text("疎通確認中")
                            }
                        } else {
                            Label("疎通確認", systemImage: "checkmark.seal")
                        }
                    }
                    .disabled(viewModel.verifyState.isVerifying)
                    .accessibilityIdentifier("aiSettingsVerifyConnectionButton")

                    if viewModel.hasCredential {
                        Button(role: .destructive) {
                            isDeleteCredentialConfirmationPresented = true
                        } label: {
                            Label("削除", systemImage: "trash")
                        }
                        .accessibilityIdentifier("aiSettingsDeleteCredentialButton")
                    }
                }
            }

            if let feedbackMessage = viewModel.feedbackMessage {
                MessageRow(feedbackMessage, severity: feedbackSeverity)
                    .accessibilityIdentifier("aiSettingsFeedbackMessage")
            }
        }
        .formStyle(.grouped)
        .padding(DesignTokens.Spacing.xl)
        .confirmationDialog(
            "AI 入力支援を有効にしますか？",
            isPresented: $viewModel.isConsentDialogPresented,
            titleVisibility: .visible
        ) {
            Button("同意して有効化") {
                viewModel.confirmConsent()
            }
            .accessibilityIdentifier("aiSettingsConsentAcceptButton")

            Button("同意しない", role: .cancel) {}
                .accessibilityIdentifier("aiSettingsConsentCancelButton")
        } message: {
            Text("チケット本文・コメントなど、あなたが AI 支援で明示的に選択した内容は AWS Bedrock に送信されます。")
        }
        .confirmationDialog(
            "認証情報を削除しますか？",
            isPresented: $isDeleteCredentialConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("削除", role: .destructive) {
                viewModel.deleteCredential()
            }
            .accessibilityIdentifier("aiSettingsConfirmDeleteCredentialButton")

            Button("キャンセル", role: .cancel) {}
                .accessibilityIdentifier("aiSettingsCancelDeleteCredentialButton")
        } message: {
            Text(deleteCredentialConfirmationMessage)
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isEnabled },
            set: { viewModel.toggleEnabled($0) }
        )
    }

    private var feedbackSeverity: MessageRow.Severity {
        switch viewModel.feedbackSeverity {
        case .info:
            return .info
        case .warning:
            return .warning
        case .error:
            return .error
        }
    }

    private var deleteCredentialConfirmationMessage: String {
        if viewModel.isEnabled {
            return "削除すると AI 入力支援は自動で OFF になります。削除後に再度有効化するには認証情報を保存してください。"
        }
        return "保存済みの AWS 認証情報を削除します。削除後に再度有効化するには認証情報を保存してください。"
    }

    private func labeledField<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(title)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            content()
        }
    }
}

/// アプリターゲットから Settings scene に配置する薄いコンテナ。
public struct AppSettingsView: View {
    @StateObject private var viewModel: AISettingsViewModel

    @MainActor
    public init() {
        let environment = AIEnvironment.shared
        _viewModel = StateObject(
            wrappedValue: AISettingsViewModel(
                settingsController: environment.settings,
                aiService: environment.service
            )
        )
    }

    init(viewModel: AISettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    public var body: some View {
        AISettingsView(viewModel: viewModel)
    }
}
