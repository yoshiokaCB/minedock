import Foundation

/// ページ取得のリクエストパラメータ（Redmine の offset/limit）。
///
/// `limit` は Redmine の上限である 100 に、`offset` は 0 以上にクランプする。
struct PageRequest: Equatable {
    /// Redmine が許容する 1 ページあたりの最大件数。
    static let maxLimit = 100
    /// 既定の 1 ページあたり件数。
    static let defaultLimit = 25

    let offset: Int
    let limit: Int

    init(offset: Int = 0, limit: Int = PageRequest.defaultLimit) {
        self.offset = max(0, offset)
        self.limit = min(max(1, limit), PageRequest.maxLimit)
    }

    /// 先頭ページのリクエスト。
    static func first(limit: Int = PageRequest.defaultLimit) -> PageRequest {
        PageRequest(offset: 0, limit: limit)
    }
}

/// `total_count/offset/limit` を集約したページ化結果。
///
/// API の Page(DTO) およびドメイン変換後の Page(Domain) 双方で用いる。
struct Page<Item> {
    let items: [Item]
    let offset: Int
    let limit: Int
    let totalCount: Int

    init(items: [Item], offset: Int, limit: Int, totalCount: Int) {
        self.items = items
        self.offset = offset
        self.limit = limit
        self.totalCount = totalCount
    }

    /// 次ページが存在するか（offset + limit が total_count 未満）。
    var hasNextPage: Bool {
        offset + limit < totalCount
    }

    /// 次ページの先頭オフセット（無ければ nil）。
    var nextOffset: Int? {
        hasNextPage ? offset + limit : nil
    }

    /// 次ページ取得用のリクエスト（無ければ nil）。
    var nextPageRequest: PageRequest? {
        guard let nextOffset else { return nil }
        return PageRequest(offset: nextOffset, limit: limit)
    }
}

extension Page: Equatable where Item: Equatable {}
