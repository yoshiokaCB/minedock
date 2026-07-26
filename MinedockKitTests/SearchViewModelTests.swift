import XCTest
@testable import MinedockKit

@MainActor
final class SearchViewModelTests: XCTestCase {
    func test段階1表示後にリランキング結果を反映する() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([naturalLanguagePlan]),
            .controlled
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome(ids: [11, 12], queries: ["認証", "auth"]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "認証を探す"

        let search = Task { await viewModel.submit() }
        // `yield`/`finish` の宛先となる continuation は `stream` 呼び出し時に登録される。
        // `runPhase` だけを待つと登録前に流し込んでしまい、以後終端しなくなる。
        await waitUntilStreamStarted(ai, kind: .searchReranking)

        XCTAssertEqual(viewModel.criteria?.projectId, 9)
        XCTAssertEqual(viewModel.criteria?.statusScope, .open)
        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [11, 12])
        XCTAssertEqual(viewModel.executedQueries, ["認証", "auth"])
        XCTAssertEqual(viewModel.runPhase, .reranking)
        XCTAssertEqual(viewModel.fixedResultSet?.baselineOrder.map(\.id), [11, 12])

        await ai.yield(
            #"{"ranked":[{"id":12,"score":95,"reason":"意図に一致"},{"id":11,"score":50,"reason":"関連"}]}"#
        )
        await ai.finish()
        await search.value

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [12, 11])
        XCTAssertEqual(viewModel.fixedResultSet?.baselineOrder.map(\.id), [11, 12])
        XCTAssertEqual(viewModel.relevanceByID[12]?.score, 95)
        XCTAssertEqual(viewModel.runPhase, .idle)
    }

    func testEmptyQuerySendsNothing() async {
        let ai = SessionAIServiceMock()
        let redmine = SearchRedmineServiceSpy()
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = " \n "

        await viewModel.submit()

        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
        XCTAssertTrue(redmine.searchCalls.isEmpty)
        XCTAssertTrue(redmine.expandedCalls.isEmpty)
    }

    func testAIDisabledUsesLegacySearchWithoutAI() async {
        let ai = SessionAIServiceMock(plans: [.fragments([naturalLanguagePlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.searchResults = [.success(page(ids: [1]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: false)
        viewModel.queryText = "auth failure"

        await viewModel.submit()

        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 0)
        XCTAssertEqual(viewModel.criteria?.keywords, ["auth", "failure"])
        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [1])
        XCTAssertNil(viewModel.fixedResultSet)
        XCTAssertTrue(redmine.expandedCalls.isEmpty)
    }

    func testBeginRunClearsPreviousDerivedState() async {
        let ai = SessionAIServiceMock(plans: [.fragments([naturalLanguagePlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [
            .success(outcome(
                ids: [1],
                queries: ["認証"],
                failedCount: 1,
                truncatedTotal: 120
            )),
            .success(outcome(ids: [2], queries: ["manual"]))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "認証を探す"
        await viewModel.submit()
        XCTAssertFalse(viewModel.notices.isEmpty)
        XCTAssertFalse(viewModel.executedQueries.isEmpty)

        redmine.expandedDelayNanoseconds = 200_000_000
        let adjustment = Task {
            await viewModel.updateCriteria(IssueSearchCriteria(keywords: ["manual"]))
        }
        await waitUntil { viewModel.runPhase == .fetching }

        XCTAssertTrue(viewModel.notices.contains { $0.kind == .queryExpansionSkipped })
        XCTAssertFalse(viewModel.notices.contains { $0.kind == .partialQueryFailure(count: 1) })
        XCTAssertFalse(viewModel.notices.contains { $0.kind == .candidateTruncated(total: 120) })
        XCTAssertTrue(viewModel.executedQueries.isEmpty)
        XCTAssertTrue(viewModel.relevanceByID.isEmpty)
        XCTAssertTrue(viewModel.unresolvedHints.isEmpty)
        XCTAssertNil(viewModel.fixedResultSet)

        viewModel.cancelSearch()
        await adjustment.value
    }

    func testCancelDuringFetchingRollsBackPreviousResults() async {
        let ai = SessionAIServiceMock()
        let redmine = SearchRedmineServiceSpy()
        redmine.searchResults = [.success(page(ids: [1])), .success(page(ids: [2]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: false)
        viewModel.queryText = "first"
        await viewModel.submit()

        redmine.searchDelayNanoseconds = 200_000_000
        viewModel.queryText = "second"
        let search = Task { await viewModel.submit() }
        await waitUntil { viewModel.runPhase == .fetching }
        viewModel.cancelSearch()
        await search.value

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [1])
        XCTAssertEqual(viewModel.runPhase, .idle)
    }

    func testCancelRerankingKeepsCommittedResultsAndFixedSet() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([keywordPlan]),
            .controlled
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome(ids: [3, 2, 1], queries: ["auth"]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        let search = Task { await viewModel.submit() }
        await waitUntilStreamStarted(ai, kind: .searchReranking)
        let displayed = viewModel.resultsState.value
        let fixed = viewModel.fixedResultSet

        viewModel.cancelReranking()
        await search.value

        XCTAssertEqual(viewModel.runPhase, .idle)
        XCTAssertEqual(viewModel.resultsState.value, displayed)
        XCTAssertEqual(viewModel.fixedResultSet, fixed)
    }

    func test新しい検索が先行するリランキング結果を棄却する() async {
        // 計画は種別キーで固定し、FIFO はリランクだけが消費する。両セッションが同じ
        // FIFO を共有すると、消費順のわずかなズレで run 2 の計画が run 1 用の
        // `.controlled`（終端しないストリーム）を掴んで停止しうるため。
        let ai = SessionAIServiceMock(
            plans: [
                .controlled,
                .fragments([
                    #"{"ranked":[{"id":9,"score":100,"reason":"新しい検索"}]}"#
                ])
            ],
            plansByKind: [
                .searchPlanning(mode: .keyword): .fragments([keywordPlan])
            ]
        )
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [
            .success(outcome(ids: [8, 6], queries: ["auth"])),
            .success(outcome(ids: [7, 9], queries: ["auth"]))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        let firstRun = Task { await viewModel.submit() }
        // `runPhase` はセッション呼び出しの直前に設定されるため、これを待つだけでは
        // ドライバが `stream` を呼ぶ前に中断が届きうる。その場合 `.controlled` が
        // 消費されずに残り、run 2 のリランクがそれを掴んで停止する。実際に
        // リランクのストリームが開始されたことを待って競合を排除する。
        await waitUntilStreamStarted(ai, kind: .searchReranking)

        viewModel.queryText = "new intent"
        await viewModel.submit()
        await firstRun.value

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [9, 7])
        XCTAssertEqual(viewModel.fixedResultSet?.baselineOrder.map(\.id), [7, 9])
        XCTAssertNil(viewModel.relevanceByID[8])
        XCTAssertEqual(viewModel.runPhase, .idle)
    }

    func testCancelSearchDuringRerankingDoesNotRollBackCommittedResults() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([keywordPlan]),
            .controlled
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome(ids: [4, 2], queries: ["auth"]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        let search = Task { await viewModel.submit() }
        await waitUntilStreamStarted(ai, kind: .searchReranking)
        let committed = viewModel.resultsState.value

        viewModel.cancelSearch()
        await search.value

        XCTAssertEqual(viewModel.resultsState.value, committed)
        XCTAssertEqual(viewModel.fixedResultSet?.displayOrder.map(\.id), [4, 2])
    }

    func testZeroCandidatesEndsWithoutReranking() async {
        let viewModel = await makeAIViewModel(
            plan: keywordPlan,
            outcome: outcome(ids: [], queries: ["auth"])
        )

        XCTAssertEqual(viewModel.runPhase, .idle)
        XCTAssertEqual(viewModel.resultsState.value?.items, [])
    }

    func testFilterOnlyEndsWithoutRerankingOrNotice() async {
        let ai = SessionAIServiceMock(plans: [.fragments([filterOnlyPlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome(ids: [7], queries: []))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "先月更新されたチケット"

        await viewModel.submit()

        XCTAssertEqual(redmine.expandedCalls.first?.plan.queries, [])
        XCTAssertEqual(viewModel.runPhase, .idle)
        XCTAssertTrue(viewModel.notices.isEmpty)
    }

    func testUnsupportedExpandedSearchFallsBackToLegacyAndNotifies() async {
        let ai = SessionAIServiceMock(plans: [.fragments([keywordPlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.failure(.unsupported("unsupported"))]
        redmine.searchResults = [.success(page(ids: [9]))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"

        await viewModel.submit()

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [9])
        XCTAssertNil(viewModel.fixedResultSet)
        XCTAssertEqual(redmine.searchCalls.count, 1)
        XCTAssertTrue(viewModel.notices.contains { $0.kind == .rerankingUnavailable })
        XCTAssertEqual(viewModel.runPhase, .idle)
    }

    func testリランキング失敗時もRedmine順と非空結果を維持する() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([keywordPlan]),
            .fragments(["壊れたJSON"])
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [
            .success(outcome(ids: [3, 1, 2], queries: ["auth"]))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"

        await viewModel.submit()

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [3, 1, 2])
        XCTAssertEqual(viewModel.fixedResultSet?.displayOrder.map(\.id), [3, 1, 2])
        XCTAssertFalse(viewModel.resultsState.value?.items.isEmpty ?? true)
        XCTAssertTrue(viewModel.notices.contains { $0.kind == .rerankingUnavailable })
        XCTAssertEqual(viewModel.runPhase, .idle)
    }

    func testAllQueriesFailureShowsError() async {
        let ai = SessionAIServiceMock(plans: [.fragments([keywordPlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.failure(.network("offline"))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"

        await viewModel.submit()

        XCTAssertEqual(viewModel.resultsState.error, .network("offline"))
        XCTAssertEqual(viewModel.runPhase, .idle)
        XCTAssertNil(viewModel.fixedResultSet)
    }

    func testPartialFailureAndTruncationNotifyOnceAndContinueToReranking() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([keywordPlan]),
            .fragments([#"{"ranked":[]}"#])
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome(
            ids: [1],
            queries: ["auth"],
            failedCount: 2,
            truncatedTotal: 150
        ))]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"

        await viewModel.submit()

        XCTAssertEqual(viewModel.runPhase, .idle)
        XCTAssertEqual(
            viewModel.notices.filter { $0.kind == .partialQueryFailure(count: 2) }.count,
            1
        )
        XCTAssertEqual(
            viewModel.notices.filter { $0.kind == .candidateTruncated(total: 150) }.count,
            1
        )
        let aiCallCount = await ai.streamCallCount
        XCTAssertEqual(aiCallCount, 2)
    }

    func testFixedSetPagingIsLocalAndPreservesExistingOrder() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([keywordPlan]),
            .fragments([#"{"ranked":[]}"#])
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome(ids: [5, 3, 4, 1, 2], queries: ["auth"]))]
        let viewModel = makeViewModel(
            ai: ai,
            redmine: redmine,
            enabled: true,
            pageLimit: 2
        )
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        await viewModel.submit()
        let callsBeforePaging = redmine.totalSearchCallCount

        await viewModel.loadNextPage()

        XCTAssertEqual(redmine.totalSearchCallCount, callsBeforePaging)
        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [5, 3, 4, 1])
    }

    func testLegacyPagingFetchesAndAppendsNextPage() async {
        let ai = SessionAIServiceMock()
        let redmine = SearchRedmineServiceSpy()
        redmine.searchResults = [
            .success(Page(items: issues([1]), offset: 0, limit: 2, totalCount: 3)),
            .success(Page(items: issues([2]), offset: 2, limit: 2, totalCount: 3))
        ]
        let viewModel = makeViewModel(
            ai: ai,
            redmine: redmine,
            enabled: false,
            pageLimit: 2
        )
        viewModel.queryText = "auth"
        await viewModel.submit()

        await viewModel.loadNextPage()

        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [1, 2])
        XCTAssertEqual(redmine.searchCalls.map(\.page.offset), [0, 2])
    }

    func testCriteriaAdjustmentReusesOrFallsBackWithoutPlanningAndKeepsIntent() async {
        let ai = SessionAIServiceMock(plans: [
            .fragments([reusablePlan]),
            .fragments([#"{"ranked":[]}"#]),
            .fragments([#"{"ranked":[]}"#]),
            .fragments([#"{"ranked":[]}"#])
        ])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [
            .success(outcome(ids: [1], queries: ["auth failure", "認証 エラー"])),
            .success(outcome(ids: [2], queries: ["auth failure", "認証 エラー"])),
            .success(outcome(ids: [3], queries: ["manual term"]))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.queryText = "認証障害を探す"
        await viewModel.submit()
        let intent = viewModel.searchIntent

        await viewModel.updateCriteria(
            IssueSearchCriteria(keywords: [" failure ", "auth"], statusScope: .closed)
        )
        await viewModel.updateCriteria(IssueSearchCriteria(keywords: [" manual ", "term"]))

        let streamedTasks = await ai.streamedTasks
        XCTAssertEqual(
            streamedTasks.filter {
                if case .searchPlanning = $0.kind { return true }
                return false
            }.count,
            1
        )
        XCTAssertEqual(viewModel.searchIntent, intent)
        XCTAssertEqual(redmine.expandedCalls[1].plan.queries, ["auth failure", "認証 エラー"])
        XCTAssertEqual(redmine.expandedCalls[2].plan.queries, ["manual term"])
        XCTAssertTrue(viewModel.notices.contains { $0.kind == .queryExpansionSkipped })
    }

    func testRemovingAllKeywordsUsesFilterOnlyPath() async {
        let ai = SessionAIServiceMock(plans: [.fragments([keywordPlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [
            .success(outcome(ids: [1], queries: ["auth"])),
            .success(outcome(ids: [2], queries: []))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        await viewModel.submit()

        await viewModel.updateCriteria(
            IssueSearchCriteria(keywords: [" ", "\n"], statusScope: .open)
        )

        XCTAssertEqual(redmine.expandedCalls.last?.plan.queries, [])
        XCTAssertEqual(viewModel.runPhase, .idle)
    }

    func testFallbackQueryIsTruncatedToTheSearchQueryLengthLimit() async {
        let ai = SessionAIServiceMock(plans: [.fragments([keywordPlan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [
            .success(outcome(ids: [1], queries: ["auth"])),
            .success(outcome(ids: [2], queries: []))
        ]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        await viewModel.submit()

        // 計画パーサを通らない縮退経路でも、q パラメータの長さ上限を超えないこと。
        let longKeyword = String(repeating: "あ", count: 500)
        await viewModel.updateCriteria(IssueSearchCriteria(keywords: [longKeyword]))

        let queries = redmine.expandedCalls.last?.plan.queries ?? []
        XCTAssertEqual(queries.count, 1)
        XCTAssertEqual(
            queries.first?.count,
            AIInputBudget.candidateSearchQueryMaxCharacters
        )
    }

    private func makeAIViewModel(
        plan: String,
        outcome: ExpandedSearchOutcome
    ) async -> SearchViewModel {
        let ai = SessionAIServiceMock(plans: [.fragments([plan])])
        let redmine = SearchRedmineServiceSpy()
        redmine.expandedResults = [.success(outcome)]
        let viewModel = makeViewModel(ai: ai, redmine: redmine, enabled: true)
        viewModel.inputMode = .keyword
        viewModel.queryText = "auth"
        await viewModel.submit()
        return viewModel
    }

    private func makeViewModel(
        ai: SessionAIServiceMock,
        redmine: SearchRedmineServiceSpy,
        enabled: Bool,
        pageLimit: Int = PageRequest.defaultLimit
    ) -> SearchViewModel {
        let store = InMemoryAIConfigurationStore(configuration: AIConfiguration(
            isEnabled: enabled,
            modelId: "model",
            region: "ap-northeast-1",
            hasConsentedToExternalTransfer: enabled
        ))
        let credentials = InMemoryAICredentialStore(
            credential: BedrockCredential(
                accessKeyId: "a",
                secretAccessKey: "s",
                sessionToken: nil
            )
        )
        let settings = AISettingsController(
            configurationStore: store,
            credentialStore: credentials,
            aiService: ai
        )
        return SearchViewModel(
            context: RedmineServerContext(
                serverId: ServerID(),
                baseURL: URL(string: "https://redmine.example.com")!,
                contentFormat: .markdown,
                apiKey: "key"
            ),
            projects: [Project(id: 9, identifier: "alpha", name: "Alpha")],
            filterMetadata: IssueFilterMetadata(),
            redmineService: redmine,
            settingsController: settings,
            planningSession: SearchPlanningSession(
                runner: AIStructuredTaskRunner(service: ai)
            ),
            rerankingSession: SearchRerankingSession(
                runner: AIStructuredTaskRunner(service: ai)
            ),
            pageLimit: pageLimit
        )
    }

    private func waitUntil(
        _ predicate: @escaping @MainActor () -> Bool
    ) async {
        for _ in 0..<100 where !predicate() {
            await Task.yield()
        }
    }

    /// 指定した種別のストリームがモックで実際に開始されるまで待つ。
    private func waitUntilStreamStarted(
        _ ai: SessionAIServiceMock,
        kind: AITaskKind
    ) async {
        for _ in 0..<200 {
            if await ai.streamedTasks.contains(where: { $0.kind == kind }) { return }
            await Task.yield()
        }
        XCTFail("種別 \(kind) のストリームが開始されなかった")
    }

    private func outcome(
        ids: [Int],
        queries: [String],
        failedCount: Int = 0,
        truncatedTotal: Int? = nil
    ) -> ExpandedSearchOutcome {
        ExpandedSearchOutcome(
            issues: issues(ids),
            votesByID: Dictionary(uniqueKeysWithValues: ids.map { ($0, 1) }),
            executedQueries: queries,
            failedQueries: (0..<failedCount).map {
                FailedSearchQuery(query: "failed-\($0)", error: .network("offline"))
            },
            didTruncateCandidates: truncatedTotal != nil,
            totalCandidateCount: truncatedTotal ?? ids.count
        )
    }

    private func page(ids: [Int]) -> Page<Issue> {
        Page(items: issues(ids), offset: 0, limit: 25, totalCount: ids.count)
    }

    private func issues(_ ids: [Int]) -> [Issue] {
        ids.map { Issue(id: $0, subject: "#\($0)", description: "") }
    }

    private var keywordPlan: String {
        #"{"queries":["auth"]}"#
    }

    private var reusablePlan: String {
        #"{"queries":["auth failure","認証 エラー"],"keywords":["auth","failure"],"project":null,"status":"any","assignee":null,"created_from":null,"created_to":null,"updated_from":null,"updated_to":null}"#
    }

    private var naturalLanguagePlan: String {
        #"{"queries":["認証","auth"],"keywords":["auth"],"project":"alpha","status":"open","assignee":null,"created_from":null,"created_to":null,"updated_from":null,"updated_to":null}"#
    }

    private var filterOnlyPlan: String {
        #"{"queries":[],"keywords":[],"project":"alpha","status":"open","assignee":null,"created_from":null,"created_to":null,"updated_from":null,"updated_to":null}"#
    }
}

private final class SearchRedmineServiceSpy: RedmineService, @unchecked Sendable {
    struct ExpandedCall {
        let plan: ExpandedSearchPlan
        let criteria: IssueSearchCriteria
    }

    struct SearchCall {
        let criteria: IssueSearchCriteria
        let page: PageRequest
    }

    var expandedResults: [Result<ExpandedSearchOutcome, AppError>] = []
    var searchResults: [Result<Page<Issue>, AppError>] = []
    var expandedDelayNanoseconds: UInt64 = 0
    var searchDelayNanoseconds: UInt64 = 0
    private(set) var expandedCalls: [ExpandedCall] = []
    private(set) var searchCalls: [SearchCall] = []

    var totalSearchCallCount: Int {
        expandedCalls.count + searchCalls.count
    }

    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError> {
        expandedCalls.append(ExpandedCall(plan: plan, criteria: criteria))
        let index = expandedCalls.count - 1
        if expandedDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: expandedDelayNanoseconds)
        }
        return index < expandedResults.count
            ? expandedResults[index]
            : .success(Self.emptyOutcome)
    }

    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError> {
        searchCalls.append(SearchCall(criteria: criteria, page: page))
        let index = searchCalls.count - 1
        if searchDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: searchDelayNanoseconds)
        }
        return index < searchResults.count
            ? searchResults[index]
            : .success(Page(items: [], offset: page.offset, limit: page.limit, totalCount: 0))
    }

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

    func loadFilterMetadata(
        _ ctx: RedmineServerContext,
        projectId: String
    ) async -> Result<IssueFilterMetadata, AppError> {
        .success(IssueFilterMetadata())
    }

    private static let emptyOutcome = ExpandedSearchOutcome(
        issues: [],
        votesByID: [:],
        executedQueries: [],
        failedQueries: [],
        didTruncateCandidates: false,
        totalCandidateCount: 0
    )
}
