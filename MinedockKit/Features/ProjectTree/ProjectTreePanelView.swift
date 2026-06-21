import SwiftUI

/// 左ペインのパネル。「Redmine」/「ローカルファイル」タブで表示ツリーを切り替える（要件 2.3）。
struct ProjectTreePanelView: View {
    @ObservedObject var panel: ProjectTreePanelViewModel
    @ObservedObject var treeViewModel: ProjectTreeViewModel
    let fileService: LocalFileService

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: tabBinding) {
                Text("Redmine").tag(ProjectTreeTab.redmine)
                Text("ローカルファイル").tag(ProjectTreeTab.localFiles)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(6)

            Divider()

            switch panel.selectedTab {
            case .redmine:
                ProjectTreeView(viewModel: treeViewModel)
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
