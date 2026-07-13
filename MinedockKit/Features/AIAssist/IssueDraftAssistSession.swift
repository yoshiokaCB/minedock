import Foundation
import Combine

@MainActor
final class IssueDraftAssistSession: ObservableObject {
    @Published var brief: String = ""
    @Published private(set) var phase: AIResponsePhase = .idle {
        didSet {
            notifyPendingIfNeeded()
        }
    }
    @Published private(set) var validationMessage: String?

    var proposal: IssueDraftProposal? {
        guard case .completed(let text) = phase else {
            return nil
        }

        return IssueDraftProposalParser.parse(text)
    }

    /// 提案が未確定の間 true（コンポーザの破棄確認へ集約する）。
    var hasPendingProposal: Bool {
        Self.isPending(phase)
    }

    var onApply: ((IssueDraftProposal) -> Void)?
    var onPendingChanged: ((Bool) -> Void)?

    private let service: AIService
    private var activeRunID: UUID?
    private var streamTask: Task<Void, Never>?
    private var lastNotifiedPending = false

    init(service: AIService) {
        self.service = service
    }

    func generate() async {
        validationMessage = nil

        let requestBrief = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestBrief.isEmpty else {
            activeRunID = nil
            phase = .idle
            validationMessage = "下書き生成に使う短い記述を入力してください。"
            return
        }

        cancelActiveRequest()

        let runID = UUID()
        activeRunID = runID
        phase = .streaming(partial: "")

        let driver = Task { [weak self] in
            guard let self else {
                return
            }

            let streamResult = await self.service.stream(AIPromptCatalog.issueDraft(brief: requestBrief))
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

    func cancel() {
        cancelActiveRequest()
        phase = .idle
        validationMessage = nil
    }

    func apply() {
        guard let proposal else {
            return
        }

        onApply?(proposal)
        activeRunID = nil
        phase = .idle
        validationMessage = nil
    }

    func discard() {
        cancelActiveRequest()
        phase = .idle
        validationMessage = nil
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

    private func notifyPendingIfNeeded() {
        let pending = Self.isPending(phase)
        guard pending != lastNotifiedPending else {
            return
        }

        lastNotifiedPending = pending
        onPendingChanged?(pending)
    }

    private static func isPending(_ phase: AIResponsePhase) -> Bool {
        switch phase {
        case .streaming, .completed:
            return true
        case .idle, .failed:
            return false
        }
    }

    private static func mapError(_ error: Error) -> AIError {
        (error as? AIError) ?? .unknown(String(describing: error))
    }
}
