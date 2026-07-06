import SwiftUI

struct CommentEditView: View {
    @ObservedObject var session: CommentEditSession
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $session.draft)
                .font(.body.monospaced())
                .frame(minHeight: 96)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25))
                )
                .disabled(session.saveState.isSaving)

            if let validationMessage = session.validationMessage {
                messageRow(validationMessage, color: .orange)
            }

            if let error = session.saveState.error {
                messageRow(EditingErrorText.message(for: error), color: .red)
            }

            HStack(spacing: 8) {
                Button("キャンセル") {
                    onCancel()
                }
                .buttonStyle(.plain)
                .disabled(session.saveState.isSaving)

                Spacer()

                if session.saveState.isSaving {
                    ProgressView()
                        .controlSize(.small)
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
    }

    private func messageRow(_ text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text(text)
        }
        .font(.callout)
        .foregroundStyle(color)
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
