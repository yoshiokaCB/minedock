import Foundation
import Combine

/// 校正/書き換えのアクション種別（UI メニューと 1:1）。
enum ProposalAction: Equatable {
    case proofread
    case rewrite(RewriteStyle)
    case paraphrase
}

@MainActor
final class AIProposalSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle {
        didSet {
            notifyPendingIfNeeded()
        }
    }
    @Published private(set) var validationMessage: String?

    let originalText: String
    let action: ProposalAction

    /// 提案が未確定の間 true（4.5 の集約対象）。
    var hasPendingProposal: Bool {
        Self.isPending(phase)
    }

    /// 適用時にホストの draft を置換するコールバック（4.3）。
    var onApply: ((String) -> Void)?
    /// hasPendingProposal の変化通知（ホストの aiProposalHasPendingChanges へ反映）。
    var onPendingChanged: ((Bool) -> Void)?

    private let service: AIService
    private var activeRunID: UUID?
    private var streamTask: Task<Void, Never>?
    private var lastNotifiedPending = false

    init(originalText: String, action: ProposalAction, service: AIService) {
        self.originalText = originalText
        self.action = action
        self.service = service
    }

    func start() async {
        validationMessage = nil

        guard !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            activeRunID = nil
            phase = .idle
            validationMessage = "AI 支援の対象テキストを入力してください。"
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

            let streamResult = await self.service.stream(self.task())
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
        guard case .completed(let text) = phase else {
            return
        }

        onApply?(text)
        activeRunID = nil
        phase = .idle
        validationMessage = nil
    }

    func discard() {
        cancelActiveRequest()
        phase = .idle
        validationMessage = nil
    }

    func retry() async {
        guard case .failed = phase else {
            return
        }

        await start()
    }

    private func task() -> AITask {
        switch action {
        case .proofread:
            return AIPromptCatalog.proofread(text: originalText)
        case .rewrite(let style):
            return AIPromptCatalog.rewrite(text: originalText, style: style)
        case .paraphrase:
            return AIPromptCatalog.paraphrase(text: originalText)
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
