import Foundation
import SwiftUI

/// 4 箇所の編集フィールドへ共通適用するタブ切替コンテナ。
struct EditorPreviewContainer<Editor: View>: View {
    @State private var mode: EditorPreviewMode = .edit
    @State private var toggleActionID = UUID()
    @FocusState private var tabsFocused: Bool

    private let text: String
    private let format: ContentFormat
    private let minHeight: CGFloat
    private let editor: Editor

    /// - Parameters:
    ///   - text: プレビュー対象の現在の draft（読み取り専用）
    ///   - format: 記法種別（セッション/VM の contentFormat）
    ///   - minHeight: エディタ/プレビュー領域の最小高さ（呼び出し側の既存値を踏襲）
    ///   - editor: TextEditor を含む編集 UI（バインディングは呼び出し側が所有）
    init(
        text: String,
        format: ContentFormat,
        minHeight: CGFloat,
        @ViewBuilder editor: () -> Editor
    ) {
        self.text = text
        self.format = format
        self.minHeight = minHeight
        self.editor = editor()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            Picker("表示モード", selection: $mode) {
                Text("編集").tag(EditorPreviewMode.edit)
                Text("プレビュー").tag(EditorPreviewMode.preview)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("editorPreviewTabs")
            .focused($tabsFocused)

            ZStack(alignment: .topLeading) {
                editor
                    .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                    .opacity(mode == .edit ? 1 : 0)
                    .allowsHitTesting(mode == .edit)
                    .accessibilityHidden(mode != .edit)

                if mode == .preview {
                    ContentPreviewView(text: text, format: format)
                        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        }
        .focusedValue(\.editorPreviewToggle, toggleAction)
        .onChange(of: mode) { newMode in
            keepFocusForPreviewMode(newMode)
        }
    }

    private var toggleAction: EditorPreviewToggleAction {
        EditorPreviewToggleAction(id: toggleActionID) {
            mode.toggle()
            keepFocusForPreviewMode(mode)
        }
    }

    private func keepFocusForPreviewMode(_ mode: EditorPreviewMode) {
        guard mode == .preview else { return }
        tabsFocused = true
    }
}
