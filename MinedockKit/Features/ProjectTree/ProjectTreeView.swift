import SwiftUI

/// 左ペインのプロジェクトツリー（要件 2.1, 2.2, 2.5, 6.1）。
///
/// 表示ロジックのみを持ち、取得・状態管理は `ProjectTreeViewModel` に委譲する。
/// プロジェクト一覧の取得状態に応じてローディング/エラー/ツリーを切り替える。
struct ProjectTreeView: View {
    @ObservedObject var viewModel: ProjectTreeViewModel

    var body: some View {
        switch viewModel.projectsState {
        case .idle:
            placeholder("サーバーを選択してください")
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            List {
                ForEach(viewModel.rootNodes) { node in
                    ProjectNodeRow(node: node, viewModel: viewModel)
                }
            }
            .listStyle(.sidebar)
        case .error:
            placeholder("プロジェクトの読み込みに失敗しました")
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// プロジェクト 1 ノードの行。展開でチケット/Wiki を遅延取得する。
private struct ProjectNodeRow: View {
    @ObservedObject var node: ProjectNode
    let viewModel: ProjectTreeViewModel

    var body: some View {
        DisclosureGroup(isExpanded: expansionBinding) {
            // 子プロジェクト（下位階層）
            ForEach(node.children) { child in
                ProjectNodeRow(node: child, viewModel: viewModel)
            }
            issuesSection
            wikiSection
        } label: {
            Label(node.project.name, systemImage: "folder")
        }
    }

    private var expansionBinding: Binding<Bool> {
        Binding(
            get: { node.isExpanded },
            set: { expanded in
                if expanded {
                    Task { await viewModel.expand(projectId: node.project.id) }
                } else {
                    viewModel.collapse(projectId: node.project.id)
                }
            }
        )
    }

    @ViewBuilder
    private var issuesSection: some View {
        switch node.issuesState {
        case .idle:
            EmptyView()
        case .loading:
            loadingRow("チケットを読み込み中…")
        case .loaded(let page):
            ForEach(page.items) { issue in
                Label(issue.subject, systemImage: "doc.text")
                    .task {
                        await viewModel.loadNextPageIfNeeded(projectId: node.project.id, current: issue)
                    }
            }
        case .error:
            errorRow("チケットの取得に失敗しました")
        }
    }

    @ViewBuilder
    private var wikiSection: some View {
        switch node.wikiState {
        case .idle:
            EmptyView()
        case .loading:
            loadingRow("Wiki を読み込み中…")
        case .loaded(let summaries):
            ForEach(summaries) { wiki in
                Label(wiki.title, systemImage: "book")
            }
        case .error:
            errorRow("Wiki の取得に失敗しました")
        }
    }

    private func loadingRow(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func errorRow(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
    }
}
