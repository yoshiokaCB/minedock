import Combine
import Foundation

enum SearchPlanOutcome: Equatable {
    case planned(SearchQueryPlan)
    case fallback(reason: FallbackReason)
    case cancelled
}

@MainActor
final class SearchPlanningSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle

    private let runner: AIStructuredTaskRunner
    private var activeRunID: UUID?
    private var runTask: Task<SearchPlanOutcome, Never>?

    init(runner: AIStructuredTaskRunner) {
        self.runner = runner
    }

    func plan(
        query: String,
        mode: SearchInputMode,
        referenceDate: Date
    ) async -> SearchPlanOutcome {
        cancelActiveRequest()
        let runID = UUID()
        activeRunID = runID
        phase = .streaming(partial: "")
        let input = SearchPlanInput(query: query, mode: mode, referenceDate: referenceDate)
        let task = AIPromptCatalog.searchPlan(input)

        let driver = Task { [weak self] () -> SearchPlanOutcome in
            guard let self else { return .cancelled }
            let result = await self.runner.runAccumulating(task)
            let outcome = self.outcome(from: result, input: input)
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
        input: SearchPlanInput
    ) -> SearchPlanOutcome {
        switch result {
        case .success(let response):
            guard let plan = SearchPlanParser.parse(
                response,
                mode: input.mode,
                maxQueryCount: input.maxQueryCount,
                maxQueryCharacters: input.maxQueryCharacters
            ) else {
                return .fallback(reason: .invalidOutput)
            }
            return .planned(plan)
        case .failure(.cancelled):
            return .cancelled
        case .failure(.disabled), .failure(.notConfigured):
            return .fallback(reason: .aiUnavailable)
        case .failure(let error):
            return .fallback(reason: .failed(error))
        }
    }

    private func finish(
        runID: UUID,
        result: Result<String, AIError>,
        outcome: SearchPlanOutcome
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
