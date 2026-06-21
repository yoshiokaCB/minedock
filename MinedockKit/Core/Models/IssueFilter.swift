import Foundation

/// チケット一覧のサーバーサイドフィルタ条件（要件 3.5）。
///
/// ステータス/担当者/優先度/プロジェクトでクエリパラメータへ変換し、全件ロードを避ける。
/// いずれも未指定（nil）の場合は絞り込みなし。
struct IssueFilter: Equatable {
    var statusId: Int?
    var assignedToId: Int?
    var priorityId: Int?
    var projectId: Int?

    init(
        statusId: Int? = nil,
        assignedToId: Int? = nil,
        priorityId: Int? = nil,
        projectId: Int? = nil
    ) {
        self.statusId = statusId
        self.assignedToId = assignedToId
        self.priorityId = priorityId
        self.projectId = projectId
    }
}
