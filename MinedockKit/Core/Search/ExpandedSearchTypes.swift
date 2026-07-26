import Foundation

/// 展開クエリ 1 本と、それが返した候補 ID（ヒット順）。
struct QueryCandidateResult: Equatable {
    let query: String
    let candidateIDs: [Int]
}

/// 展開クエリ群の候補を決定的にマージした結果（上限で切り詰められる場合がある）。
struct MergedCandidates: Equatable {
    let orderedIDs: [Int]
    let votesByID: [Int: Int]
    let didTruncate: Bool
    let totalCandidateCount: Int
}

/// 展開検索の実行計画。プロジェクト識別子は持たず、検索条件側から導出する。
struct ExpandedSearchPlan: Equatable {
    /// 検証・正規化・上限適用済みの展開クエリ。
    /// 空配列はキーワードを持たない「フィルタのみ検索」を表す。
    let queries: [String]
    /// クエリ 1 本あたりの全文検索の取得上限。
    let candidateLimitPerQuery: Int
    /// マージ後に保持する候補上限（Redmine の `issue_id` 上限に合わせる）。
    let candidatePoolLimit: Int
}

/// 条件フィルタ適用済みの固定集合と、その導出過程の可視化情報。
struct ExpandedSearchOutcome: Equatable {
    /// 順序は Redmine の返却順（基準線順）。
    let issues: [Issue]
    /// 候補 ID ごとの票数。リランキング対象の選抜に用いる。
    let votesByID: [Int: Int]
    /// 実際に成功したクエリ。
    let executedQueries: [String]
    /// 失敗したクエリとその原因（部分成功の可視化）。
    let failedQueries: [FailedSearchQuery]
    /// 候補が `candidatePoolLimit` で切り詰められたか。
    let didTruncateCandidates: Bool
    /// 切り詰め前の一意候補数。
    let totalCandidateCount: Int
}

struct FailedSearchQuery: Equatable {
    let query: String
    let error: AppError
}
