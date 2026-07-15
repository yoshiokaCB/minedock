import Combine
import Foundation

enum FallbackReason: Equatable {
    case aiUnavailable
    case invalidOutput
    case failed(AIError)
}

enum SearchInterpretationOutcome: Equatable {
    case interpreted(SearchInterpretation)
    case fallback(reason: FallbackReason)
    case cancelled
}

@MainActor
final class SearchInterpretationSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle

    private let runner: AIStructuredTaskRunner
    private var activeRunID: UUID?
    private var runTask: Task<SearchInterpretationOutcome, Never>?

    init(runner: AIStructuredTaskRunner) {
        self.runner = runner
    }

    func interpret(query: String, referenceDate: Date) async -> SearchInterpretationOutcome {
        cancelActiveRequest()
        let runID = UUID()
        activeRunID = runID
        phase = .streaming(partial: "")
        let task = AIPromptCatalog.searchInterpretation(
            SearchInterpretationInput(query: query, referenceDate: referenceDate)
        )

        let driver = Task { [weak self] () -> SearchInterpretationOutcome in
            guard let self else { return .cancelled }
            let result = await self.runner.runAccumulating(task)
            let outcome = self.outcome(from: result)
            self.finish(runID: runID, result: result, outcome: outcome)
            return outcome
        }
        runTask = driver
        return await driver.value
    }

    func cancel() {
        cancelActiveRequest()
        phase = .idle
    }

    private func outcome(from result: Result<String, AIError>) -> SearchInterpretationOutcome {
        switch result {
        case .success(let response):
            guard let interpretation = SearchInterpretationParser.parse(response) else {
                return .fallback(reason: .invalidOutput)
            }
            return .interpreted(interpretation)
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
        outcome: SearchInterpretationOutcome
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

