import Foundation

/// `/search.json` 由来の関連・重複判定用の軽量候補。
struct IssueSearchCandidate: Identifiable, Equatable {
    let id: Int
    let title: String
    /// Search API が返す説明文の抜粋。全文ではない。
    let excerpt: String
    let isClosed: Bool
    let updatedOn: Date?
}
