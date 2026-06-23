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
        VStack(spacing: 0) {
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

            Divider()

            Button {
                isPresentingEditor = true
            } label: {
                Label("サーバーを追加", systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(8)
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
        HStack {
            Image(systemName: isActive ? "circle.inset.filled" : "circle")
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .fontWeight(isActive ? .semibold : .regular)
                Text(server.baseURL.host ?? server.baseURL.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(formatLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var formatLabel: String {
        switch server.contentFormat {
        case .markdown: return "MD"
        case .textile: return "TX"
        }
    }
}
