import Foundation
import Combine

@MainActor
final class IssueComposerViewModel: ObservableObject {
    let project: Project

    private let context: RedmineServerContext
    private let service: RedmineService
    private let aiService: AIService
    private var baselineTrackerId: Int?
    private var baselinePriorityId: Int?

    @Published var draft: IssueDraft
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    /// AI 下書き支援（IssueDraftAssistSession）が未確定の提案を保持している間 true。
    @Published var aiDraftHasPendingChanges: Bool = false
    /// 説明文欄の AI 提案（AIProposalSession）が未確定の間 true。
    @Published var aiProposalHasPendingChanges: Bool = false
    @Published private(set) var metadataState: LoadState<IssueCreationMetadata> = .idle
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var validationMessage: String?

    /// AI 下書き支援セッション（短い記述 → 件名・説明文の生成）。
    let draftAssistSession: IssueDraftAssistSession

    var onCreated: ((Issue) -> Void)?

    init(
        project: Project,
        context: RedmineServerContext,
        service: RedmineService,
        aiService: AIService = DisabledAIService()
    ) {
        self.project = project
        self.context = context
        self.service = service
        self.aiService = aiService
        self.draft = IssueDraft(projectIdentifier: project.identifier)
        self.draftAssistSession = IssueDraftAssistSession(service: aiService)

        configureDraftAssistSession()
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        !draft.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || draft.trackerId != baselineTrackerId
            || draft.priorityId != baselinePriorityId
            || expandedEditorHasUnappliedChanges
            || aiDraftHasPendingChanges
            || aiProposalHasPendingChanges
    }

    /// 説明文欄向けの AI 提案セッション（校正/文体調整/言い換え）を組み立てる。
    ///
    /// 適用時は説明文 draft を置換し、未確定フラグをコンポーザの破棄確認へ集約する。
    func makeDescriptionProposalSession(action: ProposalAction) -> AIProposalSession {
        let session = AIProposalSession(
            originalText: draft.description,
            action: action,
            service: aiService
        )
        session.onApply = { [weak self] text in
            self?.draft.description = text
        }
        session.onPendingChanged = { [weak self] pending in
            self?.aiProposalHasPendingChanges = pending
        }
        return session
    }

    /// 下書き支援セッションの適用/未確定フラグをコンポーザへ橋渡しする。
    private func configureDraftAssistSession() {
        draftAssistSession.onApply = { [weak self] proposal in
            guard let self else { return }
            // 適用後も件名・説明文欄はユーザーが編集可能なまま（要件 7.3）。
            self.draft.subject = proposal.subject
            self.draft.description = proposal.description
        }
        draftAssistSession.onPendingChanged = { [weak self] pending in
            self?.aiDraftHasPendingChanges = pending
        }
    }

    var metadata: IssueCreationMetadata? {
        metadataState.value
    }

    var canEditSelections: Bool {
        metadataState.value != nil && !saveState.isSaving
    }

    var isCreateActionAvailable: Bool {
        guard let metadata = metadataState.value else { return false }
        return !metadata.trackers.isEmpty && !saveState.isSaving
    }

    var creationBlockMessage: String? {
        switch metadataState {
        case .idle, .loading:
            return "選択肢を取得中です。"
        case .error:
            return "選択肢を取得できませんでした。"
        case .loaded(let metadata) where metadata.trackers.isEmpty:
            return "このプロジェクトではトラッカーが利用できないため作成できません。"
        case .loaded:
            return nil
        }
    }

    func loadMetadata() async {
        guard !metadataState.isLoading else { return }

        metadataState = .loading
        let result = await service.loadIssueCreationMetadata(
            context,
            projectIdentifier: project.identifier
        )
        switch result {
        case .success(let metadata):
            apply(metadata)
            metadataState = .loaded(metadata)
        case .failure(let error):
            metadataState = .error(error)
        }
    }

    func create() async {
        validationMessage = nil

        let subject = draft.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty else {
            validationMessage = "題名を入力してください。"
            return
        }

        guard let metadata = metadataState.value else {
            validationMessage = "トラッカーと優先度の選択肢を取得してください。"
            return
        }

        guard !metadata.trackers.isEmpty else {
            validationMessage = "このプロジェクトではトラッカーが利用できないため作成できません。"
            return
        }

        if draft.trackerId == nil {
            draft.trackerId = metadata.trackers.first?.id
        }

        guard saveState.beginSaving() else { return }

        var requestDraft = draft
        requestDraft.subject = subject
        let result = await service.createIssue(context, draft: requestDraft)
        switch result {
        case .success(let issue):
            saveState.finishSaving()
            onCreated?(issue)
        case .failure(let error):
            saveState.fail(error)
        }
    }

    private func apply(_ metadata: IssueCreationMetadata) {
        let trackerId = draft.trackerId ?? metadata.trackers.first?.id
        let priorityId = draft.priorityId ?? metadata.defaultPriority?.id

        draft.trackerId = trackerId
        draft.priorityId = priorityId
        baselineTrackerId = trackerId
        baselinePriorityId = priorityId
        validationMessage = nil
    }
}
