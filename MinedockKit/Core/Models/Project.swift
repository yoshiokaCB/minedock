import Foundation

/// プロジェクト（チケット/Wiki の所属境界・集約ルート）。
///
/// `parentId` を持ち、ツリー表示の親子関係を表現する（ルートは nil）。
struct Project: Identifiable, Equatable, Codable {
    let id: Int
    let identifier: String
    let name: String
    let parentId: Int?

    init(id: Int, identifier: String, name: String, parentId: Int? = nil) {
        self.id = id
        self.identifier = identifier
        self.name = name
        self.parentId = parentId
    }
}
