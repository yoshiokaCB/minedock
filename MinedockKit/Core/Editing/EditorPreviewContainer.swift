import Foundation
import SwiftUI

/// 4 箇所の編集フィールドへ共通適用するタブ切替コンテナ。
struct EditorPreviewContainer<Editor: View>: View {
    @State private var mode: EditorPreviewMode = .edit
    @State private var toggleActionID = UUID()
    @State private var expandActionID = UUID()
    @State private var isExpandedEditorPresented = false
    @State private var expandedEditorInitialText = ""
    @FocusState private var tabsFocused: Bool

    @Binding private var text: String
    private let format: ContentFormat
    private let minHeight: CGFloat
    private let expandDisabled: Bool
    private let onExpandedDirtyChanged: ((Bool) -> Void)?
    private let editor: Editor

    /// - Parameters:
    ///   - text: 現在の draft。プレビュー表示は読み取りのみ。書き込みは拡大シートの完了コミット時のみ
    ///   - format: 記法種別（セッション/VM の contentFormat）
    ///   - minHeight: エディタ/プレビュー領域の最小高さ（呼び出し側の既存値を踏襲）
    ///   - expandDisabled: 拡大ボタンの無効化
    ///   - onExpandedDirtyChanged: シート内未反映変更の有無の通知
    ///   - editor: TextEditor を含む編集 UI（バインディングは呼び出し側が所有）
    init(
        text: Binding<String>,
        format: ContentFormat,
        minHeight: CGFloat,
        expandDisabled: Bool = false,
        onExpandedDirtyChanged: ((Bool) -> Void)? = nil,
        @ViewBuilder editor: () -> Editor
    ) {
        self._text = text
        self.format = format
        self.minHeight = minHeight
        self.expandDisabled = expandDisabled
        self.onExpandedDirtyChanged = onExpandedDirtyChanged
        self.editor = editor()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            HStack {
                Picker("表示モード", selection: $mode) {
                    Text("編集").tag(EditorPreviewMode.edit)
                    Text("プレビュー").tag(EditorPreviewMode.preview)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("editorPreviewTabs")
                .focused($tabsFocused)

                Spacer()

                Button {
                    expandEditor()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .help("拡大して編集")
                .disabled(expandDisabled)
                .accessibilityIdentifier("editorExpandButton")
            }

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
        .focusedValue(\.editorExpand, expandAction)
        .sheet(isPresented: $isExpandedEditorPresented) {
            ExpandedEditorSheet(
                initialText: expandedEditorInitialText,
                format: format,
                onDirtyChanged: { isDirty in
                    onExpandedDirtyChanged?(isDirty)
                },
                onDone: { commitValue in
                    if let commitValue {
                        text = commitValue
                    }
                    isExpandedEditorPresented = false
                },
                onCancel: {
                    isExpandedEditorPresented = false
                }
            )
        }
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

    private var expandAction: EditorExpandAction {
        EditorExpandAction(id: expandActionID) {
            expandEditor()
        }
    }

    private func keepFocusForPreviewMode(_ mode: EditorPreviewMode) {
        guard mode == .preview else { return }
        tabsFocused = true
    }

    private func expandEditor() {
        guard !expandDisabled, !isExpandedEditorPresented else { return }
        expandedEditorInitialText = text
        isExpandedEditorPresented = true
    }
}
