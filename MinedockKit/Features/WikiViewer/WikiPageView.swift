import SwiftUI
import MarkdownUI

/// Wiki ページの表示（要件 4.1-4.4）。
///
/// 表示専用。取得・レンダリング・リンク解決は `WikiViewModel` に委譲し、
/// 取得状態に応じてローディング/エラー+再読み込み/本文を切り替える。
struct WikiPageView: View {
    @ObservedObject var viewModel: WikiViewModel

    var body: some View {
        switch viewModel.state {
        case .idle:
            Text("チケットまたは Wiki ページを選択してください")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let rendered):
            loaded(rendered)
        case .error:
            errorView
        }
    }

    private func loaded(_ rendered: RenderedWikiPage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(rendered.page.title).font(.title2).bold()
                metadata(rendered.page)
                Divider()
                body(rendered.renderedBody)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    @ViewBuilder
    private func body(_ renderedBody: RenderedBody) -> some View {
        switch renderedBody.content {
        case .markdown(let text):
            // MarkdownUI で本格描画（見出し/箇条書き/コード等。テーマは環境追従）。
            Markdown(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .attributed(let attributed):
            Text(attributed)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .html(let html):
            // Wiki 内リンクのクリックを ViewModel へ転送し、対象ページへ遷移する（要件 4.2）。
            TextileWebView(html: html) { navigation in
                viewModel.navigate(to: navigation)
            }
            .frame(minHeight: 120)
        }
    }

    private func metadata(_ page: WikiPage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let author = page.author { field("更新者", author) }
            if let updatedOn = page.updatedOn {
                field("最終更新", Self.dateFormatter.string(from: updatedOn))
            }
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
            Text("Wiki ページの読み込みに失敗しました").foregroundStyle(.secondary)
            Button("再読み込み") {
                Task { await viewModel.reload() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
