import AppKit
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
    @EnvironmentObject private var aiSettingsController: AISettingsController
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var pendingDiscardSheetAlertID: UUID?
    @FocusState private var focusedPane: ShellPane?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 480)
        } detail: {
            content
        }
        .frame(minWidth: 800, minHeight: 500)
        .accessibilityIdentifier("AppShell")
        .focusedSceneValue(\.appCoordinator, coordinator)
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
        .onChange(of: coordinator.pendingDiscard?.id) { _ in
            presentPendingDiscardSheetAlertIfNeeded()
        }
        .sheet(isPresented: composerPresentedBinding) {
            if let composer = coordinator.composer {
                IssueComposerView(viewModel: composer)
            }
        }
        .sheet(isPresented: searchPresentedBinding) {
            if let searchViewModel = coordinator.searchViewModel {
                SearchPanelView(viewModel: searchViewModel)
            }
        }
        .sheet(isPresented: projectSummaryPresentedBinding) {
            if let projectSummarySession = coordinator.projectSummarySession {
                ProjectSummaryPanel(session: projectSummarySession)
            }
        }
        .confirmationDialog(
            "未保存の変更があります",
            isPresented: pendingDiscardPresentedBinding,
            presenting: coordinator.pendingDiscard
        ) { _ in
            Button("破棄", role: .destructive) {
                coordinator.confirmPendingDiscard()
            }
            Button("キャンセル", role: .cancel) {
                coordinator.cancelPendingDiscard()
            }
        } message: { pending in
            Text(pending.message)
        }
    }

    // MARK: - 左ペイン

    private var sidebar: some View {
        VStack(spacing: CGFloat.zero) {
            ProjectTreePanelView(
                panel: coordinator.treePanelViewModel,
                treeViewModel: coordinator.treeViewModel,
                fileService: coordinator.localFileService,
                onOpenIssue: { id in
                    Task { await coordinator.openIssue(id) }
                },
                onOpenWiki: { projectIdentifier, title in
                    Task { await coordinator.openWiki(projectIdentifier: projectIdentifier, title: title) }
                },
                onSelectProject: { project in
                    coordinator.selectProject(project)
                },
                onCreateIssue: { project in
                    coordinator.presentIssueComposer(project: project)
                }
            )
            Divider()
            ServerSidebarView(
                viewModel: coordinator.serverViewModel,
                onSelectServer: { id in
                    Task { await coordinator.selectServer(id) }
                }
            )
            .frame(maxHeight: 220)
        }
        .accessibilityIdentifier("Sidebar")
        .focused($focusedPane, equals: .sidebar)
    }

    // MARK: - 中央ペイン

    private var content: some View {
        // 中央ペインはネストした ViewModel（issue/wiki）の変更で切り替わる必要があるため、
        // それらを直接 @ObservedObject する専用ビューへ委譲する（コーディネータ経由だと監視されない）。
        CenterContentView(
            issueViewModel: coordinator.issueViewModel,
            wikiViewModel: coordinator.wikiViewModel,
            onRequestCloseTab: { id in
                coordinator.requestCloseTab(id)
            },
            onCancelDescriptionEdit: { tabId in
                coordinator.requestCancelDescriptionEdit(tabId: tabId)
            },
            onCancelCommentEdit: { tabId in
                coordinator.requestCancelCommentEdit(tabId: tabId)
            }
        )
        .focused($focusedPane, equals: .content)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await coordinator.reloadActive() }
                } label: {
                    Label("更新", systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("toolbarReload")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    coordinator.presentSearch()
                } label: {
                    Label("チケット検索", systemImage: "magnifyingglass")
                }
                .disabled(coordinator.serverViewModel.activeContext == nil)
                .accessibilityIdentifier("toolbarSearch")
            }

            if coordinator.selectedProject != nil && aiSettingsController.isEnabled {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        coordinator.presentProjectSummaryForSelectedProject()
                    } label: {
                        Label("プロジェクトサマリー", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("toolbarProjectSummary")
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    coordinator.presentIssueComposerForSelectedProject()
                } label: {
                    Label("新規チケット作成", systemImage: "square.and.pencil")
                }
                .disabled(!coordinator.canCreateIssueFromToolbar)
                .accessibilityIdentifier("toolbarNewIssue")
            }
        }
    }

    private var composerPresentedBinding: Binding<Bool> {
        Binding(
            get: { coordinator.composer != nil },
            set: { isPresented in
                if !isPresented {
                    coordinator.requestDismissComposer()
                }
            }
        )
    }

    private var searchPresentedBinding: Binding<Bool> {
        Binding(
            get: { coordinator.searchViewModel != nil },
            set: { isPresented in
                if !isPresented {
                    coordinator.dismissSearch()
                }
            }
        )
    }

    private var projectSummaryPresentedBinding: Binding<Bool> {
        Binding(
            get: { coordinator.projectSummarySession != nil },
            set: { isPresented in
                if !isPresented {
                    coordinator.dismissProjectSummary()
                }
            }
        )
    }

    private var pendingDiscardPresentedBinding: Binding<Bool> {
        Binding(
            get: {
                coordinator.pendingDiscard != nil
                    && pendingDiscardSheetAlertID == nil
                    && Self.currentKeySheetWindow() == nil
            },
            set: { isPresented in
                if !isPresented {
                    coordinator.cancelPendingDiscard()
                }
            }
        )
    }

    private func presentPendingDiscardSheetAlertIfNeeded() {
        guard let pending = coordinator.pendingDiscard else {
            pendingDiscardSheetAlertID = nil
            return
        }
        guard pendingDiscardSheetAlertID != pending.id else { return }
        guard let sheetWindow = Self.currentKeySheetWindow() else { return }

        pendingDiscardSheetAlertID = pending.id

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = pending.message
        alert.addButton(withTitle: "破棄")
        alert.addButton(withTitle: "キャンセル")
        alert.buttons.first?.hasDestructiveAction = true
        alert.buttons.first?.keyEquivalent = "\r"
        alert.buttons.dropFirst().first?.keyEquivalent = "\u{1b}"

        alert.beginSheetModal(for: sheetWindow) { response in
            guard coordinator.pendingDiscard?.id == pending.id else {
                pendingDiscardSheetAlertID = nil
                return
            }

            if response == .alertFirstButtonReturn {
                coordinator.confirmPendingDiscard()
            } else {
                coordinator.cancelPendingDiscard()
            }
            pendingDiscardSheetAlertID = nil
        }
    }

    private static func currentKeySheetWindow() -> NSWindow? {
        guard let keyWindow = NSApp.keyWindow, keyWindow.isSheet else { return nil }
        return keyWindow
    }
}

/// 中央ペイン。開いているチケットタブがあればそれを、無ければ Wiki を表示する。
///
/// `issueViewModel.openTabs` / `wikiViewModel.state` の変更に追従するため両 ViewModel を
/// 直接観測する（親が `AppCoordinator` のみを観測すると入れ子の変更が伝播しない）。
private struct CenterContentView: View {
    @ObservedObject var issueViewModel: IssueViewModel
    @ObservedObject var wikiViewModel: WikiViewModel
    let onRequestCloseTab: (IssueTab.ID) -> Void
    let onCancelDescriptionEdit: (IssueTab.ID) -> Void
    let onCancelCommentEdit: (IssueTab.ID) -> Void

    var body: some View {
        VStack(spacing: CGFloat.zero) {
            if !issueViewModel.openTabs.isEmpty {
                IssueTabBarView(
                    viewModel: issueViewModel,
                    onRequestCloseTab: onRequestCloseTab
                )
                Divider()
                if let tab = issueViewModel.activeTab {
                    IssueDetailView(
                        tab: tab,
                        viewModel: issueViewModel,
                        onCancelDescriptionEdit: onCancelDescriptionEdit,
                        onCancelCommentEdit: onCancelCommentEdit
                    )
                } else {
                    placeholder
                }
            } else {
                WikiPageView(viewModel: wikiViewModel)
            }
        }
    }

    private var placeholder: some View {
        Text("項目を選択してください")
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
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
