import SwiftUI

/// サーバー登録フォーム（要件 1.1, 1.2, 1.4, 1.6）。
///
/// 表示専用: 入力収集と保存トリガーのみを担い、接続テスト・永続化のロジックは `ServerViewModel` に委譲する。
struct ServerEditView: View {
    @ObservedObject var viewModel: ServerViewModel

    @State private var name: String = ""
    @State private var urlString: String = ""
    @State private var apiKey: String = ""
    @State private var contentFormat: ContentFormat = .markdown

    /// 保存完了時のクローズ等に使う任意コールバック。
    var onSaved: (() -> Void)?

    var body: some View {
        Form {
            Section("接続情報") {
                TextField("名前", text: $name)
                    .accessibilityIdentifier("serverNameField")
                TextField("ベース URL", text: $urlString)
                    .textContentType(.URL)
                    .accessibilityIdentifier("serverURLField")
                SecureField("API キー", text: $apiKey)
                    .accessibilityIdentifier("serverAPIKeyField")
            }

            Section("本文記法") {
                Picker("記法", selection: $contentFormat) {
                    ForEach(ContentFormat.allCases, id: \.self) { format in
                        Text(displayName(for: format)).tag(format)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let warning = viewModel.warning {
                MessageRow(warning, severity: .warning)
            }

            if let error = viewModel.saveState.error {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                    MessageRow(message(for: error), severity: .error)
                    Button("再試行") {
                        Task { await viewModel.retrySave() }
                    }
                }
            }

            Section {
                Button {
                    Task {
                        await viewModel.save(draft: currentDraft)
                        if viewModel.saveState.error == nil {
                            onSaved?()
                        }
                    }
                } label: {
                    if viewModel.saveState.isLoading {
                        SavingIndicator()
                    } else {
                        Label("接続テストして保存", systemImage: "checkmark.circle")
                            .foregroundStyle(DesignTokens.Colors.accent)
                    }
                }
                .disabled(viewModel.saveState.isLoading)
                .accessibilityIdentifier("serverSaveButton")
            }
        }
        .formStyle(.grouped)
        .padding(DesignTokens.Spacing.xl)
        .frame(minWidth: 360)
    }

    private var currentDraft: ServerDraft {
        ServerDraft(
            name: name,
            urlString: urlString,
            apiKey: apiKey,
            contentFormat: contentFormat
        )
    }

    private func displayName(for format: ContentFormat) -> String {
        switch format {
        case .markdown: return "Markdown"
        case .textile: return "Textile"
        }
    }

    private func message(for error: AppError) -> String {
        switch error {
        case .unauthorized: return "API キーが無効です。"
        case .notFound: return "リソースが見つかりません。"
        case .validation(let detail): return detail
        case .unsupported(let detail): return detail
        case .network(let detail): return "ネットワークエラー: \(detail)"
        case .server(let code): return "サーバーエラー (\(code))。"
        case .decoding: return "レスポンスの解析に失敗しました。"
        case .keychain(let detail): return "Keychain エラー: \(detail)"
        case .unknown(let detail): return detail
        }
    }
}
