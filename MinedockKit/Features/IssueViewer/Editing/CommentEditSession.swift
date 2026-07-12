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

    @Published var draft: String
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var conflictPrompt: ConflictPrompt?
    @Published private(set) var validationMessage: String?

    var onSaved: ((Issue) -> Void)?

    init(
        issueId: Int,
        journal: Journal,
        context: RedmineServerContext,
        service: RedmineService
    ) {
        self.service = service
        self.context = context
        self.issueId = issueId
        self.journalId = journal.id
        self.snapshotUpdatedOn = journal.updatedOn
        self.initialNotes = journal.notes
        self.draft = journal.notes
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        draft != initialNotes || expandedEditorHasUnappliedChanges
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
