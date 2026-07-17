import Foundation
@testable import MinedockKit

final class DiscoveryRedmineServiceSpy: RedmineService, @unchecked Sendable {
    var searchPages: [Result<Page<Issue>, AppError>] = []
    var candidateResults: [Result<[IssueSearchCandidate], AppError>] = []
    var aggregateResults: [Result<ProjectIssueAggregate, AppError>] = []
    var candidateDelayNanoseconds: UInt64 = 0

    private(set) var searchCalls: [(IssueSearchCriteria, PageRequest)] = []
    private(set) var candidateCalls: [(query: String, projectIdentifier: String?, limit: Int, allWords: Bool)] = []
    private(set) var aggregateProjects: [Project] = []

    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        searchCalls.append((criteria, page))
        let index = searchCalls.count - 1
        return index < searchPages.count
            ? searchPages[index]
            : .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func searchIssueCandidates(
        _ ctx: RedmineServerContext,
        query: String,
        projectIdentifier: String?,
        limit: Int,
        allWords: Bool
    ) async -> Result<[IssueSearchCandidate], AppError> {
        candidateCalls.append((query, projectIdentifier, limit, allWords))
        if candidateDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: candidateDelayNanoseconds)
        }
        let index = candidateCalls.count - 1
        return index < candidateResults.count ? candidateResults[index] : .success([])
    }

    func loadProjectIssueAggregate(
        _ ctx: RedmineServerContext,
        project: Project
    ) async -> Result<ProjectIssueAggregate, AppError> {
        aggregateProjects.append(project)
        let index = aggregateProjects.count - 1
        return index < aggregateResults.count
            ? aggregateResults[index]
            : .success(Self.emptyAggregate(project.name))
    }

    // MARK: - 本スパイでは使わないコア読み取り系の最小スタブ（プロトコル準拠のため）

    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError> {
        .success(RedmineUser(id: 1, displayName: "Tester"))
    }

    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError> {
        .success([])
    }

    func loadIssues(
        _ ctx: RedmineServerContext,
        filter: IssueFilter,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError> {
        .failure(.notFound)
    }

    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> {
        .success(IssueFilterMetadata())
    }

    func loadWikiIndex(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<[WikiPageSummary], AppError> {
        .success([])
    }

    func loadWikiPage(
        _ ctx: RedmineServerContext,
        projectId: String,
        title: String
    ) async -> Result<WikiPage, AppError> {
        .failure(.notFound)
    }

    static func emptyAggregate(_ projectName: String = "Alpha") -> ProjectIssueAggregate {
        ProjectIssueAggregate(
            projectName: projectName,
            totalIssueCount: 0,
            statusDistribution: [],
            recentIssues: [],
            highPriorityOpenIssues: []
        )
    }
}

@MainActor
func waitForDiscoveryCondition(_ condition: @escaping () async -> Bool) async {
    for _ in 0..<200 {
        if await condition() { return }
        await Task.yield()
    }
}
