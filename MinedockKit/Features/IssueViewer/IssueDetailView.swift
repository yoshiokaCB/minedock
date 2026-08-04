import SwiftUI
import MarkdownUI

/// チケット詳細の表示（要件 3.1, 3.2, 3.4）。
///
/// 表示専用。取得・レンダリングは `IssueViewModel`/`IssueTab` に委譲し、
/// 取得状態に応じてローディング/エラー+再試行/本文を切り替える。
struct IssueDetailView: View {
    @ObservedObject var tab: IssueTab
    let viewModel: IssueViewModel
    var onCancelDescriptionEdit: ((IssueTab.ID) -> Void)?
    var onCancelCommentEdit: ((IssueTab.ID) -> Void)?

    var body: some View {
        switch tab.detailState {
        case .idle, .loading:
            ProgressView()
                .tint(DesignTokens.Colors.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let issue):
            loaded(issue)
        case .error:
            errorView
        }
    }

    private func loaded(_ issue: Issue) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xl) {
                Text("#\(issue.id) \(issue.subject)")
                    .font(DesignTokens.Typography.pageTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)

                metadataChips(issue)

                if let session = tab.summarySession {
                    AISummaryPanel(session: session, previousViewedAt: tab.previousViewedAt)
                }

                if let session = tab.relatedIssuesSession {
                    RelatedIssuesPanel(session: session)
                }

                descriptionCard

                if !issue.journals.isEmpty {
                    commentsSection(issue.journals)
                }

                if let session = tab.commentCompose {
                    commentComposeCard(session)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DesignTokens.Spacing.xl)
        }
    }

    private var descriptionCard: some View {
        Card {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                HStack(spacing: DesignTokens.Spacing.md) {
                    Text("説明")
                        .font(DesignTokens.Typography.sectionHeader)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Spacer(minLength: DesignTokens.Spacing.md)
                    if tab.descriptionEdit == nil {
                        Button("編集") {
                            viewModel.beginDescriptionEdit(tabId: tab.id)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DesignTokens.Colors.accent)
                        .accessibilityIdentifier("editDescription")
                    }
                }

                if let session = tab.descriptionEdit {
                    DescriptionEditorView(session: session) {
                        if let onCancelDescriptionEdit {
                            onCancelDescriptionEdit(tab.id)
                        } else {
                            viewModel.cancelDescriptionEdit(tabId: tab.id)
                        }
                    }
                } else if let body = tab.renderedDescription {
                    RenderedBodyView(renderedBody: body)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func commentsSection(_ journals: [Journal]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            Text("コメント")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            ForEach(journals) { journal in
                commentView(journal)
            }
        }
    }

    @ViewBuilder
    private func commentView(_ journal: Journal) -> some View {
        Card {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                HStack(spacing: DesignTokens.Spacing.md) {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        if let author = journal.author {
                            Text(author.name)
                        }
                        if let createdOn = journal.createdOn {
                            Text(Self.dateFormatter.string(from: createdOn))
                        }
                    }
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)

                    Spacer(minLength: DesignTokens.Spacing.md)

                    if tab.commentEdit?.journalId != journal.id {
                        Button("編集") {
                            viewModel.beginCommentEdit(tabId: tab.id, journalId: journal.id)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DesignTokens.Colors.accent)
                        .accessibilityIdentifier("editComment-\(journal.id)")
                    }
                }

                if let session = tab.commentEdit, session.journalId == journal.id {
                    CommentEditView(session: session) {
                        if let onCancelCommentEdit {
                            onCancelCommentEdit(tab.id)
                        } else {
                            viewModel.cancelCommentEdit(tabId: tab.id)
                        }
                    }
                } else if let rendered = renderedComment(for: journal) {
                    RenderedBodyView(renderedBody: rendered)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func renderedComment(for journal: Journal) -> RenderedBody? {
        tab.renderedComments.first { $0.id == "journal/\(journal.id)" }
    }

    private func commentComposeCard(_ session: CommentComposeSession) -> some View {
        Card {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                Text("コメントを追加")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                CommentComposeView(session: session)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func metadataChips(_ issue: Issue) -> some View {
        if hasMetadata(issue) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                if let status = issue.status {
                    StatusChip(status: status)
                }
                if let priority = issue.priorityName {
                    PriorityChip(name: priority)
                }
                if let assignee = issue.assignedTo {
                    ChipView(text: assignee.name, systemImage: "person", tone: .neutral)
                }
                if let due = issue.dueDate {
                    ChipView(
                        text: Self.dateFormatter.string(from: due),
                        systemImage: "calendar",
                        tone: .neutral
                    )
                }
            }
        }
    }

    private func hasMetadata(_ issue: Issue) -> Bool {
        issue.status != nil || issue.priorityName != nil || issue.assignedTo != nil || issue.dueDate != nil
    }

    private var errorView: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            Image(systemName: "exclamationmark.triangle")
                .font(DesignTokens.Typography.pageTitle)
                .foregroundStyle(DesignTokens.Colors.warning)
            Text("チケットの読み込みに失敗しました")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Button("再試行") {
                Task { await viewModel.retry(tabId: tab.id) }
            }
            .foregroundStyle(DesignTokens.Colors.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter
    }()
}

/// レンダリング結果（`.markdown`/`.attributed`/`.html`）に応じた本文 1 ブロックの描画。
struct RenderedBodyView: View {
    let renderedBody: RenderedBody

    @ViewBuilder
    var body: some View {
        switch renderedBody.content {
        case .markdown(let text):
            // MarkdownUI で見出し/箇条書き/コード/引用/表などを本格描画（テーマは環境追従）。
            Markdown(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .attributed(let attributed):
            Text(attributed)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .html(let html):
            TextileWebView(html: html)
                .frame(minHeight: 120)
        }
    }
}
