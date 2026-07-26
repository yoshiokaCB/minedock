import Combine
import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var queryText = ""
    @Published var inputMode: SearchInputMode = .naturalLanguage
    @Published private(set) var criteria: IssueSearchCriteria?
    @Published private(set) var resultsState: LoadState<Page<Issue>> = .idle
    @Published private(set) var runPhase: SearchRunPhase = .idle
    @Published private(set) var notices: [SearchNotice] = []
    @Published private(set) var unresolvedHints: [String] = []
    @Published private(set) var executedQueries: [String] = []
    @Published private(set) var relevanceByID: [Int: RankedIssue] = [:]

    let planningSession: SearchPlanningSession
    let rerankingSession: SearchRerankingSession
    let displayNames: SearchCriteriaDisplayNames
    var onOpenIssue: ((Int) -> Void)?

    /// タスク 8 まで既存表示を保つための読み取り専用互換口。
    var interpretationNotice: String? {
        notices.first(where: {
            $0.kind == .interpretationUnavailable
                || $0.kind == .queryExpansionUnavailable
        })?.message
    }

    private let context: RedmineServerContext
    private let projects: [Project]
    private let filterMetadata: IssueFilterMetadata
    private let redmineService: RedmineService
    private let settingsController: AISettingsController
    private let pageLimit: Int
    private let now: () -> Date
    private var activeRunID: UUID?
    private var searchTask: Task<Void, Never>?
    private var rollbackSnapshot: LoadState<Page<Issue>>?
    private(set) var searchIntent: SearchIntent?
    private(set) var fixedResultSet: FixedResultSet?
    private var visibleCount: Int
    private var lastPlanQueries: [String] = []
    private var lastPlanKeywords: [String] = []

    init(
        context: RedmineServerContext,
        projects: [Project],
        filterMetadata: IssueFilterMetadata,
        redmineService: RedmineService,
        settingsController: AISettingsController,
        planningSession: SearchPlanningSession,
        rerankingSession: SearchRerankingSession,
        pageLimit: Int = PageRequest.defaultLimit,
        now: @escaping () -> Date = Date.init
    ) {
        self.context = context
        self.projects = projects
        self.filterMetadata = filterMetadata
        self.redmineService = redmineService
        self.settingsController = settingsController
        self.planningSession = planningSession
        self.rerankingSession = rerankingSession
        self.displayNames = SearchCriteriaDisplayNames(
            projects: projects,
            filterMetadata: filterMetadata
        )
        self.pageLimit = PageRequest.first(limit: pageLimit).limit
        self.visibleCount = PageRequest.first(limit: pageLimit).limit
        self.now = now
    }

    func submit() async {
        cancelSearch()
        let query = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        searchIntent = SearchIntent(
            text: query,
            origin: inputMode == .naturalLanguage ? .naturalLanguage : .keyword
        )
        let runID = beginRun(rollbackFrom: resultsState)
        let driver = Task { [weak self] in
            guard let self else { return }
            await self.executeSubmit(query: query, runID: runID)
        }
        searchTask = driver
        await driver.value
    }

    func updateCriteria(_ criteria: IssueSearchCriteria) async {
        cancelSearch()
        self.criteria = criteria
        let runID = beginRun(rollbackFrom: resultsState)
        let driver = Task { [weak self] in
            guard let self else { return }
            if self.settingsController.isEnabled {
                let queries: [String]
                if Self.normalizedKeywordSet(criteria.keywords)
                    == Self.normalizedKeywordSet(self.lastPlanKeywords) {
                    queries = self.lastPlanQueries
                } else {
                    queries = self.fallbackQueries(for: criteria)
                    self.addNotice(
                        .queryExpansionSkipped,
                        message: "キーワードの変更によりクエリ展開は再利用されていません"
                    )
                }
                await self.runQueries(queries, criteria: criteria, runID: runID)
            } else {
                await self.runLegacySearch(
                    criteria,
                    page: .first(limit: self.pageLimit),
                    runID: runID
                )
            }
        }
        searchTask = driver
        await driver.value
    }

    func loadNextPage() async {
        if let fixedResultSet {
            visibleCount = min(
                visibleCount + pageLimit,
                fixedResultSet.displayOrder.count
            )
            resultsState = .loaded(page(from: fixedResultSet))
            return
        }

        guard
            let criteria,
            case .loaded(let currentPage) = resultsState,
            let nextPage = currentPage.nextPageRequest
        else { return }

        cancelSearch()
        rollbackSnapshot = resultsState
        let runID = UUID()
        activeRunID = runID
        resultsState = .loading
        let driver = Task { [weak self] in
            guard let self else { return }
            let result = await self.redmineService.searchIssues(
                self.context,
                criteria: criteria,
                page: nextPage
            )
            guard self.isCurrentRun(runID) else { return }
            self.finishPaging(result, previous: currentPage)
            self.completeRun(runID)
        }
        searchTask = driver
        await driver.value
    }

    /// 計画または候補取得を中断し、未コミットなら直前の表示へ戻す。
    func cancelSearch() {
        activeRunID = nil
        searchTask?.cancel()
        searchTask = nil
        planningSession.cancel()
        cancelRerankingSession()
        if let rollbackSnapshot {
            resultsState = rollbackSnapshot
        }
        rollbackSnapshot = nil
        runPhase = .idle
    }

    /// 並べ替えだけを中断し、段階 1 で確定した表示は変更しない。
    func cancelReranking() {
        guard runPhase == .reranking else { return }
        activeRunID = nil
        cancelRerankingSession()
        runPhase = .idle
    }

    /// 旧 UI からの呼び出しを検索全体の中断へ接続する。
    func cancelInterpretation() {
        cancelSearch()
    }

    func selectResult(_ issueID: Int) {
        onOpenIssue?(issueID)
    }

    private func executeSubmit(query: String, runID: UUID) async {
        let keywordCriteria = Self.keywordCriteria(query)
        guard settingsController.isEnabled else {
            criteria = keywordCriteria
            await runLegacySearch(
                keywordCriteria,
                page: .first(limit: pageLimit),
                runID: runID
            )
            return
        }

        runPhase = .planning
        let outcome = await planningSession.plan(
            query: query,
            mode: inputMode,
            referenceDate: now()
        )
        guard isCurrentRun(runID) else { return }

        let resolvedCriteria: IssueSearchCriteria
        let queries: [String]
        switch outcome {
        case .planned(let plan):
            if inputMode == .naturalLanguage, let interpretation = plan.interpretation {
                let resolution = SearchCriteriaResolver.resolve(
                    interpretation,
                    projects: projects,
                    metadata: filterMetadata
                )
                unresolvedHints = resolution.unresolvedHints
                if resolution.criteria.isEmpty {
                    resolvedCriteria = keywordCriteria
                    addNotice(
                        .interpretationUnavailable,
                        message: "AIによる条件抽出は適用されていません"
                    )
                } else {
                    resolvedCriteria = resolution.criteria
                }
            } else {
                resolvedCriteria = keywordCriteria
                if inputMode == .naturalLanguage {
                    addNotice(
                        .interpretationUnavailable,
                        message: "AIによる条件抽出は適用されていません"
                    )
                }
            }

            if plan.queries.isEmpty {
                queries = fallbackQueries(for: resolvedCriteria)
                if !queries.isEmpty {
                    addNotice(
                        .queryExpansionUnavailable,
                        message: "AIによるクエリ展開は適用されていません"
                    )
                }
            } else {
                queries = plan.queries
            }

        case .fallback:
            resolvedCriteria = keywordCriteria
            queries = fallbackQueries(for: resolvedCriteria)
            addNotice(
                .queryExpansionUnavailable,
                message: "AIによるクエリ展開は適用されていません"
            )
            if inputMode == .naturalLanguage {
                addNotice(
                    .interpretationUnavailable,
                    message: "AIによる条件抽出は適用されていません"
                )
            }

        case .cancelled:
            completeRun(runID)
            return
        }

        guard isCurrentRun(runID) else { return }
        criteria = resolvedCriteria
        lastPlanQueries = queries
        lastPlanKeywords = resolvedCriteria.keywords
        await runQueries(queries, criteria: resolvedCriteria, runID: runID)
    }

    /// 単一クエリへの縮退規則。空のキーワードから空文字クエリを作らない。
    private func fallbackQueries(for criteria: IssueSearchCriteria) -> [String] {
        let normalized = criteria.keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return normalized.isEmpty ? [] : [normalized]
    }

    /// 展開検索による固定集合を取得し、段階 1 の結果を即時に確定する。
    private func runQueries(
        _ queries: [String],
        criteria: IssueSearchCriteria,
        runID: UUID
    ) async {
        runPhase = .fetching
        resultsState = .loading
        let result = await redmineService.searchExpandedIssues(
            context,
            plan: ExpandedSearchPlan(
                queries: queries,
                candidateLimitPerQuery: PageRequest.maxLimit,
                candidatePoolLimit: PageRequest.maxLimit
            ),
            criteria: criteria
        )
        guard isCurrentRun(runID) else { return }

        switch result {
        case .failure(.unsupported):
            fixedResultSet = nil
            addNotice(
                .rerankingUnavailable,
                message: "全文検索 API 非対応のため関連度順の並べ替えは適用されていません"
            )
            await runLegacySearch(
                criteria,
                page: .first(limit: pageLimit),
                runID: runID
            )

        case .failure(let error):
            resultsState = .error(error)
            completeRun(runID)

        case .success(let outcome):
            commit(outcome)
            guard !outcome.issues.isEmpty, !outcome.executedQueries.isEmpty else {
                completeRun(runID)
                return
            }
            await rerank(runID: runID)
        }
    }

    private func commit(_ outcome: ExpandedSearchOutcome) {
        let fixed = FixedResultSet(
            baselineOrder: outcome.issues,
            displayOrder: outcome.issues,
            votesByID: outcome.votesByID,
            executedQueries: outcome.executedQueries,
            relevanceByID: [:]
        )
        fixedResultSet = fixed
        visibleCount = pageLimit
        executedQueries = outcome.executedQueries
        relevanceByID = [:]
        resultsState = .loaded(page(from: fixed))
        rollbackSnapshot = nil

        if !outcome.failedQueries.isEmpty {
            addNotice(
                .partialQueryFailure(count: outcome.failedQueries.count),
                message: "\(outcome.failedQueries.count)件の展開クエリを実行できませんでした"
            )
        }
        if outcome.didTruncateCandidates {
            addNotice(
                .candidateTruncated(total: outcome.totalCandidateCount),
                message: "候補\(outcome.totalCandidateCount)件のうち上限までを表示しています"
            )
        }
    }

    /// 固定集合の基準線を維持したまま、関連度順だけを遅延適用する。
    private func rerank(runID: UUID) async {
        guard
            isCurrentRun(runID),
            let fixed = fixedResultSet,
            !executedQueries.isEmpty
        else { return }

        runPhase = .reranking
        let candidates = fixed.baselineOrder.enumerated()
            .sorted { lhs, rhs in
                let lhsVotes = fixed.votesByID[lhs.element.id] ?? 0
                let rhsVotes = fixed.votesByID[rhs.element.id] ?? 0
                if lhsVotes != rhsVotes {
                    return lhsVotes > rhsVotes
                }
                return lhs.offset < rhs.offset
            }
            .prefix(AIInputBudget.searchRerankCandidateMaxCount)
            .map(\.element)
        let intentText = searchIntent?.text
            ?? criteria?.keywords.joined(separator: " ")
            ?? ""

        let outcome = await rerankingSession.rerank(
            intentText: intentText,
            candidates: candidates
        )
        guard isCurrentRun(runID) else { return }

        switch outcome {
        case .ranked(let ranking):
            var updated = fixed
            updated.displayOrder = SearchResultOrderer.apply(
                ranking: ranking,
                to: fixed.baselineOrder
            )
            var rankingByID: [Int: RankedIssue] = [:]
            for rankedIssue in ranking where rankingByID[rankedIssue.id] == nil {
                rankingByID[rankedIssue.id] = rankedIssue
            }
            updated.relevanceByID = rankingByID
            fixedResultSet = updated
            relevanceByID = rankingByID
            resultsState = .loaded(page(from: updated))

        case .unavailable:
            addNotice(
                .rerankingUnavailable,
                message: "AIによる関連度順の並べ替えは適用されていません"
            )

        case .cancelled:
            break
        }
        completeRun(runID)
    }

    private func runLegacySearch(
        _ criteria: IssueSearchCriteria,
        page: PageRequest,
        runID: UUID
    ) async {
        runPhase = .fetching
        resultsState = .loading
        let result = await redmineService.searchIssues(context, criteria: criteria, page: page)
        guard isCurrentRun(runID) else { return }
        switch result {
        case .success(let page):
            resultsState = .loaded(page)
            rollbackSnapshot = nil
        case .failure(let error):
            resultsState = .error(error)
        }
        completeRun(runID)
    }

    private func finishPaging(
        _ result: Result<Page<Issue>, AppError>,
        previous: Page<Issue>
    ) {
        switch result {
        case .success(let page):
            resultsState = .loaded(Page(
                items: previous.items + page.items,
                offset: page.offset,
                limit: page.limit,
                totalCount: page.totalCount
            ))
        case .failure(let error):
            resultsState = .error(error)
        }
    }

    private func beginRun(rollbackFrom snapshot: LoadState<Page<Issue>>) -> UUID {
        let runID = UUID()
        activeRunID = runID
        rollbackSnapshot = snapshot
        notices = []
        relevanceByID = [:]
        executedQueries = []
        unresolvedHints = []
        visibleCount = pageLimit
        fixedResultSet = nil
        runPhase = .idle
        return runID
    }

    private func completeRun(_ runID: UUID) {
        guard isCurrentRun(runID) else { return }
        activeRunID = nil
        searchTask = nil
        rollbackSnapshot = nil
        runPhase = .idle
    }

    private func isCurrentRun(_ runID: UUID) -> Bool { activeRunID == runID }

    private func page(from fixed: FixedResultSet) -> Page<Issue> {
        let count = min(visibleCount, fixed.displayOrder.count)
        return Page(
            items: Array(fixed.displayOrder.prefix(count)),
            offset: 0,
            limit: visibleCount,
            totalCount: fixed.displayOrder.count
        )
    }

    private func addNotice(_ kind: SearchNotice.Kind, message: String) {
        guard !notices.contains(where: { $0.id == kind }) else { return }
        notices.append(SearchNotice(kind: kind, message: message))
    }

    private func cancelRerankingSession() {
        rerankingSession.cancel()
    }

    private static func keywordCriteria(_ query: String) -> IssueSearchCriteria {
        IssueSearchCriteria(keywords: query.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }

    private static func normalizedKeywordSet(_ keywords: [String]) -> [String] {
        keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
    }
}
