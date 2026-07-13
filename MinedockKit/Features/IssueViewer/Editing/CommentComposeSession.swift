import Foundation
import Combine

@MainActor
final class CommentComposeSession: ObservableObject {
    private let service: RedmineService
    private let context: RedmineServerContext
    private let issueId: Int

    /// AI 提案・レビューシートに供給する実行サービス。
    let aiService: AIService

    @Published var draft: String = ""
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    /// AI 提案が未確定の間 true（既存 expandedEditorHasUnappliedChanges と同型の集約対象）。
    @Published var aiProposalHasPendingChanges: Bool = false
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var validationMessage: String?

    var onSaved: ((Issue) -> Void)?

    init(
        issueId: Int,
        context: RedmineServerContext,
        service: RedmineService,
        aiService: AIService = DisabledAIService()
    ) {
        self.service = service
        self.context = context
        self.aiService = aiService
        self.issueId = issueId
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || expandedEditorHasUnappliedChanges
            || aiProposalHasPendingChanges
    }

    /// 現在の下書きを原文に AI 提案セッションを生成し、適用・未確定通知をこのセッションへ橋渡しする。
    func makeProposalSession(action: ProposalAction) -> AIProposalSession {
        let proposal = AIProposalSession(originalText: draft, action: action, service: aiService)
        proposal.onApply = { [weak self] text in self?.draft = text }
        proposal.onPendingChanged = { [weak self] pending in self?.aiProposalHasPendingChanges = pending }
        return proposal
    }

    func submit() async {
        validationMessage = nil
        let notes = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else {
            validationMessage = "コメントを入力してください"
            return
        }
        guard saveState.beginSaving() else { return }

        let result = await service.addComment(context, issueId: issueId, notes: notes)
        switch result {
        case .success(let issue):
            draft = ""
            saveState.finishSaving()
            onSaved?(issue)
        case .failure(let error):
            saveState.fail(error)
        }
    }

    func discardDraft() {
        draft = ""
        validationMessage = nil
        saveState.finishSaving()
    }
}
