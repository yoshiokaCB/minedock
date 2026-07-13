import Foundation

struct IssueDraftProposal: Equatable {
    let subject: String
    let description: String
}

enum IssueDraftProposalParser {
    /// 「件名: ... / --- / 本文」の厳密な形だけを分解し、逸脱時は全文を説明文として残す。
    static func parse(_ text: String) -> IssueDraftProposal {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let separatorIndices = lines.enumerated().compactMap { index, line in
            line.trimmingCharacters(in: .whitespacesAndNewlines) == "---" ? index : nil
        }

        guard
            lines.count >= 2,
            separatorIndices == [1],
            let firstLine = lines.first
        else {
            return failSoft(normalized)
        }

        let trimmedFirstLine = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["件名:", "件名："]
        guard let prefix = prefixes.first(where: { trimmedFirstLine.hasPrefix($0) }) else {
            return failSoft(normalized)
        }

        let subject = trimmedFirstLine
            .dropFirst(prefix.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !subject.isEmpty else {
            return failSoft(normalized)
        }

        let description = lines
            .dropFirst(2)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return IssueDraftProposal(subject: subject, description: description)
    }

    private static func failSoft(_ text: String) -> IssueDraftProposal {
        IssueDraftProposal(
            subject: "",
            description: text.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
