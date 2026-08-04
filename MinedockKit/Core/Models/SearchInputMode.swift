import Foundation

/// 検索入力を AI が解釈するときのモード。
enum SearchInputMode: String, CaseIterable, Identifiable, Hashable {
    case naturalLanguage
    case keyword

    var id: String { rawValue }
}
