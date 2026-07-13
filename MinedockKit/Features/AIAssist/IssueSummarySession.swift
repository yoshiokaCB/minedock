import Foundation
import Combine

enum UpdateRange: Equatable {
    case sinceLastViewed(Date?)   // nil は履歴なし＝全件扱い
    case lastJournals(Int)
    case all
}

enum SummaryMode: Equatable {
    case fullSummary
    case updates(UpdateRange)
}

@MainActor
final class IssueSummarySession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle
    @Published private(set) var validationMessage: String?
    @Published var selectedRange: UpdateRange

    private let issue: Issue
    private let service: AIService
    private var activeRunID: UUID?
    private var streamTask: Task<Void, Never>?

    init(issue: Issue, previousViewedAt: Date?, service: AIService) {
        self.issue = issue
        self.service = service
        self.selectedRange = .sinceLastViewed(previousViewedAt)
    }

    func run(_ mode: SummaryMode) async {
        validationMessage = nil

        cancelActiveRequest()

        switch makeTask(for: mode) {
        case .validation(let message):
            activeRunID = nil
            phase = .idle
            validationMessage = message
        case .success(let task):
            await run(task)
        }
    }

    func cancel() {
        cancelActiveRequest()
        phase = .idle
        validationMessage = nil
    }

    func clear() {
        cancelActiveRequest()
        phase = .idle
        validationMessage = nil
    }

    private func run(_ task: AITask) async {
        let runID = UUID()
        activeRunID = runID
        phase = .streaming(partial: "")

        let driver = Task { [weak self] in
            guard let self else {
                return
            }

            let streamResult = await self.service.stream(task)
            guard self.isCurrentRun(runID) else {
                return
            }

            switch streamResult {
            case .failure(let error):
                self.finish(runID: runID, phase: .failed(error))
            case .success(let stream):
                await self.consume(stream, runID: runID)
            }
        }
        streamTask = driver
        await driver.value
    }

    private func makeTask(for mode: SummaryMode) -> TaskBuildResult {
        switch mode {
        case .fullSummary:
            let input = fullSummaryInput()
            guard !input.description.isEmpty || !input.journals.isEmpty else {
                return .validation("要約対象がありません。説明文またはコメントがあるチケットで実行してください。")
            }

            return .success(AIPromptCatalog.issueSummary(input))
        case .updates(let range):
            selectedRange = range
            let input = updateSummaryInput(range: range)
            guard !input.journals.isEmpty else {
                return .validation("対象期間に更新がありません。")
            }

            return .success(AIPromptCatalog.updateSummary(input))
        }
    }

    private func fullSummaryInput() -> IssueSummaryInput {
        IssueSummaryInput(
            subject: issue.subject,
            description: contentOrEmpty(issue.description),
            journals: excerpts(from: issue.journals)
        )
    }

    private func updateSummaryInput(range: UpdateRange) -> UpdateSummaryInput {
        UpdateSummaryInput(
            subject: issue.subject,
            journals: excerpts(from: journals(in: range))
        )
    }

    private func journals(in range: UpdateRange) -> [Journal] {
        switch range {
        case .sinceLastViewed(nil), .all:
            return issue.journals
        case .sinceLastViewed(let viewedAt?):
            return issue.journals.filter { journal in
                guard let updatedAt = journal.updatedOn ?? journal.createdOn else {
                    return false
                }
                return updatedAt > viewedAt
            }
        case .lastJournals(let count):
            let limitedCount = max(0, count)
            guard limitedCount < issue.journals.count else {
                return issue.journals
            }
            return Array(issue.journals.suffix(limitedCount))
        }
    }

    private func excerpts(from journals: [Journal]) -> [JournalExcerpt] {
        journals.compactMap { journal in
            guard !trimmed(journal.notes).isEmpty else {
                return nil
            }

            return JournalExcerpt(
                authorName: journal.author?.name,
                createdOn: journal.createdOn,
                notes: journal.notes
            )
        }
    }

    private func consume(_ stream: AITextStream, runID: UUID) async {
        var accumulated = ""

        do {
            for try await fragment in stream {
                guard isCurrentRun(runID) else {
                    return
                }

                accumulated += fragment
                phase = .streaming(partial: accumulated)
            }

            finish(runID: runID, phase: .completed(text: accumulated))
        } catch {
            guard isCurrentRun(runID) else {
                return
            }

            if let aiError = error as? AIError, aiError == .cancelled {
                finish(runID: runID, phase: .idle)
            } else {
                finish(runID: runID, phase: .failed(Self.mapError(error)))
            }
        }
    }

    private func finish(runID: UUID, phase newPhase: AIResponsePhase) {
        guard isCurrentRun(runID) else {
            return
        }

        activeRunID = nil
        phase = newPhase
    }

    /// 自 run の駆動 Task のみをキャンセルする（個別中断）。
    /// 他セッションの進行中ストリームには影響しない（一括中断は AIService.cancelAll の責務）。
    private func cancelActiveRequest() {
        activeRunID = nil
        streamTask?.cancel()
        streamTask = nil
    }

    private func isCurrentRun(_ runID: UUID) -> Bool {
        activeRunID == runID
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func contentOrEmpty(_ text: String) -> String {
        trimmed(text).isEmpty ? "" : text
    }

    private static func mapError(_ error: Error) -> AIError {
        (error as? AIError) ?? .unknown(String(describing: error))
    }
}

private enum TaskBuildResult {
    case success(AITask)
    case validation(String)
}
