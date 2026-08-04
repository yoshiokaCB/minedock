import XCTest
@testable import MinedockKit

/// ai-search-discovery Wave 5: プライバシーガード・中断・サーバースコープの横断検証。
@MainActor
final class AIDiscoveryCrossCuttingTests: XCTestCase {
    func testDisabledFeatureGroupNeverSendsToBedrock() async {
        let client = AIDiscoveryBedrockClientSpy()
        let service = makeService(
            configuration: Self.configuration(isEnabled: false, consented: true),
            credential: Self.credential,
            client: client
        )

        await exerciseFeatureGroupWithGuardedService(service)

        let sentTasks = await client.sentTasks
        XCTAssertTrue(sentTasks.isEmpty, "AI OFF 中は4機能のどの経路からも外部送信してはならない")
    }

    func testMissingConsentCannotEnableAndFeatureGroupNeverSendsToBedrock() async {
        let client = AIDiscoveryBedrockClientSpy()
        let configurationStore = InMemoryAIConfigurationStore(
            configuration: Self.configuration(isEnabled: false, consented: false)
        )
        let credentialStore = InMemoryAICredentialStore(credential: Self.credential)
        let service = DefaultAIService(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            client: client
        )
        let controller = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: service
        )

        guard case .failure(.consentRequired) = controller.setEnabled(true) else {
            return XCTFail("外部送信への同意なしでは AI を有効化できないことを期待")
        }
        XCTAssertFalse(controller.isEnabled)

        await exerciseFeatureGroupWithGuardedService(service)

        let sentTasks = await client.sentTasks
        XCTAssertTrue(sentTasks.isEmpty, "同意未取得では4機能のどの経路からも外部送信してはならない")
    }

    func testAIServicePreSendGuardBlocksIncompleteConfigurationAndAllowsCompleteConfiguration() async {
        let guardedCases: [(AIConfiguration, BedrockCredential?, AIError)] = [
            (Self.configuration(isEnabled: false, consented: true), Self.credential, .disabled),
            (Self.configuration(isEnabled: true, consented: true), nil, .notConfigured),
            (Self.configuration(isEnabled: true, consented: true, modelId: ""), Self.credential, .notConfigured),
            (Self.configuration(isEnabled: true, consented: true, region: ""), Self.credential, .notConfigured),
        ]

        for (configuration, credential, expectedError) in guardedCases {
            let client = AIDiscoveryBedrockClientSpy(finishesImmediately: true)
            let service = makeService(
                configuration: configuration,
                credential: credential,
                client: client
            )

            let result = await service.stream(Self.searchTask)

            guard case .failure(let error) = result else {
                XCTFail("送信前ガードによる拒否を期待")
                continue
            }
            XCTAssertEqual(error, expectedError)
            let sentTasks = await client.sentTasks
            XCTAssertTrue(sentTasks.isEmpty, "送信前ガード不成立時は Bedrock client に到達してはならない")
        }

        let allowedClient = AIDiscoveryBedrockClientSpy(finishesImmediately: true)
        let allowedService = makeService(
            configuration: Self.configuration(isEnabled: true, consented: true),
            credential: Self.credential,
            client: allowedClient
        )

        guard case .success = await allowedService.stream(Self.searchTask) else {
            return XCTFail("有効化・認証情報・接続設定が完備した場合は送信開始を期待")
        }
        await waitUntil { await allowedClient.streamCallCount == 1 }
        let sentTasks = await allowedClient.sentTasks
        XCTAssertEqual(sentTasks.map(\.kind), [.searchPlanning(mode: .naturalLanguage)])
    }

    func testDisabledAISearchPlanningAndRerankingNeverSendExternally() async {
        let client = AIDiscoveryBedrockClientSpy(finishesImmediately: true)
        let service = makeService(
            configuration: Self.configuration(isEnabled: false, consented: true),
            credential: Self.credential,
            client: client
        )
        let planning = SearchPlanningSession(
            runner: AIStructuredTaskRunner(service: service)
        )
        let reranking = SearchRerankingSession(
            runner: AIStructuredTaskRunner(service: service)
        )

        let planOutcome = await planning.plan(
            query: "認証の問題",
            mode: .naturalLanguage,
            referenceDate: Date()
        )
        let rerankOutcome = await reranking.rerank(
            intentText: "認証の問題",
            candidates: [Self.issue(1, subject: "Active candidate")]
        )

        XCTAssertEqual(planOutcome, .fallback(reason: .aiUnavailable))
        XCTAssertEqual(rerankOutcome, .unavailable(reason: .aiUnavailable))
        let streamCallCount = await client.streamCallCount
        XCTAssertEqual(streamCallCount, 0)
        let sentTasks = await client.sentTasks
        XCTAssertTrue(sentTasks.isEmpty)
    }

    func testTurningAIOffCancelsInFlightSearchPlanningAndRerankingTogether() async {
        let client = AIDiscoveryBedrockClientSpy()
        let configurationStore = InMemoryAIConfigurationStore(
            configuration: Self.configuration(isEnabled: true, consented: true)
        )
        let credentialStore = InMemoryAICredentialStore(credential: Self.credential)
        let service = DefaultAIService(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            client: client
        )
        let cancelRecordingService = CancelRecordingAIService(base: service)
        let controller = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: cancelRecordingService
        )
        let planning = SearchPlanningSession(
            runner: AIStructuredTaskRunner(service: cancelRecordingService)
        )
        let reranking = SearchRerankingSession(
            runner: AIStructuredTaskRunner(service: cancelRecordingService)
        )

        let planningRun = Task {
            await planning.plan(
                query: "認証の問題",
                mode: .naturalLanguage,
                referenceDate: Date()
            )
        }
        await waitUntil {
            await client.sentTasks.contains {
                $0.kind == .searchPlanning(mode: .naturalLanguage)
            }
        }
        let rerankingRun = Task {
            await reranking.rerank(
                intentText: "認証の問題",
                candidates: [Self.issue(1, subject: "Active candidate")]
            )
        }
        await waitUntil {
            await client.sentTasks.contains { $0.kind == .searchReranking }
        }

        guard case .success = controller.setEnabled(false) else {
            return XCTFail("AI OFF 切り替えの成功を期待")
        }

        let planningOutcome = await planningRun.value
        let rerankingOutcome = await rerankingRun.value
        XCTAssertEqual(planningOutcome, .cancelled)
        XCTAssertEqual(rerankingOutcome, .cancelled)
        XCTAssertEqual(planning.phase, .idle)
        XCTAssertEqual(reranking.phase, .idle)
        let cancelAllCallCount = await cancelRecordingService.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 1)
    }

    func testPreSendGuardsBlockIncompleteSettingsAndRerankingUsesOnlyActiveServerCandidates() async {
        let guardedCases: [(AIConfiguration, BedrockCredential?)] = [
            (Self.configuration(isEnabled: false, consented: true), Self.credential),
            (Self.configuration(isEnabled: false, consented: false), Self.credential),
            (Self.configuration(isEnabled: true, consented: true), nil),
            (Self.configuration(isEnabled: true, consented: true, modelId: ""), Self.credential),
        ]

        for (configuration, credential) in guardedCases {
            let client = AIDiscoveryBedrockClientSpy(finishesImmediately: true)
            let service = makeService(
                configuration: configuration,
                credential: credential,
                client: client
            )
            let planning = SearchPlanningSession(
                runner: AIStructuredTaskRunner(service: service)
            )
            let reranking = SearchRerankingSession(
                runner: AIStructuredTaskRunner(service: service)
            )

            _ = await planning.plan(
                query: "guarded",
                mode: .keyword,
                referenceDate: Date()
            )
            _ = await reranking.rerank(
                intentText: "guarded",
                candidates: [Self.issue(1, subject: "Guarded candidate")]
            )

            let streamCallCount = await client.streamCallCount
            XCTAssertEqual(streamCallCount, 0)
        }

        let activeServerID = ServerID()
        let foreignServerID = ServerID()
        let activeIssue = Self.issue(101, subject: "ACTIVE-CANDIDATE")
        let foreignIssue = Self.issue(202, subject: "FOREIGN-CANDIDATE")
        let query = "shared-query"
        let redmine = CrossCuttingExpandedSearchSpy()
        redmine.candidatesByQuery = [
            query: [
                activeServerID: [activeIssue],
                foreignServerID: [foreignIssue],
            ],
        ]
        let ai = SessionAIServiceMock(
            plansByKind: [
                .searchPlanning(mode: .keyword): .fragments([
                    #"{"queries":["shared-query"]}"#,
                ]),
                .searchReranking: .fragments([
                    #"{"ranked":[{"id":101,"score":90,"reason":"match"}]}"#,
                ]),
            ]
        )
        let context = RedmineServerContext(
            serverId: activeServerID,
            baseURL: URL(string: "https://active.example.com")!,
            contentFormat: .markdown,
            apiKey: "active-key"
        )
        let viewModel = makeSearchViewModel(
            context: context,
            ai: ai,
            redmine: redmine
        )
        viewModel.inputMode = .keyword
        viewModel.queryText = "active search"

        await viewModel.submit()

        XCTAssertEqual(redmine.requestedServerIDs, [activeServerID])
        XCTAssertEqual(redmine.requestedQueries, [[query]])
        XCTAssertEqual(viewModel.resultsState.value?.items.map(\.id), [activeIssue.id])
        let streamedTasks = await ai.streamedTasks
        let rerankingTask = streamedTasks.first { $0.kind == .searchReranking }
        XCTAssertTrue(rerankingTask?.userContent.contains("ACTIVE-CANDIDATE") == true)
        XCTAssertFalse(rerankingTask?.userContent.contains("FOREIGN-CANDIDATE") == true)
    }

    func testTurningAIOffCancelsAllInFlightDiscoveryRequests() async {
        let client = AIDiscoveryBedrockClientSpy()
        let configurationStore = InMemoryAIConfigurationStore(
            configuration: Self.configuration(isEnabled: true, consented: true)
        )
        let credentialStore = InMemoryAICredentialStore(credential: Self.credential)
        let service = DefaultAIService(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            client: client
        )
        let cancelRecordingService = CancelRecordingAIService(base: service)
        let controller = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: cancelRecordingService
        )

        let search = SearchPlanningSession(
            runner: AIStructuredTaskRunner(service: cancelRecordingService)
        )
        let relatedRedmine = DiscoveryRedmineServiceSpy()
        relatedRedmine.candidateResults = [.success([Self.candidate(2)])]
        let related = RelatedIssuesSession(
            context: .stub(),
            issue: Issue(id: 1, subject: "Auth", description: "Details"),
            projectIdentifier: "alpha",
            redmineService: relatedRedmine,
            runner: AIStructuredTaskRunner(service: cancelRecordingService)
        )
        let duplicateRedmine = DiscoveryRedmineServiceSpy()
        duplicateRedmine.candidateResults = [.success([Self.candidate(3)])]
        let duplicate = DuplicateDetectionSession(
            context: .stub(),
            projectIdentifier: "alpha",
            redmineService: duplicateRedmine,
            runner: AIStructuredTaskRunner(service: cancelRecordingService)
        )
        let summaryRedmine = DiscoveryRedmineServiceSpy()
        summaryRedmine.aggregateResults = [.success(Self.aggregate)]
        let summary = ProjectSummarySession(
            context: .stub(),
            project: Self.project,
            redmineService: summaryRedmine,
            service: cancelRecordingService
        )

        let searchRun = Task {
            await search.plan(
                query: "認証の問題",
                mode: .naturalLanguage,
                referenceDate: Date()
            )
        }
        await waitUntil { await client.streamCallCount == 1 }
        let relatedRun = Task { await related.run() }
        await waitUntil { await client.streamCallCount == 2 }
        let duplicateRun = Task { await duplicate.check(subject: "Auth", description: "Failure") }
        await waitUntil { await client.streamCallCount == 3 }
        let summaryRun = Task { await summary.run() }
        await waitUntil { await client.streamCallCount == 4 }

        guard case .success = controller.setEnabled(false) else {
            return XCTFail("AI OFF 切り替えの成功を期待")
        }

        let searchOutcome = await searchRun.value
        await relatedRun.value
        let duplicateOutcome = await duplicateRun.value
        await summaryRun.value

        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(searchOutcome, .cancelled)
        XCTAssertEqual(search.phase, .idle)
        XCTAssertEqual(related.phase, .idle)
        XCTAssertEqual(duplicateOutcome, .skipped(reason: .failed))
        XCTAssertFalse(duplicate.isChecking)
        XCTAssertEqual(summary.phase, .idle)
        let cancelAllCallCount = await cancelRecordingService.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 1)
        let sentTasks = await client.sentTasks
        let sentKinds = sentTasks.map(\.kind)
        XCTAssertEqual(sentKinds.count, 4)
        XCTAssertTrue(sentKinds.contains(.searchPlanning(mode: .naturalLanguage)))
        XCTAssertTrue(sentKinds.contains(.relatedIssuesRanking))
        XCTAssertTrue(sentKinds.contains(.duplicateDetection))
        XCTAssertTrue(sentKinds.contains(.projectSummary))
    }

    func testCancellingOneSessionDoesNotInterruptAnotherFeatureSession() async {
        let client = AIDiscoveryBedrockClientSpy()
        let service = makeService(
            configuration: Self.configuration(isEnabled: true, consented: true),
            credential: Self.credential,
            client: client
        )
        let search = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))
        let summaryRedmine = DiscoveryRedmineServiceSpy()
        summaryRedmine.aggregateResults = [.success(Self.aggregate)]
        let summary = ProjectSummarySession(
            context: .stub(),
            project: Self.project,
            redmineService: summaryRedmine,
            service: service
        )

        let searchRun = Task {
            await search.plan(
                query: "認証の問題",
                mode: .naturalLanguage,
                referenceDate: Date()
            )
        }
        await waitUntil { await client.streamCallCount == 1 }
        let summaryRun = Task { await summary.run() }
        await waitUntil { await client.streamCallCount == 2 }

        search.cancel()
        let searchOutcome = await searchRun.value
        XCTAssertEqual(searchOutcome, .cancelled)
        XCTAssertEqual(search.phase, .idle)

        await client.yield("新サーバーとは独立したサマリー", streamIndex: 1)
        await client.finish(streamIndex: 1)
        await summaryRun.value

        XCTAssertEqual(summary.phase, .completed(text: "新サーバーとは独立したサマリー"))
        let sentTasks = await client.sentTasks
        XCTAssertEqual(
            sentTasks.map(\.kind),
            [.searchPlanning(mode: .naturalLanguage), .projectSummary]
        )
    }

    func testSwitchingServersDiscardsOldServerSearchResultsThroughAppCoordinator() async throws {
        let redmine = DiscoveryRedmineServiceSpy()
        let oldIssue = Issue(id: 81, subject: "Old server result", description: "Old")
        redmine.searchPages = [
            .success(Page(items: [oldIssue], offset: 0, limit: 25, totalCount: 1))
        ]
        let client = AIDiscoveryBedrockClientSpy()
        let service = makeService(
            configuration: Self.configuration(isEnabled: false, consented: false),
            credential: nil,
            client: client
        )
        let settings = AISettingsController(
            configurationStore: InMemoryAIConfigurationStore(
                configuration: Self.configuration(isEnabled: false, consented: false)
            ),
            credentialStore: InMemoryAICredentialStore(),
            aiService: service
        )
        let setup = makeServerSetup()
        let coordinator = AppCoordinator(
            redmineService: redmine,
            keychainService: setup.keychain,
            serverStore: setup.store,
            cacheStore: SpyCacheStore(),
            contentRenderer: CompositeContentRenderer(),
            localFileService: DefaultLocalFileService(),
            aiService: service,
            aiSettingsController: settings,
            theme: .light
        )

        await coordinator.selectServer(setup.oldServer.id)
        coordinator.presentSearch()
        let oldSearch = try XCTUnwrap(coordinator.searchViewModel)
        oldSearch.queryText = "old"
        await oldSearch.submit()
        XCTAssertEqual(oldSearch.resultsState.value?.items, [oldIssue])

        await coordinator.selectServer(setup.newServer.id)

        XCTAssertEqual(coordinator.serverViewModel.activeContext?.serverId, setup.newServer.id)
        XCTAssertNil(coordinator.searchViewModel)
        coordinator.presentSearch()
        let freshSearch = try XCTUnwrap(coordinator.searchViewModel)
        XCTAssertTrue(freshSearch.resultsState.isIdle)
        XCTAssertNil(freshSearch.criteria)
        XCTAssertFalse(freshSearch === oldSearch)
    }

    // MARK: - Helpers

    private func exerciseFeatureGroupWithGuardedService(_ service: AIService) async {
        let search = SearchPlanningSession(runner: AIStructuredTaskRunner(service: service))
        let searchOutcome = await search.plan(
            query: "認証の問題",
            mode: .naturalLanguage,
            referenceDate: Date()
        )
        XCTAssertEqual(searchOutcome, .fallback(reason: .aiUnavailable))

        let relatedRedmine = DiscoveryRedmineServiceSpy()
        relatedRedmine.candidateResults = [.success([Self.candidate(2)])]
        let related = RelatedIssuesSession(
            context: .stub(),
            issue: Issue(id: 1, subject: "Auth", description: "Details"),
            projectIdentifier: "alpha",
            redmineService: relatedRedmine,
            runner: AIStructuredTaskRunner(service: service)
        )
        await related.run()
        guard case .failed = related.phase else {
            return XCTFail("関連チケットは AI ガードの失敗として終了することを期待")
        }

        let duplicateRedmine = DiscoveryRedmineServiceSpy()
        duplicateRedmine.candidateResults = [.success([Self.candidate(3)])]
        let duplicate = DuplicateDetectionSession(
            context: .stub(),
            projectIdentifier: "alpha",
            redmineService: duplicateRedmine,
            runner: AIStructuredTaskRunner(service: service)
        )
        let duplicateOutcome = await duplicate.check(subject: "Auth", description: "Failure")
        XCTAssertEqual(duplicateOutcome, .skipped(reason: .aiDisabled))

        let summaryRedmine = DiscoveryRedmineServiceSpy()
        summaryRedmine.aggregateResults = [.success(Self.aggregate)]
        let summary = ProjectSummarySession(
            context: .stub(),
            project: Self.project,
            redmineService: summaryRedmine,
            service: service
        )
        await summary.run()
        XCTAssertEqual(summary.phase, .failed(.disabled))
    }

    private func makeService(
        configuration: AIConfiguration,
        credential: BedrockCredential?,
        client: AIDiscoveryBedrockClientSpy
    ) -> DefaultAIService {
        DefaultAIService(
            configurationStore: InMemoryAIConfigurationStore(configuration: configuration),
            credentialStore: InMemoryAICredentialStore(credential: credential),
            client: client
        )
    }

    private func makeSearchViewModel(
        context: RedmineServerContext,
        ai: SessionAIServiceMock,
        redmine: CrossCuttingExpandedSearchSpy
    ) -> SearchViewModel {
        let configurationStore = InMemoryAIConfigurationStore(
            configuration: Self.configuration(isEnabled: true, consented: true)
        )
        let credentialStore = InMemoryAICredentialStore(credential: Self.credential)
        let settings = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: ai
        )
        return SearchViewModel(
            context: context,
            projects: [],
            filterMetadata: IssueFilterMetadata(),
            redmineService: redmine,
            settingsController: settings,
            planningSession: SearchPlanningSession(
                runner: AIStructuredTaskRunner(service: ai)
            ),
            rerankingSession: SearchRerankingSession(
                runner: AIStructuredTaskRunner(service: ai)
            )
        )
    }

    private func makeServerSetup() -> (
        store: InMemoryServerStore,
        keychain: InMemoryKeychainService,
        oldServer: RedmineServer,
        newServer: RedmineServer
    ) {
        let store = InMemoryServerStore()
        let keychain = InMemoryKeychainService()
        let oldServer = RedmineServer(
            name: "Old",
            baseURL: URL(string: "https://old.example.com")!,
            contentFormat: .markdown
        )
        let newServer = RedmineServer(
            name: "New",
            baseURL: URL(string: "https://new.example.com")!,
            contentFormat: .markdown
        )
        try? store.upsert(oldServer)
        try? store.upsert(newServer)
        try? keychain.storeAPIKey("old-key", for: oldServer.id)
        try? keychain.storeAPIKey("new-key", for: newServer.id)
        return (store, keychain, oldServer, newServer)
    }

    private func waitUntil(
        _ condition: @escaping () async -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<100 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("waitUntil timed out", file: file, line: line)
    }

    private static func configuration(
        isEnabled: Bool,
        consented: Bool,
        modelId: String = "anthropic.claude-3-5-sonnet-20240620-v1:0",
        region: String = "ap-northeast-1"
    ) -> AIConfiguration {
        AIConfiguration(
            isEnabled: isEnabled,
            modelId: modelId,
            region: region,
            hasConsentedToExternalTransfer: consented
        )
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

    private static func issue(_ id: Int, subject: String) -> Issue {
        Issue(id: id, subject: subject, description: "Description")
    }

    private static let credential = BedrockCredential(
        accessKeyId: "AKIAINTEGRATION",
        secretAccessKey: "integration-secret",
        sessionToken: nil
    )

    private static let project = Project(id: 1, identifier: "alpha", name: "Alpha")

    private static let aggregate = ProjectIssueAggregate(
        projectName: "Alpha",
        totalIssueCount: 1,
        statusDistribution: [StatusCount(statusName: "Open", count: 1)],
        recentIssues: [
            AggregateIssueDigest(id: 1, subject: "Auth", statusName: "Open", updatedOn: nil)
        ],
        highPriorityOpenIssues: []
    )

    private static let searchTask = AIPromptCatalog.searchPlan(
        SearchPlanInput(
            query: "認証の問題",
            mode: .naturalLanguage,
            referenceDate: Date(timeIntervalSince1970: 0)
        )
    )
}

/// クエリ文字列とサーバー ID の組で候補を返し、サーバースコープを観測するスパイ。
private final class CrossCuttingExpandedSearchSpy: RedmineService, @unchecked Sendable {
    var candidatesByQuery: [String: [ServerID: [Issue]]] = [:]
    private(set) var requestedServerIDs: [ServerID] = []
    private(set) var requestedQueries: [[String]] = []

    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError> {
        requestedServerIDs.append(ctx.serverId)
        requestedQueries.append(plan.queries)

        var issues: [Issue] = []
        var seenIDs: Set<Int> = []
        var votesByID: [Int: Int] = [:]
        for query in plan.queries {
            let candidates = candidatesByQuery[query]?[ctx.serverId] ?? []
            for issue in candidates {
                votesByID[issue.id, default: 0] += 1
                if seenIDs.insert(issue.id).inserted {
                    issues.append(issue)
                }
            }
        }
        return .success(
            ExpandedSearchOutcome(
                issues: issues,
                votesByID: votesByID,
                executedQueries: plan.queries,
                failedQueries: [],
                didTruncateCandidates: false,
                totalCandidateCount: issues.count
            )
        )
    }

    // 以下はプロトコル拡張に既定実装がないため、このテストでは未使用の最小スタブを置く。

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
}

/// `cancelAll()` の呼び出しを記録しつつ、実サービスへ全操作を転送するデコレータ。
private actor CancelRecordingAIService: AIService {
    private let base: AIService
    private(set) var cancelAllCallCount = 0

    init(base: AIService) {
        self.base = base
    }

    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        await base.stream(task)
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        await base.verifyConnection(connection)
    }

    func cancelAll() async {
        cancelAllCallCount += 1
        await base.cancelAll()
    }
}

/// 外部送信回数と保留中ストリームを観測・制御する、この統合テスト専用の Bedrock Spy。
private actor AIDiscoveryBedrockClientSpy: BedrockStreamingClient {
    private let finishesImmediately: Bool
    private var continuations: [AITextStream.Continuation?] = []
    private(set) var sentTasks: [AITask] = []

    var streamCallCount: Int { sentTasks.count }

    init(finishesImmediately: Bool = false) {
        self.finishesImmediately = finishesImmediately
    }

    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AITextStream {
        sentTasks.append(task)
        let output = Self.makeTextStream()
        continuations.append(output.continuation)
        if finishesImmediately {
            output.continuation.finish()
        }
        return output.stream
    }

    func verify(connection: BedrockConnection) async throws {}

    func yield(_ fragment: String, streamIndex: Int) {
        guard continuations.indices.contains(streamIndex) else { return }
        continuations[streamIndex]?.yield(fragment)
    }

    func finish(streamIndex: Int) {
        guard continuations.indices.contains(streamIndex) else { return }
        continuations[streamIndex]?.finish()
        continuations[streamIndex] = nil
    }

    private static func makeTextStream() -> (
        stream: AITextStream,
        continuation: AITextStream.Continuation
    ) {
        var capturedContinuation: AITextStream.Continuation?
        let stream = AITextStream { continuation in
            capturedContinuation = continuation
        }
        guard let continuation = capturedContinuation else {
            preconditionFailure("AITextStream continuation was not created.")
        }
        return (stream, continuation)
    }
}
