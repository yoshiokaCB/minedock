import Foundation
import Combine

@MainActor
final class DescriptionEditSession: ObservableObject {
    private let service: RedmineService
    private let context: RedmineServerContext
    private let issueId: Int
    private let snapshotUpdatedOn: Date?
    private var initialDescription: String

    /// AI 提案・レビューシートに供給する実行サービス。
    let aiService: AIService

    @Published var draft: String
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    /// AI 提案が未確定の間 true（既存 expandedEditorHasUnappliedChanges と同型の集約対象）。
    @Published var aiProposalHasPendingChanges: Bool = false
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var conflictPrompt: ConflictPrompt?

    var onSaved: ((Issue) -> Void)?

    init(
        issue: Issue,
        context: RedmineServerContext,
        service: RedmineService,
        aiService: AIService = DisabledAIService()
    ) {
        self.service = service
        self.context = context
        self.aiService = aiService
        self.issueId = issue.id
        self.snapshotUpdatedOn = issue.updatedOn
        self.initialDescription = issue.description
        self.draft = issue.description
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        draft != initialDescription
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
        guard saveState.beginSaving() else { return }

        if let snapshotUpdatedOn {
            let latest = await service.refreshIssueDetail(context, id: issueId)
            switch latest {
            case .success(let issue):
                if let remoteUpdatedOn = issue.updatedOn, remoteUpdatedOn != snapshotUpdatedOn {
                    saveState.finishSaving()
                    conflictPrompt = ConflictPrompt(remoteUpdatedOn: remoteUpdatedOn)
                    return
                }
            case .failure(let error):
                saveState.fail(error)
                return
            }
        }

        await performSave()
    }

    func confirmOverwrite() async {
        conflictPrompt = nil
        guard saveState.beginSaving() else { return }
        await performSave()
    }

    func cancelOverwrite() {
        conflictPrompt = nil
    }

    private func performSave() async {
        let result = await service.updateIssueDescription(
            context,
            issueId: issueId,
            description: draft
        )
        switch result {
        case .success(let issue):
            initialDescription = issue.description
            saveState.finishSaving()
            onSaved?(issue)
        case .failure(let error):
            saveState.fail(error)
        }
    }
}
