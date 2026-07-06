import SwiftUI

struct DescriptionEditorView: View {
    @ObservedObject var session: DescriptionEditSession
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $session.draft)
                .font(.body.monospaced())
                .frame(minHeight: 180)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25))
                )
                .disabled(session.saveState.isSaving)
                .accessibilityIdentifier("descriptionEditorField")

            if let error = session.saveState.error {
                errorRow(error)
            }

            HStack(spacing: 8) {
                Button("キャンセル") {
                    onCancel()
                }
                .disabled(session.saveState.isSaving)

                Spacer()

                if session.saveState.isSaving {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityIdentifier("descriptionSavingIndicator")
                }

                Button(session.saveState.error == nil ? "保存" : "再試行") {
                    Task { await session.save() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(session.saveState.isSaving)
                .accessibilityIdentifier("descriptionSave")
            }
        }
        .confirmationDialog(
            "説明が他のユーザーによって更新されています",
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

    private func errorRow(_ error: AppError) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text(EditingErrorText.message(for: error))
        }
        .font(.callout)
        .foregroundStyle(.red)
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
