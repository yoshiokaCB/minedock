import Foundation

/// AI が返した検索条件のうち、ローカルで ID 解決する前の名称ヒント。
struct SearchInterpretation: Equatable {
    let keywords: [String]
    let projectNameHint: String?
    let statusHint: StatusHint
    let assigneeHint: AssigneeHint?
    let createdRange: InterpretedDateRange?
    let updatedRange: InterpretedDateRange?
}

enum StatusHint: Equatable {
    case any
    case open
    case closed
    case named(String)
}

enum AssigneeHint: Equatable {
    case me
    case named(String)
}

/// ISO `yyyy-MM-dd` として検証済みの日付範囲。
struct InterpretedDateRange: Equatable {
    let from: String?
    let to: String?
}

enum SearchInterpretationParser {
    static func parse(_ responseText: String) -> SearchInterpretation? {
        guard
            let payload = AIJSONPayloadExtractor.extract(from: responseText),
            let data = payload.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(Payload.self, from: data),
            validDate(decoded.createdFrom),
            validDate(decoded.createdTo),
            validDate(decoded.updatedFrom),
            validDate(decoded.updatedTo),
            validRange(from: decoded.createdFrom, to: decoded.createdTo),
            validRange(from: decoded.updatedFrom, to: decoded.updatedTo)
        else {
            return nil
        }

        let keywords = decoded.keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let project = nonempty(decoded.project)
        let status = statusHint(decoded.status)
        let assignee = assigneeHint(decoded.assignee)
        let createdRange = range(from: decoded.createdFrom, to: decoded.createdTo)
        let updatedRange = range(from: decoded.updatedFrom, to: decoded.updatedTo)

        return SearchInterpretation(
            keywords: keywords,
            projectNameHint: project,
            statusHint: status,
            assigneeHint: assignee,
            createdRange: createdRange,
            updatedRange: updatedRange
        )
    }

    private struct Payload: Decodable {
        let keywords: [String]
        let project: String?
        let status: String?
        let assignee: String?
        let createdFrom: String?
        let createdTo: String?
        let updatedFrom: String?
        let updatedTo: String?

        enum CodingKeys: String, CodingKey {
            case keywords, project, status, assignee
            case createdFrom = "created_from"
            case createdTo = "created_to"
            case updatedFrom = "updated_from"
            case updatedTo = "updated_to"
        }
    }

    private static func statusHint(_ value: String?) -> StatusHint {
        guard let value = nonempty(value) else { return .any }
        switch value.lowercased() {
        case "any": return .any
        case "open": return .open
        case "closed": return .closed
        default: return .named(value)
        }
    }

    private static func assigneeHint(_ value: String?) -> AssigneeHint? {
        guard let value = nonempty(value) else { return nil }
        return value.lowercased() == "me" ? .me : .named(value)
    }

    private static func range(from: String?, to: String?) -> InterpretedDateRange? {
        guard from != nil || to != nil else { return nil }
        return InterpretedDateRange(from: from, to: to)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func validDate(_ value: String?) -> Bool {
        guard let value else { return true }
        guard value.count == 10, let date = Self.dateFormatter.date(from: value) else { return false }
        return Self.dateFormatter.string(from: date) == value
    }

    private static func validRange(from: String?, to: String?) -> Bool {
        guard let from, let to else { return true }
        // 検証済みの ISO 日付は文字列順と日付順が一致する。
        return from <= to
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()
}
