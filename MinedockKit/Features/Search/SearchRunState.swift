import Foundation

/// 検索 run が現在処理している段階。
enum SearchRunPhase: Equatable {
    case idle
    case planning
    case fetching
    case reranking
}

/// 入力欄とは独立して保持する、直近の検索意図。
struct SearchIntent: Equatable {
    enum Origin: Equatable {
        case naturalLanguage
        case keyword
    }

    let text: String
    let origin: Origin
}

/// 検索 run 内で利用者へ提示する通知。
struct SearchNotice: Identifiable, Equatable {
    enum Kind: Hashable {
        case interpretationUnavailable
        case queryExpansionUnavailable
        case queryExpansionSkipped
        case partialQueryFailure(count: Int)
        case candidateTruncated(total: Int)
        case rerankingUnavailable
    }

    let kind: Kind
    var id: Kind { kind }
    let message: String
}

/// AI 検索で確定した候補集合と、その表示順序。
struct FixedResultSet: Equatable {
    /// Redmine が返した基準線順序。生成後は変更しない。
    let baselineOrder: [Issue]
    /// 現在の表示順序。常に基準線順序の順列とする。
    var displayOrder: [Issue]
    let votesByID: [Int: Int]
    let executedQueries: [String]
    var relevanceByID: [Int: RankedIssue]
}

/// AI による検索計画を利用できず、従来検索へ縮退した理由。
enum FallbackReason: Equatable {
    case aiUnavailable
    case invalidOutput
    case failed(AIError)
}
