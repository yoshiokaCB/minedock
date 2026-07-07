import SwiftUI

/// 左ペインのパネル。「Redmine」/「ローカルファイル」タブで表示ツリーを切り替える（要件 2.3）。
struct ProjectTreePanelView: View {
    @ObservedObject var panel: ProjectTreePanelViewModel
    @ObservedObject var treeViewModel: ProjectTreeViewModel
    let fileService: LocalFileService
    var onOpenIssue: (Int) -> Void = { _ in }
    var onOpenWiki: (String, String) -> Void = { _, _ in }
    var onSelectProject: (Project) -> Void = { _ in }
    var onCreateIssue: (Project) -> Void = { _ in }

    var body: some View {
        VStack(spacing: CGFloat.zero) {
            Picker("", selection: tabBinding) {
                Text("Redmine").tag(ProjectTreeTab.redmine)
                Text("ローカルファイル").tag(ProjectTreeTab.localFiles)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(DesignTokens.Spacing.md)

            Divider()

            switch panel.selectedTab {
            case .redmine:
                ProjectTreeView(
                    viewModel: treeViewModel,
                    onOpenIssue: onOpenIssue,
                    onOpenWiki: onOpenWiki,
                    onSelectProject: onSelectProject,
                    onCreateIssue: onCreateIssue
                )
            case .localFiles:
                LocalFileTreeView(service: fileService)
            }
        }
    }

    private var tabBinding: Binding<ProjectTreeTab> {
        Binding(
            get: { panel.selectedTab },
            set: { panel.select($0) }
        )
    }
}
