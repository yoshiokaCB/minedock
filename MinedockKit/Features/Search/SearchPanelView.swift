import SwiftUI

struct SearchPanelState: Equatable {
    let issues: [Issue]
    let isSearching: Bool
    let isReranking: Bool
    let showsEmptyState: Bool
    let errorMessage: String?
    let canLoadMore: Bool
    let executedQueries: [String]
    let notices: [SearchNotice]
    let relevanceByID: [Int: RankedIssue]

    init(
        resultsState: LoadState<Page<Issue>>,
        runPhase: SearchRunPhase,
        executedQueries: [String] = [],
        notices: [SearchNotice] = [],
        relevanceByID: [Int: RankedIssue] = [:]
    ) {
        switch runPhase {
        case .planning, .fetching:
            isSearching = true
        case .idle, .reranking:
            isSearching = resultsState.isLoading
        }
        isReranking = runPhase == .reranking
        self.executedQueries = executedQueries
        self.notices = Self.uniqueNotices(notices)
        self.relevanceByID = relevanceByID

        switch resultsState {
        case .idle:
            issues = []
            showsEmptyState = false
            errorMessage = nil
            canLoadMore = false
        case .loading:
            issues = []
            showsEmptyState = false
            errorMessage = nil
            canLoadMore = false
        case .loaded(let page):
            issues = page.items
            showsEmptyState = page.items.isEmpty
            errorMessage = nil
            canLoadMore = page.hasNextPage
        case .error(let error):
            issues = []
            showsEmptyState = false
            errorMessage = Self.message(for: error)
            canLoadMore = false
        }
    }

    var showsSearchCancelButton: Bool {
        isSearching
    }

    var showsRerankCancelButton: Bool {
        isReranking && !isSearching
    }

    var canRetry: Bool {
        errorMessage != nil && !isSearching
    }

    func relevance(for issueID: Int) -> RankedIssue? {
        relevanceByID[issueID]
    }

    static func placeholder(inputMode: SearchInputMode, isAIEnabled: Bool) -> String {
        if !isAIEnabled || inputMode == .keyword {
            return "キーワードでチケットを検索"
        }
        return "自然な言葉でチケットを検索"
    }

    private static func uniqueNotices(_ notices: [SearchNotice]) -> [SearchNotice] {
        var seen: Set<SearchNotice.Kind> = []
        return notices.filter { seen.insert($0.id).inserted }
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

    init(viewModel: SearchViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        let state = SearchPanelState(
            resultsState: viewModel.resultsState,
            runPhase: viewModel.runPhase,
            executedQueries: viewModel.executedQueries,
            notices: viewModel.notices,
            relevanceByID: viewModel.relevanceByID
        )

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xl) {
            Text("チケット検索")
                .font(DesignTokens.Typography.pageTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                Picker("検索方法", selection: $viewModel.inputMode) {
                    Text("自然文").tag(SearchInputMode.naturalLanguage)
                    Text("キーワード").tag(SearchInputMode.keyword)
                }
                .pickerStyle(.segmented)
                .disabled(!settingsController.isEnabled)
                .accessibilityIdentifier("searchInputModePicker")

                HStack(spacing: DesignTokens.Spacing.md) {
                    TextField(
                        "検索",
                        text: $viewModel.queryText,
                        prompt: Text(SearchPanelState.placeholder(
                            inputMode: viewModel.inputMode,
                            isAIEnabled: settingsController.isEnabled
                        ))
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
                            || state.isSearching
                    )
                    .accessibilityIdentifier("searchRunButton")
                }
            }

            if !state.executedQueries.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        ForEach(state.executedQueries.indices, id: \.self) { index in
                            ChipView(
                                text: state.executedQueries[index],
                                systemImage: "magnifyingglass",
                                tone: .neutral
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("searchExecutedQueries")
            }

            if let criteria = viewModel.criteria {
                SearchCriteriaEditorView(
                    criteria: criteria,
                    displayNames: viewModel.displayNames
                ) { updated in
                    Task { await viewModel.updateCriteria(updated) }
                }
            }

            ForEach(state.notices) { notice in
                MessageRow(notice.message, severity: severity(for: notice.kind))
                    .accessibilityIdentifier("searchNotice-\(noticeIdentifier(for: notice.kind))")
            }

            if !viewModel.unresolvedHints.isEmpty {
                MessageRow(
                    "条件として解決できなかった語句: \(viewModel.unresolvedHints.joined(separator: ", "))",
                    severity: .warning
                )
                .accessibilityIdentifier("searchUnresolvedHints")
            }

            if state.showsSearchCancelButton {
                HStack(spacing: DesignTokens.Spacing.md) {
                    LoadingRow("検索中...")
                    Spacer(minLength: DesignTokens.Spacing.md)
                    Button {
                        viewModel.cancelSearch()
                    } label: {
                        Label("中断", systemImage: "xmark.circle")
                    }
                    .accessibilityIdentifier("searchCancelButton")
                }
            } else if state.showsRerankCancelButton {
                HStack(spacing: DesignTokens.Spacing.md) {
                    LoadingRow("関連度で並べ替え中...")
                    Spacer(minLength: DesignTokens.Spacing.md)
                    Button {
                        viewModel.cancelReranking()
                    } label: {
                        Label("並べ替えを中断", systemImage: "xmark.circle")
                    }
                    .accessibilityIdentifier("searchRerankCancelButton")
                }
            }

            if state.showsEmptyState {
                MessageRow("一致するチケットはありません。条件を調整して再検索できます。", severity: .info)
                    .accessibilityIdentifier("searchNoMatches")
            }

            if let errorMessage = state.errorMessage {
                HStack(spacing: DesignTokens.Spacing.md) {
                    MessageRow(errorMessage, severity: .error)
                        .accessibilityIdentifier("searchErrorMessage")
                    if state.canRetry {
                        Button {
                            submit()
                        } label: {
                            Label("再実行", systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("searchRetryButton")
                    }
                }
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
                                    if let relevance = state.relevance(for: issue.id) {
                                        HStack(
                                            alignment: .firstTextBaseline,
                                            spacing: DesignTokens.Spacing.md
                                        ) {
                                            ChipView(
                                                text: "関連度 \(relevance.score)%",
                                                systemImage: "chart.bar.fill",
                                                tone: .accent
                                            )
                                            .accessibilityIdentifier("searchResultScore-\(issue.id)")
                                            Text(relevance.reason)
                                                .font(DesignTokens.Typography.caption)
                                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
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

    private func severity(for kind: SearchNotice.Kind) -> MessageRow.Severity {
        switch kind {
        case .partialQueryFailure, .candidateTruncated:
            return .warning
        case .interpretationUnavailable, .queryExpansionUnavailable,
             .queryExpansionSkipped, .rerankingUnavailable:
            return .info
        }
    }

    private func noticeIdentifier(for kind: SearchNotice.Kind) -> String {
        switch kind {
        case .interpretationUnavailable:
            return "interpretationUnavailable"
        case .queryExpansionUnavailable:
            return "queryExpansionUnavailable"
        case .queryExpansionSkipped:
            return "queryExpansionSkipped"
        case .partialQueryFailure(let count):
            return "partialQueryFailure-\(count)"
        case .candidateTruncated(let total):
            return "candidateTruncated-\(total)"
        case .rerankingUnavailable:
            return "rerankingUnavailable"
        }
    }
}
