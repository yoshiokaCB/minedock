import SwiftUI

struct CommentComposeView: View {
    @ObservedObject var session: CommentComposeSession

    @State private var proposalSession: AIProposalSession?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            EditorPreviewContainer(
                text: $session.draft,
                format: session.contentFormat,
                minHeight: 96,
                expandDisabled: session.saveState.isSaving,
                onExpandedDirtyChanged: { session.expandedEditorHasUnappliedChanges = $0 }
            ) {
                TextEditor(text: $session.draft)
                    .frame(minHeight: 96)
                    .editorFieldStyle()
                    .disabled(session.saveState.isSaving)
            }

            if let validationMessage = session.validationMessage {
                MessageRow(validationMessage, severity: .warning)
            }

            if let error = session.saveState.error {
                MessageRow(EditingErrorText.message(for: error), severity: .error)
            }

            HStack(spacing: DesignTokens.Spacing.md) {
                AIAssistControls { action in
                    proposalSession = session.makeProposalSession(action: action)
                }

                Spacer()
                if session.saveState.isSaving {
                    SavingIndicator()
                }
                Button(session.saveState.error == nil ? "送信" : "再試行") {
                    Task { await session.submit() }
                }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(session.saveState.isSaving)
            }
        }
        .aiProposalSheet($proposalSession)
    }
}
