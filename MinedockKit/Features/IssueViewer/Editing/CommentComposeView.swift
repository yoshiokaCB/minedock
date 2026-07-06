import SwiftUI

struct CommentComposeView: View {
    @ObservedObject var session: CommentComposeSession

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
                Spacer()
                if session.saveState.isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Button(session.saveState.error == nil ? "送信" : "再試行") {
                    Task { await session.submit() }
                }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(session.saveState.isSaving)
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
}
