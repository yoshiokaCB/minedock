import SwiftUI

struct SearchPanelState: Equatable {
    let issues: [Issue]
    let isProcessing: Bool
    let showsEmptyState: Bool
    let errorMessage: String?
    let canLoadMore: Bool

    init(resultsState: LoadState<Page<Issue>>, interpretationPhase: AIResponsePhase) {
        let isInterpreting: Bool
        if case .streaming = interpretationPhase {
            isInterpreting = true
        } else {
            isInterpreting = false
        }

        switch resultsState {
        case .idle:
            issues = []
            isProcessing = isInterpreting
            showsEmptyState = false
            errorMessage = nil
            canLoadMore = false
        case .loading:
            issues = []
            isProcessing = true
            showsEmptyState = false
            errorMessage = nil
            canLoadMore = false
        case .loaded(let page):
            issues = page.items
            isProcessing = isInterpreting
            showsEmptyState = page.items.isEmpty
            errorMessage = nil
            canLoadMore = page.hasNextPage
        case .error(let error):
            issues = []
            isProcessing = isInterpreting
            showsEmptyState = false
            errorMessage = Self.message(for: error)
            canLoadMore = false
        }
    }

    static func placeholder(isAIEnabled: Bool) -> String {
        isAIEnabled
            ? "自然な言葉でチケットを検索"
            : "キーワードでチケットを検索"
    }

    private static func message(for error: AppError) -> String {
        switch error {
        case .unauthorized: return "Redmine の認証に失敗しました。"
        case .notFound: return "検索 API が見つかりません。"
        case .server(let code): return "Redmine サーバーでエラーが発生しました（\(code)）。"
        case .validation(let detail), .unsupported(let detail), .network(let detail),
             .decoding(let detail), .keychain(let detail), .unknown(let detail): return detail
        }
    }
}

/// 自然文検索と通常キーワード検索を同じ導線で扱う検索シート本体。
struct SearchPanelView: View {
    @EnvironmentObject private var settingsController: AISettingsController
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var interpretationSession: SearchInterpretationSession

    init(viewModel: SearchViewModel) {
        self.viewModel = viewModel
        _interpretationSession = ObservedObject(wrappedValue: viewModel.interpretationSession)
    }

    var body: some View {
        let state = SearchPanelState(
            resultsState: viewModel.resultsState,
            interpretationPhase: interpretationSession.phase
        )

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xl) {
            Text("チケット検索")
                .font(DesignTokens.Typography.pageTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            HStack(spacing: DesignTokens.Spacing.md) {
                TextField(
                    "検索",
                    text: $viewModel.queryText,
                    prompt: Text(SearchPanelState.placeholder(isAIEnabled: settingsController.isEnabled))
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit { submit() }
                .accessibilityIdentifier("searchQueryField")

                Button {
                    submit()
                } label: {
                    Label("検索", systemImage: "magnifyingglass")
                }
                .disabled(
                    viewModel.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || state.isProcessing
                )
                .accessibilityIdentifier("searchRunButton")
            }

            if let criteria = viewModel.criteria {
                SearchCriteriaEditorView(
                    criteria: criteria,
                    displayNames: viewModel.displayNames
                ) { updated in
                    Task { await viewModel.updateCriteria(updated) }
                }
            }

            if let notice = viewModel.interpretationNotice {
                MessageRow(notice, severity: .info)
                    .accessibilityIdentifier("searchFallbackNotice")
            }

            if !viewModel.unresolvedHints.isEmpty {
                MessageRow(
                    "条件として解決できなかった語句: \(viewModel.unresolvedHints.joined(separator: ", "))",
                    severity: .warning
                )
                .accessibilityIdentifier("searchUnresolvedHints")
            }

            if state.isProcessing {
                HStack(spacing: DesignTokens.Spacing.md) {
                    LoadingRow("検索中...")
                    Spacer(minLength: DesignTokens.Spacing.md)
                    Button {
                        viewModel.cancelInterpretation()
                    } label: {
                        Label("中断", systemImage: "xmark.circle")
                    }
                    .accessibilityIdentifier("searchCancelButton")
                }
            }

            if state.showsEmptyState {
                MessageRow("一致するチケットはありません。条件を調整して再検索できます。", severity: .info)
                    .accessibilityIdentifier("searchNoMatches")
            }

            if let errorMessage = state.errorMessage {
                MessageRow(errorMessage, severity: .error)
                    .accessibilityIdentifier("searchErrorMessage")
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                    ForEach(state.issues) { issue in
                        Button {
                            viewModel.selectResult(issue.id)
                        } label: {
                            Card {
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                                    Text("#\(issue.id) \(issue.subject)")
                                        .font(DesignTokens.Typography.body.weight(.semibold))
                                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                                    if let status = issue.status {
                                        StatusChip(status: status)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("searchResult-\(issue.id)")
                    }

                    if state.canLoadMore {
                        Button("さらに読み込む") {
                            Task { await viewModel.loadNextPage() }
                        }
                        .accessibilityIdentifier("searchLoadMoreButton")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(DesignTokens.Spacing.xl)
        .frame(
            minWidth: DesignTokens.Spacing.xxl * 26,
            minHeight: DesignTokens.Spacing.xxl * 22
        )
    }

    private func submit() {
        Task { await viewModel.submit() }
    }
}
