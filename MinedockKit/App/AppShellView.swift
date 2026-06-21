import SwiftUI

/// 中央ペインのフォーカス対象（キーボードショートカット用）。
enum ShellPane: Hashable {
    case sidebar
    case content
}

/// アプリの 2 ペインシェル（要件 5.1, 5.2, 5.5, 6.3, 6.4）。
///
/// 左ペイン: プロジェクトツリーパネル + サーバーサイドバー。中央ペイン: チケットタブ/Wiki。
/// `NavigationSplitView`（HIG ネイティブ）でリサイズ可能な 2 ペインを構成する。
/// シェルは即時表示し、重いプロジェクト取得はサーバー選択を起点に非同期実行する。
struct AppShellView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focusedPane: ShellPane?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 480)
        } detail: {
            content
        }
        .frame(minWidth: 800, minHeight: 500)
        .accessibilityIdentifier("AppShell")
        .focusedValue(\.appCoordinator, coordinator)
        .onAppear { coordinator.applyTheme(AppTheme(colorScheme)) }
        .onChange(of: colorScheme) { newValue in
            // テーマ追従: 開いている全タブ/ページを同一トリガで再描画する（要件 5.3）。
            coordinator.applyTheme(AppTheme(newValue))
        }
        .onChange(of: coordinator.requestedFocus) { requested in
            // ショートカット由来のフォーカス要求を `@FocusState` へ反映する（要件 5.4）。
            guard let requested else { return }
            focusedPane = requested
            coordinator.requestedFocus = nil
        }
    }

    // MARK: - 左ペイン

    private var sidebar: some View {
        VStack(spacing: 0) {
            ProjectTreePanelView(
                panel: coordinator.treePanelViewModel,
                treeViewModel: coordinator.treeViewModel,
                fileService: coordinator.localFileService
            )
            Divider()
            ServerSidebarView(viewModel: coordinator.serverViewModel)
                .frame(maxHeight: 220)
        }
        .accessibilityIdentifier("Sidebar")
        .focused($focusedPane, equals: .sidebar)
    }

    // MARK: - 中央ペイン

    @ViewBuilder
    private var content: some View {
        VStack(spacing: 0) {
            if !coordinator.issueViewModel.openTabs.isEmpty {
                IssueTabBarView(viewModel: coordinator.issueViewModel)
                Divider()
                if let tab = coordinator.issueViewModel.activeTab {
                    IssueDetailView(tab: tab, viewModel: coordinator.issueViewModel)
                } else {
                    placeholder
                }
            } else {
                WikiPageView(viewModel: coordinator.wikiViewModel)
            }
        }
        .focused($focusedPane, equals: .content)
    }

    private var placeholder: some View {
        Text("項目を選択してください")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - テーマ橋渡し

extension AppTheme {
    /// SwiftUI の `ColorScheme` を本文描画用の `AppTheme` へ写像する。
    init(_ colorScheme: ColorScheme) {
        self = (colorScheme == .dark) ? .dark : .light
    }
}

// MARK: - フォーカス連携（ショートカット用）

/// メニューコマンドからアクティブな `AppCoordinator` を参照するための FocusedValue。
struct AppCoordinatorFocusedKey: FocusedValueKey {
    typealias Value = AppCoordinator
}

extension FocusedValues {
    var appCoordinator: AppCoordinator? {
        get { self[AppCoordinatorFocusedKey.self] }
        set { self[AppCoordinatorFocusedKey.self] = newValue }
    }
}
