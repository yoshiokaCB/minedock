import Combine
import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var queryText = ""
    @Published private(set) var criteria: IssueSearchCriteria?
    @Published private(set) var resultsState: LoadState<Page<Issue>> = .idle
    @Published private(set) var interpretationNotice: String?
    @Published private(set) var unresolvedHints: [String] = []

    let interpretationSession: SearchInterpretationSession
    let displayNames: SearchCriteriaDisplayNames
    var onOpenIssue: ((Int) -> Void)?

    private let context: RedmineServerContext
    private let projects: [Project]
    private let filterMetadata: IssueFilterMetadata
    private let redmineService: RedmineService
    private let settingsController: AISettingsController
    private let pageLimit: Int
    private let now: () -> Date
    private var activeRunID: UUID?
    private var searchTask: Task<Void, Never>?
    private var resultsStateBeforeRun: LoadState<Page<Issue>>?

    init(
        context: RedmineServerContext,
        projects: [Project],
        filterMetadata: IssueFilterMetadata,
        redmineService: RedmineService,
        settingsController: AISettingsController,
        interpretationSession: SearchInterpretationSession,
        pageLimit: Int = PageRequest.defaultLimit,
        now: @escaping () -> Date = Date.init
    ) {
        self.context = context
        self.projects = projects
        self.filterMetadata = filterMetadata
        self.redmineService = redmineService
        self.settingsController = settingsController
        self.interpretationSession = interpretationSession
        self.displayNames = SearchCriteriaDisplayNames(
            projects: projects,
            filterMetadata: filterMetadata
        )
        self.pageLimit = pageLimit
        self.now = now
    }

    func submit() async {
        cancelActiveRun(restoringResults: true)
        let query = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        resultsStateBeforeRun = resultsState
        let runID = UUID()
        activeRunID = runID
        let driver = Task { [weak self] in
            guard let self else { return }
            let resolvedCriteria: IssueSearchCriteria
            if self.settingsController.isEnabled {
                let outcome = await self.interpretationSession.interpret(
                    query: query,
                    referenceDate: self.now()
                )
                guard self.isCurrentRun(runID) else { return }
                switch outcome {
                case .interpreted(let interpretation):
                    let resolution = SearchCriteriaResolver.resolve(
                        interpretation,
                        projects: self.projects,
                        metadata: self.filterMetadata
                    )
                    self.unresolvedHints = resolution.unresolvedHints
                    if resolution.criteria.isEmpty {
                        resolvedCriteria = Self.keywordCriteria(query)
                        self.interpretationNotice = Self.fallbackNotice
                    } else {
                        resolvedCriteria = resolution.criteria
                        self.interpretationNotice = nil
                    }
                case .fallback, .cancelled:
                    resolvedCriteria = Self.keywordCriteria(query)
                    self.unresolvedHints = []
                    self.interpretationNotice = Self.fallbackNotice
                }
            } else {
                resolvedCriteria = Self.keywordCriteria(query)
                self.unresolvedHints = []
                self.interpretationNotice = Self.fallbackNotice
            }

            guard self.isCurrentRun(runID) else { return }
            self.criteria = resolvedCriteria
            await self.search(resolvedCriteria, page: .first(limit: self.pageLimit), runID: runID)
        }
        searchTask = driver
        await driver.value
    }

    func updateCriteria(_ criteria: IssueSearchCriteria) async {
        cancelActiveRun(restoringResults: true)
        self.criteria = criteria
        unresolvedHints = []
        resultsStateBeforeRun = resultsState
        let runID = UUID()
        activeRunID = runID
        let driver = Task { [weak self] in
            guard let self else { return }
            await self.search(criteria, page: .first(limit: self.pageLimit), runID: runID)
        }
        searchTask = driver
        await driver.value
    }

    func loadNextPage() async {
        guard
            let criteria,
            case .loaded(let currentPage) = resultsState,
            let nextPage = currentPage.nextPageRequest
        else { return }

        cancelActiveRun(restoringResults: true)
        resultsStateBeforeRun = resultsState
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
            self.finishRun(runID)
        }
        searchTask = driver
        await driver.value
    }

    func cancelInterpretation() {
        cancelActiveRun(restoringResults: true)
    }

    func selectResult(_ issueID: Int) {
        onOpenIssue?(issueID)
    }

    private func search(
        _ criteria: IssueSearchCriteria,
        page: PageRequest,
        runID: UUID
    ) async {
        resultsState = .loading
        let result = await redmineService.searchIssues(context, criteria: criteria, page: page)
        guard isCurrentRun(runID) else { return }
        switch result {
        case .success(let page): resultsState = .loaded(page)
        case .failure(let error): resultsState = .error(error)
        }
        finishRun(runID)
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

    private func cancelActiveRun(restoringResults: Bool = false) {
        activeRunID = nil
        searchTask?.cancel()
        searchTask = nil
        interpretationSession.cancel()
        if restoringResults, let previous = resultsStateBeforeRun {
            resultsState = previous
        }
        resultsStateBeforeRun = nil
    }

    private func finishRun(_ runID: UUID) {
        guard isCurrentRun(runID) else { return }
        activeRunID = nil
        searchTask = nil
        resultsStateBeforeRun = nil
    }

    private func isCurrentRun(_ runID: UUID) -> Bool { activeRunID == runID }

    private static func keywordCriteria(_ query: String) -> IssueSearchCriteria {
        IssueSearchCriteria(keywords: query.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }

    private static let fallbackNotice = "AIの解釈は適用されていません"
}
