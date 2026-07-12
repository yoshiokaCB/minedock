import SwiftUI

struct CommentEditView: View {
    @ObservedObject var session: CommentEditSession
    let onCancel: () -> Void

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
                Button("キャンセル") {
                    onCancel()
                }
                .buttonStyle(.plain)
                .disabled(session.saveState.isSaving)

                AIAssistControls { action in
                    proposalSession = session.makeProposalSession(action: action)
                }

                Spacer()

                if session.saveState.isSaving {
                    SavingIndicator()
                }

                Button(session.saveState.error == nil ? "保存" : "再試行") {
                    Task { await session.save() }
                }
                .buttonStyle(.plain)
                .disabled(session.saveState.isSaving)
            }
        }
        .confirmationDialog(
            "コメントが他のユーザーによって更新されています",
            isPresented: conflictBinding,
            titleVisibility: .visible
        ) {
            Button("上書き保存", role: .destructive) {
                Task { await session.confirmOverwrite() }
            }
            Button("キャンセル", role: .cancel) {
                session.cancelOverwrite()
            }
        }
        .aiProposalSheet($proposalSession)
    }

    private var conflictBinding: Binding<Bool> {
        Binding(
            get: { session.conflictPrompt != nil },
            set: { newValue in
                if !newValue {
                    session.cancelOverwrite()
                }
            }
        )
    }
}
