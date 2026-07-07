import SwiftUI

/// 左ペインのプロジェクトツリー（要件 2.1, 2.2, 2.5, 6.1）。
///
/// 表示ロジックのみを持ち、取得・状態管理は `ProjectTreeViewModel` に委譲する。
/// プロジェクト一覧の取得状態に応じてローディング/エラー/ツリーを切り替える。
struct ProjectTreeView: View {
    @ObservedObject var viewModel: ProjectTreeViewModel

    /// チケット選択時のハンドラ（中央ペインで開く）。
    var onOpenIssue: (Int) -> Void = { _ in }
    /// Wiki 選択時のハンドラ（プロジェクト識別子 + ページタイトル）。
    var onOpenWiki: (String, String) -> Void = { _, _ in }
    /// プロジェクト行操作時のハンドラ（最後に操作したプロジェクト追跡）。
    var onSelectProject: (Project) -> Void = { _ in }
    /// プロジェクト指定のチケット新規作成ハンドラ。
    var onCreateIssue: (Project) -> Void = { _ in }

    var body: some View {
        switch viewModel.projectsState {
        case .idle:
            placeholder("サーバーを選択してください")
        case .loading:
            ProgressView()
                .controlSize(.small)
                .tint(DesignTokens.Colors.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            List {
                ForEach(viewModel.rootNodes) { node in
                    ProjectNodeRow(
                        node: node,
                        viewModel: viewModel,
                        onOpenIssue: onOpenIssue,
                        onOpenWiki: onOpenWiki,
                        onSelectProject: onSelectProject,
                        onCreateIssue: onCreateIssue
                    )
                }
            }
            .listStyle(.sidebar)
        case .error:
            placeholder("プロジェクトの読み込みに失敗しました")
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// プロジェクト 1 ノードの行。展開でチケット/Wiki を遅延取得する。
private struct ProjectNodeRow: View {
    @ObservedObject var node: ProjectNode
    let viewModel: ProjectTreeViewModel
    let onOpenIssue: (Int) -> Void
    let onOpenWiki: (String, String) -> Void
    let onSelectProject: (Project) -> Void
    let onCreateIssue: (Project) -> Void

    var body: some View {
        DisclosureGroup(isExpanded: expansionBinding) {
            // 子プロジェクト（下位階層）
            ForEach(node.children) { child in
                ProjectNodeRow(
                    node: child,
                    viewModel: viewModel,
                    onOpenIssue: onOpenIssue,
                    onOpenWiki: onOpenWiki,
                    onSelectProject: onSelectProject,
                    onCreateIssue: onCreateIssue
                )
            }
            issuesSection
            wikiSection
        } label: {
            Label(node.project.name, systemImage: "folder")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .padding(.vertical, DesignTokens.Spacing.sm)
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .contextMenu {
                    Button("新しいチケット") {
                        onCreateIssue(node.project)
                    }
                    .buttonStyle(.plain)
                }
                .simultaneousGesture(
                    TapGesture().onEnded {
                        onSelectProject(node.project)
                    }
                )
        }
    }

    private var expansionBinding: Binding<Bool> {
        Binding(
            get: { node.isExpanded },
            set: { expanded in
                onSelectProject(node.project)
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
                Button {
                    onOpenIssue(issue.id)
                } label: {
                    Label(issue.subject, systemImage: "doc.text")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DesignTokens.Spacing.sm)
                        .padding(.horizontal, DesignTokens.Spacing.sm)
                }
                .buttonStyle(.plain)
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
                Button {
                    onOpenWiki(node.project.identifier, wiki.title)
                } label: {
                    Label(wiki.title, systemImage: "book")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DesignTokens.Spacing.sm)
                        .padding(.horizontal, DesignTokens.Spacing.sm)
                }
                .buttonStyle(.plain)
            }
        case .error:
            errorRow("Wiki の取得に失敗しました")
        }
    }

    private func loadingRow(_ text: String) -> some View {
        LoadingRow(text)
            .padding(.vertical, DesignTokens.Spacing.sm)
            .padding(.horizontal, DesignTokens.Spacing.sm)
    }

    private func errorRow(_ text: String) -> some View {
        MessageRow(text, severity: .warning)
    }
}
