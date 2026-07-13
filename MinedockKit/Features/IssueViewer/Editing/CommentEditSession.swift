import Foundation
import Combine

@MainActor
final class CommentEditSession: ObservableObject {
    let journalId: Int

    private let service: RedmineService
    private let context: RedmineServerContext
    private let issueId: Int
    private let snapshotUpdatedOn: Date?
    private var initialNotes: String

    /// AI 提案・レビューシートに供給する実行サービス。
    let aiService: AIService

    @Published var draft: String
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    /// AI 提案が未確定の間 true（既存 expandedEditorHasUnappliedChanges と同型の集約対象）。
    @Published var aiProposalHasPendingChanges: Bool = false
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var conflictPrompt: ConflictPrompt?
    @Published private(set) var validationMessage: String?

    var onSaved: ((Issue) -> Void)?

    init(
        issueId: Int,
        journal: Journal,
        context: RedmineServerContext,
        service: RedmineService,
        aiService: AIService = DisabledAIService()
    ) {
        self.service = service
        self.context = context
        self.aiService = aiService
        self.issueId = issueId
        self.journalId = journal.id
        self.snapshotUpdatedOn = journal.updatedOn
        self.initialNotes = journal.notes
        self.draft = journal.notes
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        draft != initialNotes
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

    func save() async {
        validationMessage = nil
        let notes = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else {
            validationMessage = "コメントを入力してください"
            return
        }
        guard saveState.beginSaving() else { return }

        if let snapshotUpdatedOn {
            let latest = await service.refreshIssueDetail(context, id: issueId)
            switch latest {
            case .success(let issue):
                guard let remote = issue.journals.first(where: { $0.id == journalId }) else {
                    saveState.fail(.notFound)
                    return
                }
                if let remoteUpdatedOn = remote.updatedOn, remoteUpdatedOn != snapshotUpdatedOn {
                    saveState.finishSaving()
                    conflictPrompt = ConflictPrompt(remoteUpdatedOn: remoteUpdatedOn)
                    return
                }
            case .failure(let error):
                saveState.fail(error)
                return
            }
        }

        await performSave(notes: notes)
    }

    func confirmOverwrite() async {
        conflictPrompt = nil
        let notes = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else {
            validationMessage = "コメントを入力してください"
            return
        }
        guard saveState.beginSaving() else { return }
        await performSave(notes: notes)
    }

    func cancelOverwrite() {
        conflictPrompt = nil
    }

    private func performSave(notes: String) async {
        let result = await service.updateComment(
            context,
            issueId: issueId,
            journalId: journalId,
            notes: notes
        )
        switch result {
        case .success(let issue):
            initialNotes = issue.journals.first(where: { $0.id == journalId })?.notes ?? notes
            saveState.finishSaving()
            onSaved?(issue)
        case .failure(let error):
            saveState.fail(error)
        }
    }
}
