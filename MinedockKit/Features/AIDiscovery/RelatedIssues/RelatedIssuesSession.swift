import Combine
import Foundation

struct RelatedIssueItem: Equatable, Identifiable {
    var id: Int { candidate.id }
    let candidate: IssueSearchCandidate
    let score: Int
    let reason: String
}

enum RelatedIssuesPhase: Equatable {
    case idle
    case searchingCandidates
    case ranking
    case loaded([RelatedIssueItem])
    case empty
    case failed(message: String, isRetryable: Bool)
}

@MainActor
final class RelatedIssuesSession: ObservableObject {
    /// OR 検索で広げた候補のノイズを抑えるための表示閾値。
    static let minimumRelevanceScore = 30

    @Published private(set) var phase: RelatedIssuesPhase = .idle
    var onOpenIssue: ((Int) -> Void)?

    private let context: RedmineServerContext
    private let issue: Issue
    private let projectIdentifier: String?
    private let redmineService: RedmineService
    private let runner: AIStructuredTaskRunner
    private var activeRunID: UUID?
    private var runTask: Task<Void, Never>?

    init(
        context: RedmineServerContext,
        issue: Issue,
        projectIdentifier: String?,
        redmineService: RedmineService,
        runner: AIStructuredTaskRunner
    ) {
        self.context = context
        self.issue = issue
        self.projectIdentifier = projectIdentifier
        self.redmineService = redmineService
        self.runner = runner
    }

    func run() async {
        cancelActiveRequest()
        let runID = UUID()
        activeRunID = runID
        phase = .searchingCandidates

        let driver = Task { [weak self] in
            guard let self else { return }
            let result = await self.redmineService.searchIssueCandidates(
                self.context,
                query: self.candidateQuery,
                projectIdentifier: self.projectIdentifier,
                limit: 30,
                allWords: false
            )
            guard self.isCurrentRun(runID) else { return }

            switch result {
            case .failure(let error):
                self.finish(
                    runID: runID,
                    phase: .failed(
                        message: Self.message(for: error),
                        isRetryable: Self.isRetryable(error)
                    )
                )
            case .success(let fetched):
                let candidates = Array(fetched.filter { $0.id != self.issue.id }.prefix(20))
                guard !candidates.isEmpty else {
                    self.finish(runID: runID, phase: .empty)
                    return
                }
                self.phase = .ranking
                await self.rank(candidates, runID: runID)
            }
        }
        runTask = driver
        await driver.value
    }

    func cancel() {
        cancelActiveRequest()
        phase = .idle
    }

    func select(_ item: RelatedIssueItem) {
        onOpenIssue?(item.id)
    }

    private func rank(_ candidates: [IssueSearchCandidate], runID: UUID) async {
        let input = RelatedRankingInput(
            targetSubject: issue.subject,
            targetDescription: issue.description,
            candidates: candidates.map {
                DiscoveryCandidate(id: $0.id, title: $0.title, excerpt: $0.excerpt)
            }
        )
        let result = await runner.runAccumulating(AIPromptCatalog.relatedIssuesRanking(input))
        guard isCurrentRun(runID) else { return }

        switch result {
        case .failure(.cancelled):
            finish(runID: runID, phase: .idle)
        case .failure(let error):
            finish(
                runID: runID,
                phase: .failed(
                    message: AIErrorText.message(for: error),
                    isRetryable: AIErrorText.isRetryable(error)
                )
            )
        case .success(let response):
            guard let ranked = RelevanceRankingParser.parse(
                response,
                allowedIds: Set(candidates.map(\.id))
            ) else {
                finish(
                    runID: runID,
                    phase: .failed(message: "AI の関連度判定を解釈できませんでした。", isRetryable: true)
                )
                return
            }
            let candidatesByID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
            let items = ranked
                .filter { $0.score >= Self.minimumRelevanceScore }
                .compactMap { rankedIssue -> RelatedIssueItem? in
                    guard let candidate = candidatesByID[rankedIssue.id] else { return nil }
                    return RelatedIssueItem(
                        candidate: candidate,
                        score: rankedIssue.score,
                        reason: rankedIssue.reason
                    )
                }
                .sorted { $0.score > $1.score }
            finish(runID: runID, phase: items.isEmpty ? .empty : .loaded(items))
        }
    }

    private var candidateQuery: String {
        String(issue.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(AIInputBudget.candidateSearchQueryMaxCharacters))
    }

    private func finish(runID: UUID, phase newPhase: RelatedIssuesPhase) {
        guard isCurrentRun(runID) else { return }
        activeRunID = nil
        runTask = nil
        phase = newPhase
    }

    private func cancelActiveRequest() {
        activeRunID = nil
        runTask?.cancel()
        runTask = nil
    }

    private func isCurrentRun(_ runID: UUID) -> Bool { activeRunID == runID }

    private static func message(for error: AppError) -> String {
        switch error {
        case .unauthorized: return "Redmine の認証に失敗しました。"
        case .notFound: return "候補検索 API が見つかりません。"
        case .validation(let message), .unsupported(let message), .network(let message),
             .decoding(let message), .keychain(let message), .unknown(let message): return message
        case .server(let status): return "Redmine サーバーでエラーが発生しました（\(status)）。"
        }
    }

    private static func isRetryable(_ error: AppError) -> Bool {
        switch error {
        case .network, .server, .unknown: return true
        case .unauthorized, .notFound, .validation, .unsupported, .decoding, .keychain: return false
        }
    }
}
