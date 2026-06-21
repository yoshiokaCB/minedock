import Foundation

/// Redmine REST API のレスポンスを受領する Codable DTO 群（タスク 3.1）。
///
/// Alpha リソース（Wiki/Status 等）は前方互換のため欠落しうるフィールドをオプショナル化する。
/// DTO はインフラ層の詳細であり、`RedmineMapper` でドメインモデルへ変換した後は
/// 上位層（ViewModel/View）へ漏らさない。

// MARK: - ページネーション共通

/// `total_count/offset/limit` を含む一覧レスポンスの共通エンベロープ。
///
/// `CodingKey` を指定して任意の配列キー（projects/issues 等）に対応させる。
struct RedminePageEnvelope<Item: Decodable>: Decodable {
    let items: [Item]
    let totalCount: Int
    let offset: Int
    let limit: Int

    /// 一覧の配列を保持するキー（リソースごとに異なる）。
    private struct DynamicKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    private enum MetaKey: String, CodingKey {
        case totalCount = "total_count"
        case offset
        case limit
    }

    /// - Parameter itemsKey: 配列が格納されているキー（例: "projects"）。
    init(from decoder: Decoder, itemsKey: String) throws {
        let meta = try decoder.container(keyedBy: MetaKey.self)
        // メタ情報は欠落しうるため安全側にフォールバックする。
        self.totalCount = try meta.decodeIfPresent(Int.self, forKey: .totalCount) ?? 0
        self.offset = try meta.decodeIfPresent(Int.self, forKey: .offset) ?? 0
        self.limit = try meta.decodeIfPresent(Int.self, forKey: .limit) ?? 0

        let dynamic = try decoder.container(keyedBy: DynamicKey.self)
        guard let key = DynamicKey(stringValue: itemsKey) else {
            self.items = []
            return
        }
        self.items = try dynamic.decodeIfPresent([Item].self, forKey: key) ?? []
    }

    // Decodable 準拠のためのダミー（実際の生成は decode(_:itemsKey:) を使う）。
    init(from decoder: Decoder) throws {
        throw AppError.decoding("RedminePageEnvelope は itemsKey 指定でデコードしてください")
    }
}

// MARK: - 名前付き参照（id + name のペア）

/// Redmine が多用する `{ "id": Int, "name": String }` 形式の参照値。
struct RedmineNamedReferenceDTO: Decodable, Equatable {
    let id: Int?
    let name: String?
}

// MARK: - ユーザー

/// `/users/current.json` のレスポンス（接続テスト）。
struct RedmineUserResponseDTO: Decodable {
    let user: RedmineUserDTO
}

struct RedmineUserDTO: Decodable, Equatable {
    let id: Int
    let login: String?
    let firstname: String?
    let lastname: String?
    let mail: String?

    /// 表示名（firstname + lastname、無ければ login）。
    var displayName: String {
        let composed = [firstname, lastname]
            .compactMap { $0 }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        if !composed.isEmpty { return composed }
        return login ?? "ユーザー#\(id)"
    }
}

// MARK: - プロジェクト

struct ProjectDTO: Decodable, Equatable {
    let id: Int
    let identifier: String?
    let name: String?
    let parent: RedmineNamedReferenceDTO?
}

// MARK: - チケット

struct IssueResponseDTO: Decodable {
    let issue: IssueDTO
}

struct IssueDTO: Decodable, Equatable {
    let id: Int
    let subject: String?
    let description: String?
    let status: RedmineNamedReferenceDTO?
    let assignedTo: RedmineNamedReferenceDTO?
    let priority: RedmineNamedReferenceDTO?
    let dueDate: String?
    let journals: [JournalDTO]?

    enum CodingKeys: String, CodingKey {
        case id, subject, description, status, priority, journals
        case assignedTo = "assigned_to"
        case dueDate = "due_date"
    }
}

struct JournalDTO: Decodable, Equatable {
    let id: Int
    let user: RedmineNamedReferenceDTO?
    let notes: String?
    let createdOn: String?

    enum CodingKeys: String, CodingKey {
        case id, user, notes
        case createdOn = "created_on"
    }
}

// MARK: - チケットステータス

struct IssueStatusDTO: Decodable, Equatable {
    let id: Int
    let name: String?
    let isClosed: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name
        case isClosed = "is_closed"
    }
}

// MARK: - メンバーシップ（担当者候補の抽出元）

struct MembershipDTO: Decodable, Equatable {
    let id: Int
    let user: RedmineNamedReferenceDTO?
}

// MARK: - Wiki（Alpha リソース: 欠落フィールドに耐性）

struct WikiIndexResponseDTO: Decodable {
    let wikiPages: [WikiPageSummaryDTO]

    enum CodingKeys: String, CodingKey {
        case wikiPages = "wiki_pages"
    }
}

struct WikiPageSummaryDTO: Decodable, Equatable {
    let title: String
    let parentTitle: String?
    let updatedOn: String?

    enum CodingKeys: String, CodingKey {
        case title
        case parent
        case updatedOn = "updated_on"
    }

    enum ParentKeys: String, CodingKey {
        case title
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.title = try container.decode(String.self, forKey: .title)
        self.updatedOn = try container.decodeIfPresent(String.self, forKey: .updatedOn)
        if let parent = try? container.nestedContainer(keyedBy: ParentKeys.self, forKey: .parent) {
            self.parentTitle = try parent.decodeIfPresent(String.self, forKey: .title)
        } else {
            self.parentTitle = nil
        }
    }
}

struct WikiPageResponseDTO: Decodable {
    let wikiPage: WikiPageDTO

    enum CodingKeys: String, CodingKey {
        case wikiPage = "wiki_page"
    }
}

struct WikiPageDTO: Decodable, Equatable {
    let title: String
    let text: String?
    let updatedOn: String?
    let author: RedmineNamedReferenceDTO?

    enum CodingKeys: String, CodingKey {
        case title, text, author
        case updatedOn = "updated_on"
    }
}
