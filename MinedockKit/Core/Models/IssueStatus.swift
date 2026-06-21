import Foundation

/// チケットのステータス。
struct IssueStatus: Identifiable, Equatable {
    let id: Int
    let name: String
    /// クローズ扱いのステータスか。
    let isClosed: Bool

    init(id: Int, name: String, isClosed: Bool = false) {
        self.id = id
        self.name = name
        self.isClosed = isClosed
    }
}
