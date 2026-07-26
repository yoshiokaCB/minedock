import Foundation

/// ゴールデンセットの検索結果を評価する純関数群。
enum SearchRelevanceMetrics {
    /// `|expected ∩ results| / |expected|` を返す。
    static func recall(expected: Set<Int>, results: [Int]) -> Double {
        guard !expected.isEmpty else { return 0 }

        let hitCount = expected.intersection(Set(results)).count
        return Double(hitCount) / Double(expected.count)
    }

    /// `|expected ∩ prefix(results, N)| / min(N, |results|)` を返す。
    static func precisionAtN(
        expected: Set<Int>,
        results: [Int],
        n: Int = 5
    ) -> Double {
        let resultCount = min(max(n, 0), results.count)
        guard resultCount > 0 else { return 0 }

        let prefixIDs = Set(results.prefix(resultCount))
        let hitCount = expected.intersection(prefixIDs).count
        return Double(hitCount) / Double(resultCount)
    }
}
