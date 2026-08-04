import Combine
import Foundation

enum SearchRerankOutcome: Equatable {
    case ranked([RankedIssue])
    case unavailable(reason: FallbackReason)
    case cancelled
}

@MainActor
final class SearchRerankingSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle

    private let runner: AIStructuredTaskRunner
    private var activeRunID: UUID?
    private var runTask: Task<SearchRerankOutcome, Never>?

    init(runner: AIStructuredTaskRunner) {
        self.runner = runner
    }

    func rerank(intentText: String, candidates: [Issue]) async -> SearchRerankOutcome {
        cancelActiveRequest()
        let runID = UUID()
        activeRunID = runID
        phase = .streaming(partial: "")

        let inputCandidates = candidates.map {
            SearchRerankCandidate(
                id: $0.id,
                subject: $0.subject,
                descriptionExcerpt: $0.description,
                statusName: $0.status?.name,
                assigneeName: $0.assignedTo?.name,
                updatedOn: $0.updatedOn
            )
        }
        let input = SearchRerankingInput(
            intentText: intentText,
            candidates: inputCandidates
        )
        let task = AIPromptCatalog.searchReranking(input)
        let allowedIDs = Set(input.candidates.map(\.id))

        let driver = Task { [weak self] () -> SearchRerankOutcome in
            guard let self else { return .cancelled }
            let result = await self.runner.runAccumulating(task)
            let outcome = self.outcome(from: result, allowedIDs: allowedIDs)
            self.finish(runID: runID, result: result, outcome: outcome)
            return outcome
        }
        runTask = driver
        // `Task<_, Never>.value` の待機はキャンセルを伝播しないため、呼び出し側の run が
        // 中断されたときにドライバへ確実に伝えるハンドラを挟む。これがないと、制御下の
        // ストリームが終端しない限り呼び出し側が永久に待ち続ける。
        return await withTaskCancellationHandler {
            await driver.value
        } onCancel: {
            driver.cancel()
        }
    }

    /// このセッションで進行中のリクエストだけを中断する。
    func cancel() {
        cancelActiveRequest()
        phase = .idle
    }

    private func outcome(
        from result: Result<String, AIError>,
        allowedIDs: Set<Int>
    ) -> SearchRerankOutcome {
        switch result {
        case .success(let response):
            guard let ranking = RelevanceRankingParser.parse(
                response,
                allowedIds: allowedIDs
            ) else {
                Log.network.notice(
                    "Search reranking response parsing failed: errorType=invalidOutput"
                )
                return .unavailable(reason: .invalidOutput)
            }
            return .ranked(ranking)
        case .failure(.cancelled):
            return .cancelled
        case .failure(.disabled), .failure(.notConfigured):
            return .unavailable(reason: .aiUnavailable)
        case .failure(let error):
            return .unavailable(reason: .failed(error))
        }
    }

    private func finish(
        runID: UUID,
        result: Result<String, AIError>,
        outcome: SearchRerankOutcome
    ) {
        guard activeRunID == runID else { return }
        activeRunID = nil
        runTask = nil
        switch result {
        case .success(let response):
            phase = .completed(text: response)
        case .failure(let error):
            phase = outcome == .cancelled ? .idle : .failed(error)
        }
    }

    private func cancelActiveRequest() {
        activeRunID = nil
        runTask?.cancel()
        runTask = nil
    }
}
