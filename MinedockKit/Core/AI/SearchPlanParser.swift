import Foundation

/// AI 応答から検証済みの検索クエリ候補と検索条件ヒントを保持する計画。
struct SearchQueryPlan: Equatable {
    /// 正規化と上限適用が完了したクエリ候補。
    let queries: [String]
    /// 自然文モードでのみ利用する検索条件ヒント。
    let interpretation: SearchInterpretation?
}

enum SearchPlanParser {
    /// AI 応答の JSON を検証し、利用可能な要素だけを検索計画として返す。
    static func parse(
        _ responseText: String,
        mode: SearchInputMode,
        maxQueryCount: Int,
        maxQueryCharacters: Int
    ) -> SearchQueryPlan? {
        precondition(maxQueryCount >= 1)
        precondition(maxQueryCharacters >= 1)

        guard
            let payload = AIJSONPayloadExtractor.extract(from: responseText),
            let data = payload.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(Payload.self, from: data)
        else {
            return nil
        }

        let queries = normalizedQueries(
            decoded.queries ?? [],
            maxQueryCount: maxQueryCount,
            maxQueryCharacters: maxQueryCharacters
        )
        let interpretation = mode == .naturalLanguage
            ? SearchInterpretationParser.parse(payload)
            : nil

        guard !queries.isEmpty || interpretation != nil else {
            return nil
        }
        return SearchQueryPlan(queries: queries, interpretation: interpretation)
    }

    private struct Payload: Decodable {
        /// `queries` の欠落・型不一致でフィルタ側まで捨てないため、オプショナルで受ける。
        /// クエリと検索条件は独立に劣化させる。
        let queries: [String]?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            queries = try? container.decodeIfPresent([String].self, forKey: .queries)
        }

        private enum CodingKeys: String, CodingKey {
            case queries
        }
    }

    private static func normalizedQueries(
        _ queries: [String],
        maxQueryCount: Int,
        maxQueryCharacters: Int
    ) -> [String] {
        let normalized = queries
            .map { query in
                query.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            }
            .map { String($0.prefix(maxQueryCharacters)) }
            .filter { !$0.isEmpty }

        var seen: Set<String> = []
        let unique = normalized.filter { query in
            seen.insert(query.lowercased()).inserted
        }
        return Array(unique.prefix(maxQueryCount))
    }
}
