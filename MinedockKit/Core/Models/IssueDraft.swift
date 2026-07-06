import Foundation

/// 新規チケット作成フォームの入力値。
///
/// `projectIdentifier` は Redmine の `project_id` に対応し、数値 ID または
/// identifier 文字列を保持する。
struct IssueDraft: Equatable {
    var projectIdentifier: String
    var subject: String
    var description: String
    var trackerId: Int?
    var priorityId: Int?

    init(
        projectIdentifier: String,
        subject: String = "",
        description: String = "",
        trackerId: Int? = nil,
        priorityId: Int? = nil
    ) {
        self.projectIdentifier = projectIdentifier
        self.subject = subject
        self.description = description
        self.trackerId = trackerId
        self.priorityId = priorityId
    }
}
