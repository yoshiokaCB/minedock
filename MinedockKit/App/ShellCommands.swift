import SwiftUI

/// アプリのキーボードショートカット（要件 5.4）。
///
/// ペイン間のフォーカス移動とよく使う操作（タブを閉じる / 再読み込み）をメニューコマンドとして提供する。
/// 操作対象は `FocusedValues.appCoordinator`（最前面ウィンドウの `AppShellView` が公開）。
/// アプリ scene の `.commands` に取り付けて使用する。
public struct ShellCommands: Commands {
    @FocusedValue(\.appCoordinator) private var coordinator
    @FocusedValue(\.editorPreviewToggle) private var editorPreviewToggle
    @FocusedValue(\.editorExpand) private var editorExpand

    public init() {}

    public var body: some Commands {
        CommandMenu("表示") {
            Button("左ペインへフォーカス") {
                coordinator?.focusSidebar()
            }
            .keyboardShortcut("[", modifiers: [.command])

            Button("中央ペインへフォーカス") {
                coordinator?.focusContent()
            }
            .keyboardShortcut("]", modifiers: [.command])

            Divider()

            Button("タブを閉じる") {
                coordinator?.closeActiveTab()
            }
            .keyboardShortcut("w", modifiers: [.command])
            .disabled(coordinator?.issueViewModel.activeTab == nil)

            Button("再読み込み") {
                guard let coordinator else { return }
                Task { await coordinator.reloadActive() }
            }
            .keyboardShortcut("r", modifiers: [.command])

            Button("チケット検索") {
                coordinator?.presentSearch()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(coordinator?.serverViewModel.activeContext == nil)

            Button("編集 / プレビューを切り替え") {
                editorPreviewToggle?.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(editorPreviewToggle == nil)

            Button("拡大して編集") {
                editorExpand?.expand()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(editorExpand == nil)
        }
    }
}
