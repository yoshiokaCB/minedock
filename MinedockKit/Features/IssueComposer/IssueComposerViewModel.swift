import Foundation
import Combine

@MainActor
final class IssueComposerViewModel: ObservableObject {
    let project: Project

    private let context: RedmineServerContext
    private let service: RedmineService
    private var baselineTrackerId: Int?
    private var baselinePriorityId: Int?

    @Published var draft: IssueDraft
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    @Published private(set) var metadataState: LoadState<IssueCreationMetadata> = .idle
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var validationMessage: String?

    var onCreated: ((Issue) -> Void)?

    init(
        project: Project,
        context: RedmineServerContext,
        service: RedmineService
    ) {
        self.project = project
        self.context = context
        self.service = service
        self.draft = IssueDraft(projectIdentifier: project.identifier)
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        !draft.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || draft.trackerId != baselineTrackerId
            || draft.priorityId != baselinePriorityId
            || expandedEditorHasUnappliedChanges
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
