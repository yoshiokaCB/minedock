import Combine
import Foundation

enum SkipReason: Equatable {
    case aiDisabled
    case noCandidates
    case failed
    case timedOut
    case cancelled
}

enum DuplicateCheckResult: Equatable {
    case noDuplicates
    case duplicatesFound(DuplicateVerdict, candidates: [IssueSearchCandidate])
    case skipped(reason: SkipReason)
}

@MainActor
final class DuplicateDetectionSession: ObservableObject {
    @Published private(set) var isChecking = false

    private let context: RedmineServerContext
    private let projectIdentifier: String?
    private let redmineService: RedmineService
    private let runner: AIStructuredTaskRunner
    private let timeoutNanoseconds: UInt64
    private var activeRunID: UUID?
    private var checkTask: Task<DuplicateCheckResult, Never>?

    init(
        context: RedmineServerContext,
        projectIdentifier: String?,
        redmineService: RedmineService,
        runner: AIStructuredTaskRunner,
        timeoutNanoseconds: UInt64 = 10_000_000_000
    ) {
        self.context = context
        self.projectIdentifier = projectIdentifier
        self.redmineService = redmineService
        self.runner = runner
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    func check(subject: String, description: String) async -> DuplicateCheckResult {
        cancelActiveRequest()
        let runID = UUID()
        activeRunID = runID
        isChecking = true

        let driver = Task { [weak self] () -> DuplicateCheckResult in
            guard let self else { return .skipped(reason: .cancelled) }
            return await self.runWithTimeout(subject: subject, description: description)
        }
        checkTask = driver
        let result = await driver.value
        finish(runID: runID)
        return result
    }

    func cancel() {
        cancelActiveRequest()
        isChecking = false
    }

    private func runWithTimeout(subject: String, description: String) async -> DuplicateCheckResult {
        await withTaskGroup(of: TimedResult.self) { group in
            group.addTask { [weak self] () -> TimedResult in
                guard let self else { return .result(.skipped(reason: .cancelled)) }
                return .result(await self.performCheck(subject: subject, description: description))
            }
            group.addTask { [timeoutNanoseconds] in
                do {
                    try await Task.sleep(nanoseconds: timeoutNanoseconds)
                    return .timedOut
                } catch {
                    return .cancelled
                }
            }

            guard let first = await group.next() else {
                return .skipped(reason: .failed)
            }
            group.cancelAll()
            switch first {
            case .result(let result): return result
            case .timedOut: return .skipped(reason: .timedOut)
            case .cancelled: return .skipped(reason: .cancelled)
            }
        }
    }

    private func performCheck(subject: String, description: String) async -> DuplicateCheckResult {
        guard !Task.isCancelled else { return .skipped(reason: .cancelled) }
        let query = String([
            subject.trimmingCharacters(in: .whitespacesAndNewlines),
            String(description.prefix(AIInputBudget.candidateSearchQueryMaxCharacters))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        ].filter { !$0.isEmpty }.joined(separator: " ")
            .prefix(AIInputBudget.candidateSearchQueryMaxCharacters))

        let candidateResult = await redmineService.searchIssueCandidates(
            context,
            query: query,
            projectIdentifier: projectIdentifier,
            limit: 20,
            allWords: true
        )
        guard !Task.isCancelled else { return .skipped(reason: .cancelled) }
        guard case .success(let fetched) = candidateResult else {
            return .skipped(reason: .failed)
        }
        let candidates = Array(fetched.prefix(20))
        guard !candidates.isEmpty else { return .skipped(reason: .noCandidates) }

        let input = DuplicateDetectionInput(
            draftSubject: subject,
            draftDescription: description,
            candidates: candidates.map {
                DiscoveryCandidate(id: $0.id, title: $0.title, excerpt: $0.excerpt)
            }
        )
        let response = await runner.runAccumulating(AIPromptCatalog.duplicateDetection(input))
        guard !Task.isCancelled else { return .skipped(reason: .cancelled) }
        guard case .success(let text) = response else {
            if case .failure(.disabled) = response { return .skipped(reason: .aiDisabled) }
            return .skipped(reason: .failed)
        }
        guard let verdict = DuplicateVerdictParser.parse(
            text,
            allowedIds: Set(candidates.map(\.id))
        ) else {
            return .skipped(reason: .failed)
        }
        return verdict.findings.isEmpty
            ? .noDuplicates
            : .duplicatesFound(verdict, candidates: candidates)
    }

    private func finish(runID: UUID) {
        guard activeRunID == runID else { return }
        activeRunID = nil
        checkTask = nil
        isChecking = false
    }

    private func cancelActiveRequest() {
        activeRunID = nil
        checkTask?.cancel()
        checkTask = nil
    }
}

private enum TimedResult {
    case result(DuplicateCheckResult)
    case timedOut
    case cancelled
}
