import Foundation

/// チケットフィルタ UI を構築するためのドメインメタデータ（要件 3.5）。
///
/// ステータス・担当者・優先度の選択肢をドメイン型で保持し、ViewModel/View が
/// フィルタの選択肢として提示する。DTO はここまでに変換済みで上位層へ漏らさない。
struct IssueFilterMetadata: Equatable {
    /// 選択可能なステータス一覧。
    let statuses: [IssueStatus]
    /// 担当者候補（メンバーシップ由来）。
    let assignees: [User]
    /// 優先度候補の表示名一覧。
    let priorities: [String]

    init(statuses: [IssueStatus] = [], assignees: [User] = [], priorities: [String] = []) {
        self.statuses = statuses
        self.assignees = assignees
        self.priorities = priorities
    }
}

/// Wiki 一覧の各エントリ（タイトル + 親 + 更新日時）。
///
/// 一覧表示・ツリー構築に用い、本文は別途 `WikiPage` で取得する（要件 4.x）。
struct WikiPageSummary: Identifiable, Equatable {
    var id: String { title }

    let title: String
    let parentTitle: String?
    let updatedOn: Date?

    init(title: String, parentTitle: String? = nil, updatedOn: Date? = nil) {
        self.title = title
        self.parentTitle = parentTitle
        self.updatedOn = updatedOn
    }
}

/// 接続テストで返す現在ユーザー（ドメイン表現）。
struct RedmineUser: Equatable {
    let id: Int
    let displayName: String
    let mail: String?

    init(id: Int, displayName: String, mail: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.mail = mail
    }
}
