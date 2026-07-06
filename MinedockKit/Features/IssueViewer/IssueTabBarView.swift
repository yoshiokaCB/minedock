import SwiftUI

/// 開いているチケットタブのタブバー（要件 3.3）。
///
/// 表示専用。タブの選択/クローズを `IssueViewModel` へ委譲する。
struct IssueTabBarView: View {
    @ObservedObject var viewModel: IssueViewModel
    var onRequestCloseTab: ((IssueTab.ID) -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(viewModel.openTabs) { tab in
                    tabButton(tab)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func tabButton(_ tab: IssueTab) -> some View {
        HStack(spacing: 4) {
            Button("#\(tab.id)") {
                viewModel.activeTabId = tab.id
            }
            .buttonStyle(.plain)
            Button {
                if let onRequestCloseTab {
                    onRequestCloseTab(tab.id)
                } else {
                    viewModel.closeTab(tab.id)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("closeTab-\(tab.id)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tab.id == viewModel.activeTabId ? Color.accentColor.opacity(0.2) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
