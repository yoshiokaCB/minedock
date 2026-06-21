import Foundation

/// Redmine ユーザー（担当者・更新者など）。
struct User: Identifiable, Equatable {
    let id: Int
    let name: String

    init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}
