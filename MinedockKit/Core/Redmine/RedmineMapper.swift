import Foundation

/// DTO → ドメインモデル変換（タスク 3.2）。
///
/// インフラ層の DTO をドメイン型へ変換し、ViewModel へ DTO を漏らさない。
/// Alpha リソースの欠落フィールドに耐性を持たせ、欠落時は安全な既定値へフォールバックする。
enum RedmineMapper {

    /// Redmine の日時文字列（ISO8601、例: 2024-01-02T03:04:05Z）をパースする。
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// `due_date` 等の日付のみ（yyyy-MM-dd）をパースする。
    private static let dateOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func date(from string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        if let date = isoFormatter.date(from: string) { return date }
        return dateOnlyFormatter.date(from: string)
    }

    // MARK: - ユーザー

    static func user(from dto: RedmineUserDTO) -> RedmineUser {
        RedmineUser(id: dto.id, displayName: dto.displayName, mail: dto.mail)
    }

    /// `{ id, name }` 参照を `User` へ変換（id/name 欠落時は nil）。
    static func user(from reference: RedmineNamedReferenceDTO?) -> User? {
        guard let reference, let id = reference.id else { return nil }
        return User(id: id, name: reference.name ?? "")
    }

    // MARK: - プロジェクト

    static func project(from dto: ProjectDTO) -> Project {
        Project(
            id: dto.id,
            identifier: dto.identifier ?? String(dto.id),
            name: dto.name ?? dto.identifier ?? String(dto.id),
            parentId: dto.parent?.id
        )
    }

    static func projects(from page: Page<ProjectDTO>) -> Page<Project> {
        mapPage(page, project)
    }

    // MARK: - ステータス

    static func status(from dto: IssueStatusDTO) -> IssueStatus {
        IssueStatus(id: dto.id, name: dto.name ?? "", isClosed: dto.isClosed ?? false)
    }

    /// 参照値（`{ id, name }`）からステータスを構築する（チケット内 status 用）。
    static func status(from reference: RedmineNamedReferenceDTO?) -> IssueStatus? {
        guard let reference, let id = reference.id else { return nil }
        return IssueStatus(id: id, name: reference.name ?? "")
    }

    // MARK: - チケット

    static func journal(from dto: JournalDTO) -> Journal {
        Journal(
            id: dto.id,
            author: user(from: dto.user),
            notes: dto.notes ?? "",
            createdOn: date(from: dto.createdOn),
            updatedOn: date(from: dto.updatedOn)
        )
    }

    static func issue(from dto: IssueDTO) -> Issue {
        Issue(
            id: dto.id,
            subject: dto.subject ?? "",
            description: dto.description ?? "",
            status: status(from: dto.status),
            assignedTo: user(from: dto.assignedTo),
            priorityName: dto.priority?.name,
            dueDate: date(from: dto.dueDate),
            updatedOn: date(from: dto.updatedOn),
            journals: (dto.journals ?? []).map(journal)
        )
    }

    static func issues(from page: Page<IssueDTO>) -> Page<Issue> {
        mapPage(page, issue)
    }

    // MARK: - 検索・集約

    static func searchCandidate(from dto: SearchResultDTO) -> IssueSearchCandidate {
        IssueSearchCandidate(
            id: dto.id,
            title: dto.title ?? "",
            excerpt: dto.description ?? "",
            isClosed: dto.type?.localizedCaseInsensitiveContains("closed") == true,
            updatedOn: date(from: dto.datetime)
        )
    }

    static func searchCandidates(from page: Page<SearchResultDTO>) -> [IssueSearchCandidate] {
        page.items.map(searchCandidate)
    }

    /// 最新 100 件の母集団と優先度上位の未解決チケットから集約を構築する。
    static func projectIssueAggregate(
        projectName: String,
        recentPage: Page<IssueDTO>,
        highPriorityOpenPage: Page<IssueDTO>
    ) -> ProjectIssueAggregate {
        var statusOrder: [String] = []
        var statusCounts: [String: Int] = [:]
        for dto in recentPage.items {
            let name = dto.status?.name ?? "不明"
            if statusCounts[name] == nil {
                statusOrder.append(name)
            }
            statusCounts[name, default: 0] += 1
        }

        return ProjectIssueAggregate(
            projectName: projectName,
            totalIssueCount: recentPage.totalCount,
            statusDistribution: statusOrder.map {
                StatusCount(statusName: $0, count: statusCounts[$0, default: 0])
            },
            recentIssues: recentPage.items.prefix(20).map(aggregateDigest),
            highPriorityOpenIssues: highPriorityOpenPage.items.prefix(15).map(aggregateDigest)
        )
    }

    private static func aggregateDigest(from dto: IssueDTO) -> AggregateIssueDigest {
        AggregateIssueDigest(
            id: dto.id,
            subject: dto.subject ?? "",
            statusName: dto.status?.name ?? "不明",
            updatedOn: date(from: dto.updatedOn)
        )
    }

    // MARK: - Wiki

    static func wikiSummary(from dto: WikiPageSummaryDTO) -> WikiPageSummary {
        WikiPageSummary(
            title: dto.title,
            parentTitle: dto.parentTitle,
            updatedOn: date(from: dto.updatedOn)
        )
    }

    static func wikiPage(from dto: WikiPageDTO) -> WikiPage {
        WikiPage(
            title: dto.title,
            text: dto.text ?? "",
            updatedOn: date(from: dto.updatedOn),
            author: dto.author?.name
        )
    }

    // MARK: - フィルタメタデータ

    /// ステータス・メンバーシップ・優先度からフィルタメタデータを構築する。
    ///
    /// 担当者はメンバーシップのユーザーを重複排除して抽出する。
    static func filterMetadata(
        statuses statusDTOs: [IssueStatusDTO],
        memberships membershipDTOs: [MembershipDTO],
        priorities: [String] = []
    ) -> IssueFilterMetadata {
        let mappedStatuses = statusDTOs.map(status)

        var seen = Set<Int>()
        var assignees: [User] = []
        for membership in membershipDTOs {
            guard let candidate = user(from: membership.user) else { continue }
            if seen.insert(candidate.id).inserted {
                assignees.append(candidate)
            }
        }

        return IssueFilterMetadata(
            statuses: mappedStatuses,
            assignees: assignees,
            priorities: priorities
        )
    }

    // MARK: - 作成フォームメタデータ

    static func tracker(from dto: TrackerDTO) -> Tracker {
        Tracker(id: dto.id, name: dto.name ?? "")
    }

    static func issuePriority(from dto: IssuePriorityDTO) -> IssuePriority {
        IssuePriority(id: dto.id, name: dto.name ?? "", isDefault: dto.isDefault ?? false)
    }

    static func creationMetadata(
        trackers trackerDTOs: [TrackerDTO],
        priorities priorityDTOs: [IssuePriorityDTO]
    ) -> IssueCreationMetadata {
        IssueCreationMetadata(
            trackers: trackerDTOs.map(tracker),
            priorities: priorityDTOs.map(issuePriority)
        )
    }

    // MARK: - 補助

    private static func mapPage<A, B>(_ page: Page<A>, _ transform: (A) -> B) -> Page<B> {
        Page(
            items: page.items.map(transform),
            offset: page.offset,
            limit: page.limit,
            totalCount: page.totalCount
        )
    }
}
