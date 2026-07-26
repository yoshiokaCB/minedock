import Foundation

enum SearchResultOrderer {
    /// 基準線のチケットを 1 件も欠かさずに AI の関連度順を適用する。
    ///
    /// 事後条件: 出力は必ず `baseline` の順列である。要素と件数が一致し、
    /// 追加・削除・重複のいずれも発生しない。
    static func apply(ranking: [RankedIssue], to baseline: [Issue]) -> [Issue] {
        let baselineByID = Dictionary(uniqueKeysWithValues: baseline.map { ($0.id, $0) })
        var seenRankingIDs: Set<Int> = []
        var rankedCandidates: [(offset: Int, rankedIssue: RankedIssue, issue: Issue)] = []

        for (offset, rankedIssue) in ranking.enumerated() {
            guard
                let issue = baselineByID[rankedIssue.id],
                seenRankingIDs.insert(rankedIssue.id).inserted
            else {
                continue
            }
            rankedCandidates.append((offset, rankedIssue, issue))
        }

        // AI 出力順を明示的なタイブレーク鍵に使うことで、標準ライブラリの
        // ソートが安定であることに依存せずに同点の順序を固定する。
        let sortedRanking = rankedCandidates.sorted { lhs, rhs in
            if lhs.rankedIssue.score != rhs.rankedIssue.score {
                return lhs.rankedIssue.score > rhs.rankedIssue.score
            }
            return lhs.offset < rhs.offset
        }

        let rankedIssues = sortedRanking.map(\.issue)
        let rankedIDs = Set(sortedRanking.map(\.rankedIssue.id))
        let unrankedIssues = baseline.filter { !rankedIDs.contains($0.id) }

        return rankedIssues + unrankedIssues
    }
}
