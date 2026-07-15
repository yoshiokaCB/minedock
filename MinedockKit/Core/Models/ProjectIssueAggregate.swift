import Foundation

/// ステータス別のチケット件数。
struct StatusCount: Equatable {
    let statusName: String
    let count: Int
}

/// AI へ送信可能な最小限のチケット集約情報。
struct AggregateIssueDigest: Identifiable, Equatable {
    let id: Int
    let subject: String
    let statusName: String
    let updatedOn: Date?
}

/// プロジェクトサマリー生成用のローカル集約。
struct ProjectIssueAggregate: Equatable {
    let projectName: String
    let totalIssueCount: Int
    let statusDistribution: [StatusCount]
    let recentIssues: [AggregateIssueDigest]
    let highPriorityOpenIssues: [AggregateIssueDigest]

    var isEmpty: Bool { totalIssueCount == 0 }
}
