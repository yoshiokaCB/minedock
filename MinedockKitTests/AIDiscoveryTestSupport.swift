import Foundation
import XCTest
@testable import MinedockKit

final class DiscoveryRedmineServiceSpy: RedmineService, @unchecked Sendable {
    var searchPages: [Result<Page<Issue>, AppError>] = []
    var candidateResults: [Result<[IssueSearchCandidate], AppError>] = []
    var candidateResultsByQuery: [String: Result<[IssueSearchCandidate], AppError>] = [:]
    var aggregateResults: [Result<ProjectIssueAggregate, AppError>] = []
    var candidateDelayNanoseconds: UInt64 = 0

    private(set) var searchCalls: [(IssueSearchCriteria, PageRequest)] = []
    private var recordedCandidateCalls:
        [(query: String, projectIdentifier: String?, limit: Int, allWords: Bool)] = []
    private let candidateLock = NSLock()
    private(set) var candidateCalls:
        [(query: String, projectIdentifier: String?, limit: Int, allWords: Bool)] {
        get {
            candidateLock.withLock { recordedCandidateCalls }
        }
        set {
            candidateLock.withLock { recordedCandidateCalls = newValue }
        }
    }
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
        let fallbackIndex = candidateLock.withLock {
            recordedCandidateCalls.append((query, projectIdentifier, limit, allWords))
            return recordedCandidateCalls.count - 1
        }
        if candidateDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: candidateDelayNanoseconds)
        }
        if let keyedResult = candidateResultsByQuery[query] {
            return keyedResult
        }
        return fallbackIndex < candidateResults.count ? candidateResults[fallbackIndex] : .success([])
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

final class DiscoveryRedmineServiceSpyTests: XCTestCase {
    func testQueryKeyedCandidateResultsRemainDeterministicAcrossConcurrentRuns() async {
        let queries = (1...5).map { "query-\($0)" }
        let expectedIDsByQuery = Dictionary(
            uniqueKeysWithValues: queries.enumerated().map { index, query in
                (query, [index + 1])
            }
        )
        let spy = DiscoveryRedmineServiceSpy()
        spy.candidateResultsByQuery = expectedIDsByQuery.mapValues { ids in
            .success(ids.map(Self.candidate))
        }
        spy.candidateResults = queries.reversed().enumerated().map { index, _ in
            .success([Self.candidate(100 + index)])
        }
        let context = RedmineServerContext.stub()
        var firstRun: [String: [Int]]?

        for iteration in 0..<10 {
            let actual = await withTaskGroup(
                of: (String, [Int]).self,
                returning: [String: [Int]].self
            ) { group in
                for (index, query) in queries.enumerated() {
                    group.addTask {
                        let delayRank = (index + iteration) % queries.count
                        try? await Task.sleep(nanoseconds: UInt64(delayRank) * 50_000)
                        let result = await spy.searchIssueCandidates(
                            context,
                            query: query,
                            projectIdentifier: "alpha",
                            limit: 20,
                            allWords: false
                        )
                        guard case .success(let candidates) = result else {
                            return (query, [])
                        }
                        return (query, candidates.map(\.id))
                    }
                }

                var resultsByQuery: [String: [Int]] = [:]
                for await (query, ids) in group {
                    resultsByQuery[query] = ids
                }
                return resultsByQuery
            }

            XCTAssertEqual(actual, expectedIDsByQuery)
            if let firstRun {
                XCTAssertEqual(actual, firstRun)
            } else {
                firstRun = actual
            }
        }
    }

    private static func candidate(_ id: Int) -> IssueSearchCandidate {
        IssueSearchCandidate(
            id: id,
            title: "Issue \(id)",
            excerpt: "Excerpt",
            isClosed: false,
            updatedOn: nil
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
