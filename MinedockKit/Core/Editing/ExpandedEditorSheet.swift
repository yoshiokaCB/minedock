import SwiftUI

/// 拡大編集シート本体。
struct ExpandedEditorSheet: View {
    @State private var draft: ExpandedEditorDraftState
    @State private var isPreviewVisible: Bool
    @State private var previewText: String
    @State private var isDiscardConfirmationPresented: Bool
    @State private var hasInitializedAppearance: Bool
    @State private var lastReportedDirtyState: Bool
    @FocusState private var editorFocused: Bool

    private let format: ContentFormat
    private let onDirtyChanged: (Bool) -> Void
    private let onDone: (String?) -> Void
    private let onCancel: () -> Void

    private static let previewDebounceNanoseconds: UInt64 = 200_000_000

    /// - Parameters:
    ///   - initialText: シートを開いた時点の draft（ワーキングコピーの初期値）
    ///   - format: 記法種別（呼び出し元の contentFormat をそのまま渡す）
    ///   - onDirtyChanged: 未反映変更の有無が変化したときの通知（クローズ時は必ず false）
    ///   - onDone: 完了。commitValue（無変更なら nil）を渡す
    ///   - onCancel: キャンセル確定（破棄確認通過後を含む）。draft へは何も書かない
    init(
        initialText: String,
        format: ContentFormat,
        onDirtyChanged: @escaping (Bool) -> Void,
        onDone: @escaping (String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._draft = State(
            initialValue: ExpandedEditorDraftState(
                originalText: initialText,
                workingText: initialText
            )
        )
        self._isPreviewVisible = State(initialValue: true)
        self._previewText = State(initialValue: initialText)
        self._isDiscardConfirmationPresented = State(initialValue: false)
        self._hasInitializedAppearance = State(initialValue: false)
        self._lastReportedDirtyState = State(initialValue: false)
        self.format = format
        self.onDirtyChanged = onDirtyChanged
        self.onDone = onDone
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: CGFloat.zero) {
            topBar
            Divider()
            contentArea
                .padding(DesignTokens.Spacing.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            bottomBar
        }
        .frame(minWidth: 880, idealWidth: 1000, minHeight: 560, idealHeight: 680)
        .interactiveDismissDisabled(true)
        .onAppear(perform: initializeAppearance)
        .onDisappear(perform: closeDirtyReporting)
        .onChange(of: draft.hasUnappliedChanges) { hasChanges in
            reportDirtyIfNeeded(hasChanges)
        }
        .task(id: draft.workingText) {
            await updatePreviewText(after: draft.workingText)
        }
        .confirmationDialog(
            "シートの編集内容を破棄しますか？",
            isPresented: $isDiscardConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("破棄", role: .destructive) {
                discardAndCancel()
            }
            Button("継続", role: .cancel) {
                isDiscardConfirmationPresented = false
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Text("拡大して編集")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Spacer()

            Button {
                isPreviewVisible.toggle()
            } label: {
                Image(systemName: "sidebar.right")
            }
            .help(isPreviewVisible ? "プレビューを非表示" : "プレビューを表示")
            .accessibilityLabel(isPreviewVisible ? "プレビューを非表示" : "プレビューを表示")
            .accessibilityIdentifier("expandedEditorPreviewToggle")
        }
        .padding(.horizontal, DesignTokens.Spacing.xl)
        .padding(.vertical, DesignTokens.Spacing.lg)
    }

    @ViewBuilder
    private var contentArea: some View {
        if isPreviewVisible {
            HSplitView {
                editorPane
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                previewPane
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            editorPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var editorPane: some View {
        TextEditor(text: $draft.workingText)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .editorFieldStyle()
            .focused($editorFocused)
            .accessibilityIdentifier("expandedEditorField")
    }

    private var previewPane: some View {
        ContentPreviewView(text: previewText, format: format)
            .padding(DesignTokens.Spacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(DesignTokens.Colors.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .stroke(DesignTokens.Colors.cardBorder)
            )
    }

    private var bottomBar: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Button("キャンセル") {
                requestCancel()
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("expandedEditorCancel")

            Spacer()

            Button("完了") {
                complete()
            }
            .keyboardShortcut(.return, modifiers: [.command])
            .accessibilityIdentifier("expandedEditorDone")
        }
        .padding(.horizontal, DesignTokens.Spacing.xl)
        .padding(.vertical, DesignTokens.Spacing.lg)
    }

    private func initializeAppearance() {
        guard !hasInitializedAppearance else { return }
        hasInitializedAppearance = true
        isPreviewVisible = true
        previewText = draft.workingText
        editorFocused = true
    }

    private func updatePreviewText(after text: String) async {
        do {
            try await Task.sleep(nanoseconds: Self.previewDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                previewText = text
            }
        } catch {
            // 入力が続いて debounce タスクがキャンセルされた場合は何もしない。
        }
    }

    private func requestCancel() {
        guard draft.hasUnappliedChanges else {
            closeDirtyReporting()
            onCancel()
            return
        }

        isDiscardConfirmationPresented = true
    }

    private func discardAndCancel() {
        closeDirtyReporting()
        onCancel()
    }

    private func complete() {
        closeDirtyReporting()
        onDone(draft.commitValue)
    }

    private func reportDirtyIfNeeded(_ hasChanges: Bool) {
        guard hasChanges != lastReportedDirtyState else { return }
        lastReportedDirtyState = hasChanges
        onDirtyChanged(hasChanges)
    }

    private func closeDirtyReporting() {
        lastReportedDirtyState = false
        onDirtyChanged(false)
    }
}
