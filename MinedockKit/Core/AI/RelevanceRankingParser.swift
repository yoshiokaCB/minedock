import Foundation

struct RankedIssue: Equatable {
    let id: Int
    let score: Int
    let reason: String
}

enum RelevanceRankingParser {
    static func parse(_ responseText: String, allowedIds: Set<Int>) -> [RankedIssue]? {
        guard
            let payload = AIJSONPayloadExtractor.extract(from: responseText),
            let data = payload.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(Payload.self, from: data),
            decoded.ranked.allSatisfy({ (0...100).contains($0.score) })
        else {
            return nil
        }

        return decoded.ranked.compactMap { item in
            guard allowedIds.contains(item.id) else { return nil }
            return RankedIssue(id: item.id, score: item.score, reason: item.reason)
        }
    }

    private struct Payload: Decodable {
        let ranked: [Item]
    }

    private struct Item: Decodable {
        let id: Int
        let score: Int
        let reason: String
    }
}
