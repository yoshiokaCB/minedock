import Foundation

/// チケットのコメント/更新履歴（ジャーナル）。
///
/// `notes` はサーバー記法種別に応じてレンダリングする（個別 JSON には記法種別を含まない）。
struct Journal: Identifiable, Equatable {
    let id: Int
    let author: User?
    let notes: String
    let createdOn: Date?
    let updatedOn: Date?

    init(id: Int, author: User?, notes: String, createdOn: Date?, updatedOn: Date? = nil) {
        self.id = id
        self.author = author
        self.notes = notes
        self.createdOn = createdOn
        self.updatedOn = updatedOn
    }
}
