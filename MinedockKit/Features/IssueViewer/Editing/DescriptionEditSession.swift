import Foundation
import Combine

@MainActor
final class DescriptionEditSession: ObservableObject {
    private let service: RedmineService
    private let context: RedmineServerContext
    private let issueId: Int
    private let snapshotUpdatedOn: Date?
    private var initialDescription: String

    @Published var draft: String
    @Published var expandedEditorHasUnappliedChanges: Bool = false
    @Published private(set) var saveState: SaveState = .idle
    @Published private(set) var conflictPrompt: ConflictPrompt?

    var onSaved: ((Issue) -> Void)?

    init(
        issue: Issue,
        context: RedmineServerContext,
        service: RedmineService
    ) {
        self.service = service
        self.context = context
        self.issueId = issue.id
        self.snapshotUpdatedOn = issue.updatedOn
        self.initialDescription = issue.description
        self.draft = issue.description
    }

    var contentFormat: ContentFormat { context.contentFormat }

    var hasUnsavedChanges: Bool {
        draft != initialDescription || expandedEditorHasUnappliedChanges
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
