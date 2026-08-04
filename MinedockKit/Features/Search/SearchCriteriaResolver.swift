import Foundation

enum SearchCriteriaResolver {
    /// AI が返した名称ヒントをローカルメタデータだけで ID へ解決する。
    static func resolve(
        _ interpretation: SearchInterpretation,
        projects: [Project],
        metadata: IssueFilterMetadata
    ) -> (criteria: IssueSearchCriteria, unresolvedHints: [String]) {
        var unresolvedHints: [String] = []

        let projectId = resolve(
            interpretation.projectNameHint,
            in: projects,
            name: \Project.name,
            id: \Project.id,
            unresolvedHints: &unresolvedHints
        )

        let statusScope: StatusScope
        switch interpretation.statusHint {
        case .any:
            statusScope = .any
        case .open:
            statusScope = .open
        case .closed:
            statusScope = .closed
        case .named(let hint):
            if let statusId = resolve(
                hint,
                in: metadata.statuses,
                name: \IssueStatus.name,
                id: \IssueStatus.id,
                unresolvedHints: &unresolvedHints
            ) {
                statusScope = .specific(id: statusId)
            } else {
                statusScope = .any
            }
        }

        let assignee: AssigneeScope?
        switch interpretation.assigneeHint {
        case nil:
            assignee = nil
        case .me:
            assignee = .me
        case .named(let hint):
            if let userId = resolve(
                hint,
                in: metadata.assignees,
                name: \User.name,
                id: \User.id,
                unresolvedHints: &unresolvedHints
            ) {
                assignee = .user(id: userId)
            } else {
                assignee = nil
            }
        }

        return (
            IssueSearchCriteria(
                keywords: interpretation.keywords,
                projectId: projectId,
                statusScope: statusScope,
                assignee: assignee,
                createdRange: searchRange(interpretation.createdRange),
                updatedRange: searchRange(interpretation.updatedRange)
            ),
            unresolvedHints
        )
    }

    private static func resolve<Item>(
        _ hint: String?,
        in items: [Item],
        name: KeyPath<Item, String>,
        id: KeyPath<Item, Int>,
        unresolvedHints: inout [String]
    ) -> Int? {
        guard let hint = normalizedHint(hint) else { return nil }
        let exact = items.first { normalized($0[keyPath: name]) == normalized(hint) }
        if let exact { return exact[keyPath: id] }

        let partial = items.first { normalized($0[keyPath: name]).contains(normalized(hint)) }
        if let partial { return partial[keyPath: id] }

        unresolvedHints.append(hint)
        return nil
    }

    private static func normalizedHint(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func searchRange(_ range: InterpretedDateRange?) -> SearchDateRange? {
        guard let range else { return nil }
        return SearchDateRange(
            from: range.from.flatMap { dateFormatter.date(from: $0) },
            to: range.to.flatMap { dateFormatter.date(from: $0) }
        )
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
