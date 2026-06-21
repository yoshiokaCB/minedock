import Foundation

/// Wiki ページ。
///
/// `text` は記法種別を個別に持たず、本文描画時に
/// `RedmineServerContext.contentFormat` を介してレンダリングする（要件 4.1, 4.3）。
struct WikiPage: Identifiable, Equatable {
    /// タイトルをページの識別子として扱う。
    var id: String { title }

    let title: String
    let text: String
    let updatedOn: Date?
    let author: String?

    init(title: String, text: String, updatedOn: Date? = nil, author: String? = nil) {
        self.title = title
        self.text = text
        self.updatedOn = updatedOn
        self.author = author
    }
}
