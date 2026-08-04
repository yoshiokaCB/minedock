import Foundation

enum DuplicateConfidence: String, Equatable, Decodable {
    case high
    case medium
    case low

    var severityRank: Int {
        switch self {
        case .high: return 3
        case .medium: return 2
        case .low: return 1
        }
    }
}

struct DuplicateFinding: Equatable {
    let id: Int
    let confidence: DuplicateConfidence
    let reason: String
}

struct DuplicateVerdict: Equatable {
    let findings: [DuplicateFinding]
}

enum DuplicateVerdictParser {
    static func parse(_ responseText: String, allowedIds: Set<Int>) -> DuplicateVerdict? {
        guard
            let payload = AIJSONPayloadExtractor.extract(from: responseText),
            let data = payload.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(Payload.self, from: data)
        else {
            return nil
        }

        let findings = decoded.duplicates.compactMap { item -> DuplicateFinding? in
            guard allowedIds.contains(item.id) else { return nil }
            return DuplicateFinding(id: item.id, confidence: item.confidence, reason: item.reason)
        }
        return DuplicateVerdict(findings: findings)
    }

    private struct Payload: Decodable {
        let duplicates: [Item]
    }

    private struct Item: Decodable {
        let id: Int
        let confidence: DuplicateConfidence
        let reason: String
    }
}
