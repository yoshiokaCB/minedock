import Foundation
import Combine

@MainActor
final class CommentComposeSession: ObservableObject {
    private let service: RedmineService
    private let context: RedmineServerContext
    private let issueId: Int

    @Published var draft: String = ""
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var validationMessage: String?

    var onSaved: ((Issue) -> Void)?

    init(
        issueId: Int,
        context: RedmineServerContext,
        service: RedmineService
    ) {
        self.service = service
        self.context = context
        self.issueId = issueId
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || expandedEditorHasUnappliedChanges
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
