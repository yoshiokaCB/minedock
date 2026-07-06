import Foundation

/// チケット。
///
/// `description` は記法種別を個別に持たず、本文描画時に
/// `RedmineServerContext.contentFormat` を介してレンダリングする。
struct Issue: Identifiable, Equatable {
    let id: Int
    let subject: String
    let description: String
    let status: IssueStatus?
    let assignedTo: User?
    let priorityName: String?
    let dueDate: Date?
    let updatedOn: Date?
    let journals: [Journal]

    init(
        id: Int,
        subject: String,
        description: String,
        status: IssueStatus? = nil,
        assignedTo: User? = nil,
        priorityName: String? = nil,
        dueDate: Date? = nil,
        updatedOn: Date? = nil,
        journals: [Journal] = []
    ) {
        self.id = id
        self.subject = subject
        self.description = description
        self.status = status
        self.assignedTo = assignedTo
        self.priorityName = priorityName
        self.dueDate = dueDate
        self.updatedOn = updatedOn
        self.journals = journals
    }
}
