import Foundation

/// チケット作成フォームで選択するトラッカー。
struct Tracker: Identifiable, Equatable, Codable {
    let id: Int
    let name: String

    init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

/// チケット作成フォームで選択する優先度。
struct IssuePriority: Identifiable, Equatable, Codable {
    let id: Int
    let name: String
    let isDefault: Bool

    init(id: Int, name: String, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }
}

/// チケット作成フォームの選択肢メタデータ。
struct IssueCreationMetadata: Equatable, Codable {
    let trackers: [Tracker]
    let priorities: [IssuePriority]

    init(trackers: [Tracker] = [], priorities: [IssuePriority] = []) {
        self.trackers = trackers
        self.priorities = priorities
    }

    var defaultPriority: IssuePriority? {
        priorities.first { $0.isDefault } ?? priorities.first
    }
}
