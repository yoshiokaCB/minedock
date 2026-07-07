import SwiftUI

/// サーバー一覧とアクティブ切替・削除を提供するサイドバー（要件 1.1, 1.3, 1.5）。
///
/// 表示専用: 選択・削除・新規登録のトリガーのみを担い、調停は `ServerViewModel` に委譲する。
struct ServerSidebarView: View {
    @ObservedObject var viewModel: ServerViewModel

    /// サーバー選択時のハンドラ。シェルが `AppCoordinator.selectServer`（ツリー起動含む）へ接続する。
    var onSelectServer: (ServerID) -> Void = { _ in }

    @State private var isPresentingEditor = false

    var body: some View {
        VStack(spacing: CGFloat.zero) {
            List {
                Section("サーバー") {
                    ForEach(viewModel.servers) { server in
                        ServerRow(
                            server: server,
                            isActive: viewModel.activeContext?.serverId == server.id
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSelectServer(server.id)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                Task { await viewModel.deleteServer(server.id) }
                            } label: {
                                Label("削除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider()

            Button {
                isPresentingEditor = true
            } label: {
                Label("サーバーを追加", systemImage: "plus")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(DesignTokens.Spacing.md)
        }
        .sheet(isPresented: $isPresentingEditor) {
            ServerEditView(viewModel: viewModel) {
                isPresentingEditor = false
            }
        }
    }
}

/// 単一サーバー行の表示。
private struct ServerRow: View {
    let server: RedmineServer
    let isActive: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Image(systemName: isActive ? "circle.inset.filled" : "circle")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isActive ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                Text(server.name)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(server.baseURL.host ?? server.baseURL.absoluteString)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            Spacer(minLength: DesignTokens.Spacing.md)
            Text(formatLabel)
                .font(DesignTokens.Typography.chipLabel)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.vertical, DesignTokens.Spacing.xs)
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                        .fill(DesignTokens.Colors.chipNeutralBackground)
                )
        }
        .padding(.vertical, DesignTokens.Spacing.sm)
        .padding(.horizontal, DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isActive {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(DesignTokens.Colors.accentMuted)
            }
        }
    }

    private var formatLabel: String {
        switch server.contentFormat {
        case .markdown: return "MD"
        case .textile: return "TX"
        }
    }
}
