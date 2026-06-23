import SwiftUI
import MarkdownUI

/// チケット詳細の表示（要件 3.1, 3.2, 3.4）。
///
/// 表示専用。取得・レンダリングは `IssueViewModel`/`IssueTab` に委譲し、
/// 取得状態に応じてローディング/エラー+再試行/本文を切り替える。
struct IssueDetailView: View {
    @ObservedObject var tab: IssueTab
    let viewModel: IssueViewModel

    var body: some View {
        switch tab.detailState {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let issue):
            loaded(issue)
        case .error:
            errorView
        }
    }

    private func loaded(_ issue: Issue) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("#\(issue.id) \(issue.subject)").font(.title2).bold()
                metadata(issue)
                Divider()
                if let body = tab.renderedDescription {
                    RenderedBodyView(renderedBody: body)
                }
                if !tab.renderedComments.isEmpty {
                    Divider()
                    Text("コメント").font(.headline)
                    ForEach(tab.renderedComments) { comment in
                        RenderedBodyView(renderedBody: comment)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    private func metadata(_ issue: Issue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let status = issue.status { field("ステータス", status.name) }
            if let assignee = issue.assignedTo { field("担当者", assignee.name) }
            if let priority = issue.priorityName { field("優先度", priority) }
            if let due = issue.dueDate { field("期日", Self.dateFormatter.string(from: due)) }
        }
        .font(.callout)
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }

    private var errorView: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
            Text("チケットの読み込みに失敗しました").foregroundStyle(.secondary)
            Button("再試行") {
                Task { await viewModel.retry(tabId: tab.id) }
            }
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
