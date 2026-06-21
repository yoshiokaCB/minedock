import SwiftUI

/// チケット一覧のサーバーサイドフィルタ選択 UI（要件 3.5）。
///
/// 表示専用。選択肢は `IssueFilterMetadata` から提示し、適用は `IssueViewModel.applyFilter` へ委譲する。
struct IssueFilterView: View {
    @ObservedObject var viewModel: IssueViewModel

    @State private var statusId: Int?
    @State private var assigneeId: Int?
    @State private var priorityName: String?

    var body: some View {
        let metadata = viewModel.filterMetadataState.value ?? IssueFilterMetadata()
        HStack(spacing: 8) {
            statusPicker(metadata.statuses)
            assigneePicker(metadata.assignees)
            priorityPicker(metadata.priorities)
            Button("適用") {
                Task { await viewModel.applyFilter(currentFilter(metadata)) }
            }
        }
        .padding(.horizontal, 8)
    }

    private func statusPicker(_ statuses: [IssueStatus]) -> some View {
        Picker("ステータス", selection: $statusId) {
            Text("すべて").tag(Int?.none)
            ForEach(statuses) { status in
                Text(status.name).tag(Int?.some(status.id))
            }
        }
    }

    private func assigneePicker(_ assignees: [User]) -> some View {
        Picker("担当者", selection: $assigneeId) {
            Text("すべて").tag(Int?.none)
            ForEach(assignees) { user in
                Text(user.name).tag(Int?.some(user.id))
            }
        }
    }

    private func priorityPicker(_ priorities: [String]) -> some View {
        Picker("優先度", selection: $priorityName) {
            Text("すべて").tag(String?.none)
            ForEach(priorities, id: \.self) { name in
                Text(name).tag(String?.some(name))
            }
        }
    }

    /// 現在の選択から `IssueFilter` を組み立てる。優先度は名称 → ID 解決を持たないため未設定。
    private func currentFilter(_ metadata: IssueFilterMetadata) -> IssueFilter {
        IssueFilter(
            statusId: statusId,
            assignedToId: assigneeId,
            priorityId: nil,
            projectId: viewModel.filter.projectId
        )
    }
}
