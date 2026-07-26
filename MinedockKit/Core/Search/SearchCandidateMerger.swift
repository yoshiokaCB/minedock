import Foundation

enum SearchCandidateMerger {
    /// 候補をマージする。ネットワーク・時刻・乱数・グローバル状態を一切参照しない純関数。
    ///
    /// 呼び出し側はクエリ順に整列済みの結果を渡すこと。並列取得した結果は本関数へ渡す前に
    /// クエリ順へ再整列する必要があり、非同期の完了順が結果へ影響してはならない。
    static func merge(_ results: [QueryCandidateResult], limit: Int) -> MergedCandidates {
        precondition(limit >= 0, "Candidate pool limit must be nonnegative")

        struct CandidateStatistics {
            var matchingQueries: Set<String>
            var bestRank: Int
        }

        var statisticsByID: [Int: CandidateStatistics] = [:]

        for result in results {
            var seenIDsInThisResult: Set<Int> = []

            for (rank, candidateID) in result.candidateIDs.enumerated() {
                guard seenIDsInThisResult.insert(candidateID).inserted else {
                    continue
                }

                if var statistics = statisticsByID[candidateID] {
                    statistics.matchingQueries.insert(result.query)
                    statistics.bestRank = min(statistics.bestRank, rank)
                    statisticsByID[candidateID] = statistics
                } else {
                    statisticsByID[candidateID] = CandidateStatistics(
                        matchingQueries: [result.query],
                        bestRank: rank
                    )
                }
            }
        }

        let totalCandidateCount = statisticsByID.count
        let orderedIDs = statisticsByID.keys.sorted { lhs, rhs in
            guard
                let lhsStatistics = statisticsByID[lhs],
                let rhsStatistics = statisticsByID[rhs]
            else {
                return lhs < rhs
            }

            if lhsStatistics.matchingQueries.count != rhsStatistics.matchingQueries.count {
                return lhsStatistics.matchingQueries.count > rhsStatistics.matchingQueries.count
            }
            if lhsStatistics.bestRank != rhsStatistics.bestRank {
                return lhsStatistics.bestRank < rhsStatistics.bestRank
            }
            return lhs < rhs
        }

        let retainedIDs = Array(orderedIDs.prefix(limit))
        let votesByID = Dictionary(
            uniqueKeysWithValues: retainedIDs.map { candidateID in
                (candidateID, statisticsByID[candidateID]?.matchingQueries.count ?? 0)
            }
        )

        return MergedCandidates(
            orderedIDs: retainedIDs,
            votesByID: votesByID,
            didTruncate: totalCandidateCount > limit,
            totalCandidateCount: totalCandidateCount
        )
    }
}
