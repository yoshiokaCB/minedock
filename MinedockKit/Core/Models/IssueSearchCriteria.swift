import Foundation

/// Redmine API のみで再実行できるチケット検索条件。
struct IssueSearchCriteria: Equatable {
    var keywords: [String]
    var projectId: Int?
    var statusScope: StatusScope
    var assignee: AssigneeScope?
    var createdRange: SearchDateRange?
    var updatedRange: SearchDateRange?

    init(
        keywords: [String] = [],
        projectId: Int? = nil,
        statusScope: StatusScope = .any,
        assignee: AssigneeScope? = nil,
        createdRange: SearchDateRange? = nil,
        updatedRange: SearchDateRange? = nil
    ) {
        self.keywords = keywords
        self.projectId = projectId
        self.statusScope = statusScope
        self.assignee = assignee
        self.createdRange = createdRange
        self.updatedRange = updatedRange
    }

    /// 全条件が未指定か。空白だけのキーワードは条件として扱わない。
    var isEmpty: Bool {
        keywords.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && projectId == nil
            && statusScope == .any
            && assignee == nil
            && isUnspecified(createdRange)
            && isUnspecified(updatedRange)
    }

    private func isUnspecified(_ range: SearchDateRange?) -> Bool {
        range?.from == nil && range?.to == nil
    }
}

/// 検索対象のステータス範囲。
enum StatusScope: Equatable {
    case any
    case open
    case closed
    case specific(id: Int)
}

/// 検索対象の担当者。
enum AssigneeScope: Equatable {
    case me
    case user(id: Int)
}

/// 検索期間。開始・終了のどちらか片方だけでも指定できる。
struct SearchDateRange: Equatable {
    var from: Date?
    var to: Date?

    init(from: Date? = nil, to: Date? = nil) {
        self.from = from
        self.to = to
    }
}
