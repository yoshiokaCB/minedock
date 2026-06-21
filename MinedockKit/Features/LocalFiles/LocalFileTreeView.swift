import SwiftUI

/// ローカルファイルのディレクトリツリー（要件 2.4・閲覧専用）。
///
/// `LocalFileService` を介してディレクトリ単位に遅延列挙する。
struct LocalFileTreeView: View {
    let service: LocalFileService

    var body: some View {
        List {
            LocalFileRow(service: service, node: service.root, isRoot: true)
        }
        .listStyle(.sidebar)
    }
}

/// ファイル/フォルダ 1 ノードの行。フォルダは展開時に直下を遅延列挙する。
private struct LocalFileRow: View {
    let service: LocalFileService
    let node: LocalFileNode
    var isRoot: Bool = false

    @State private var children: [LocalFileNode] = []
    @State private var isExpanded = false
    @State private var didLoad = false

    var body: some View {
        if node.isDirectory {
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(children) { child in
                    LocalFileRow(service: service, node: child)
                }
            } label: {
                Label(node.name, systemImage: "folder")
            }
            .onChange(of: isExpanded) { _, expanded in
                if expanded { loadChildrenIfNeeded() }
            }
            .onAppear {
                if isRoot && !didLoad { isExpanded = true }
            }
        } else {
            Label(node.name, systemImage: "doc")
        }
    }

    private func loadChildrenIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        children = (try? service.contents(of: node)) ?? []
    }
}
