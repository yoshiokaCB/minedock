import XCTest
@testable import MinedockKit

@MainActor
final class IssueEditingSessionTests: XCTestCase {
    private let context = RedmineServerContext.stub()

    private func issue(
        description: String = "Body",
        updatedOn: Date? = nil,
        journals: [Journal] = []
    ) -> Issue {
        Issue(
            id: 1,
            subject: "Subject",
            description: description,
            updatedOn: updatedOn,
            journals: journals
        )
    }

    func testDescriptionEditSessionExposesContentFormatFromContext() {
        let context = RedmineServerContext.stub(contentFormat: .textile)
        let session = DescriptionEditSession(
            issue: issue(),
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertEqual(session.contentFormat, context.contentFormat)
    }

    func testCommentComposeSessionExposesContentFormatFromContext() {
        let context = RedmineServerContext.stub(contentFormat: .textile)
        let session = CommentComposeSession(
            issueId: 1,
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertEqual(session.contentFormat, context.contentFormat)
    }

    func testCommentEditSessionExposesContentFormatFromContext() {
        let context = RedmineServerContext.stub(contentFormat: .textile)
        let journal = Journal(id: 10, author: nil, notes: "Old", createdOn: nil)
        let session = CommentEditSession(
            issueId: 1,
            journal: journal,
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertEqual(session.contentFormat, context.contentFormat)
    }

    func testDescriptionEditSessionExpandedEditorUnappliedChangesAffectUnsavedChanges() {
        let session = DescriptionEditSession(
            issue: issue(description: "Body"),
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertFalse(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true

        XCTAssertTrue(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = false

        XCTAssertFalse(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true
        session.draft = "Committed body"
        session.expandedEditorHasUnappliedChanges = false

        XCTAssertTrue(session.hasUnsavedChanges)

        session.draft = "Body"

        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testCommentComposeSessionExpandedEditorUnappliedChangesAffectUnsavedChanges() {
        let session = CommentComposeSession(
            issueId: 1,
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertFalse(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true

        XCTAssertTrue(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = false

        XCTAssertFalse(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true
        session.draft = "Committed note"
        session.expandedEditorHasUnappliedChanges = false

        XCTAssertTrue(session.hasUnsavedChanges)

        session.draft = ""

        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testCommentEditSessionExpandedEditorUnappliedChangesAffectUnsavedChanges() {
        let journal = Journal(id: 10, author: nil, notes: "Old", createdOn: nil)
        let session = CommentEditSession(
            issueId: 1,
            journal: journal,
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertFalse(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true

        XCTAssertTrue(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = false

        XCTAssertFalse(session.hasUnsavedChanges)

        session.expandedEditorHasUnappliedChanges = true
        session.draft = "Committed note"
        session.expandedEditorHasUnappliedChanges = false

        XCTAssertTrue(session.hasUnsavedChanges)

        session.draft = "Old"

        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testDescriptionEditSessionAIProposalPendingAffectsUnsavedChanges() {
        let session = DescriptionEditSession(
            issue: issue(description: "Body"),
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertFalse(session.hasUnsavedChanges)

        session.aiProposalHasPendingChanges = true

        XCTAssertTrue(session.hasUnsavedChanges)

        session.aiProposalHasPendingChanges = false

        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testCommentEditSessionAIProposalPendingAffectsUnsavedChanges() {
        let journal = Journal(id: 10, author: nil, notes: "Old", createdOn: nil)
        let session = CommentEditSession(
            issueId: 1,
            journal: journal,
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertFalse(session.hasUnsavedChanges)

        session.aiProposalHasPendingChanges = true

        XCTAssertTrue(session.hasUnsavedChanges)

        session.aiProposalHasPendingChanges = false

        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testCommentComposeSessionAIProposalPendingAffectsUnsavedChanges() {
        let session = CommentComposeSession(
            issueId: 1,
            context: context,
            service: StubIssueRedmineService()
        )

        XCTAssertFalse(session.hasUnsavedChanges)

        session.aiProposalHasPendingChanges = true

        XCTAssertTrue(session.hasUnsavedChanges)

        session.aiProposalHasPendingChanges = false

        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testDescriptionEditSessionProposalApplyReplacesDraftAndClearsPending() {
        let session = DescriptionEditSession(
            issue: issue(description: "Body"),
            context: context,
            service: StubIssueRedmineService()
        )

        let proposal = session.makeProposalSession(action: .proofread)
        XCTAssertEqual(proposal.originalText, "Body")

        // 未確定通知の橋渡し（onPendingChanged → aiProposalHasPendingChanges）
        proposal.onPendingChanged?(true)
        XCTAssertTrue(session.aiProposalHasPendingChanges)

        // 適用（onApply → draft 置換、通常の未保存変更として扱われる）
        proposal.onApply?("Proofread body")
        proposal.onPendingChanged?(false)

        XCTAssertEqual(session.draft, "Proofread body")
        XCTAssertFalse(session.aiProposalHasPendingChanges)
        XCTAssertTrue(session.hasUnsavedChanges)
    }

    func testDescriptionSaveChecksConflictThenSaves() async {
        let timestamp = Date(timeIntervalSince1970: 100)
        let original = issue(updatedOn: timestamp)
        let updated = issue(description: "Updated", updatedOn: timestamp)
        let service = StubIssueRedmineService()
        service.refreshIssueDetailResults[1] = .success(original)
        service.updateIssueDescriptionResults = [.success(updated)]
        let session = DescriptionEditSession(issue: original, context: context, service: service)
        var savedIssue: Issue?
        session.onSaved = { savedIssue = $0 }

        session.draft = "Updated"
        await session.save()

        XCTAssertEqual(service.refreshIssueDetailIds, [1])
        XCTAssertEqual(service.updateIssueDescriptionArguments.first?.description, "Updated")
        XCTAssertEqual(savedIssue?.description, "Updated")
        XCTAssertEqual(session.saveState, .idle)
    }

    func testDescriptionSaveDetectsConflictAndKeepsDraft() async {
        let originalTimestamp = Date(timeIntervalSince1970: 100)
        let remoteTimestamp = Date(timeIntervalSince1970: 200)
        let service = StubIssueRedmineService()
        service.refreshIssueDetailResults[1] = .success(issue(updatedOn: remoteTimestamp))
        let session = DescriptionEditSession(
            issue: issue(updatedOn: originalTimestamp),
            context: context,
            service: service
        )

        session.draft = "Local edit"
        await session.save()

        XCTAssertEqual(session.conflictPrompt?.remoteUpdatedOn, remoteTimestamp)
        XCTAssertEqual(session.draft, "Local edit")
        XCTAssertTrue(service.updateIssueDescriptionArguments.isEmpty)
    }

    func testCommentComposeRejectsBlankAndDoesNotSend() async {
        let service = StubIssueRedmineService()
        let session = CommentComposeSession(issueId: 1, context: context, service: service)

        session.draft = "   \n"
        await session.submit()

        XCTAssertEqual(session.validationMessage, "コメントを入力してください")
        XCTAssertTrue(service.addCommentArguments.isEmpty)
    }

    func testCommentComposeSendsTrimmedNotesAndClearsDraft() async {
        let service = StubIssueRedmineService()
        service.addCommentResults = [.success(issue(journals: [
            Journal(id: 10, author: nil, notes: "New note", createdOn: nil)
        ]))]
        let session = CommentComposeSession(issueId: 1, context: context, service: service)

        session.draft = "  New note  "
        await session.submit()

        XCTAssertEqual(service.addCommentArguments.first?.notes, "New note")
        XCTAssertEqual(session.draft, "")
        XCTAssertEqual(session.saveState, .idle)
    }

    func testCommentEditDetectsJournalConflict() async {
        let originalUpdatedOn = Date(timeIntervalSince1970: 100)
        let remoteUpdatedOn = Date(timeIntervalSince1970: 200)
        let originalJournal = Journal(
            id: 10,
            author: nil,
            notes: "Old",
            createdOn: nil,
            updatedOn: originalUpdatedOn
        )
        let remoteJournal = Journal(
            id: 10,
            author: nil,
            notes: "Remote",
            createdOn: nil,
            updatedOn: remoteUpdatedOn
        )
        let service = StubIssueRedmineService()
        service.refreshIssueDetailResults[1] = .success(issue(journals: [remoteJournal]))
        let session = CommentEditSession(
            issueId: 1,
            journal: originalJournal,
            context: context,
            service: service
        )

        session.draft = "Local"
        await session.save()

        XCTAssertEqual(session.conflictPrompt?.remoteUpdatedOn, remoteUpdatedOn)
        XCTAssertTrue(service.updateCommentArguments.isEmpty)
    }

    func testCommentEditRejectsBlankAndDoesNotSend() async {
        let service = StubIssueRedmineService()
        let journal = Journal(id: 10, author: nil, notes: "Old", createdOn: nil)
        let session = CommentEditSession(
            issueId: 1,
            journal: journal,
            context: context,
            service: service
        )

        session.draft = "  "
        await session.save()

        XCTAssertEqual(session.validationMessage, "コメントを入力してください")
        XCTAssertTrue(service.updateCommentArguments.isEmpty)
    }
}
