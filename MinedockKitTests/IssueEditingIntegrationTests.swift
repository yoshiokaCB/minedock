import XCTest
@testable import MinedockKit

/// タスク 7.1: 書き込みフローの統合テスト（要件 2.2, 3.5, 5.3）。
///
/// 既存の単体テストはセッション/サービス/クライアントをスタブで分離検証している。
/// 本ファイルは `MockURLProtocol` で駆動する実 `DefaultRedmineService` を
/// `IssueViewModel` に結線し、コメント追加（送信 → PUT → 204 → 再取得 → タブ更新）
/// と旧サーバー互換（ジャーナル更新 404 → 非対応 UI 文言）を経路横断で検証する。
@MainActor
final class IssueEditingIntegrationTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - ファクトリ

    private func makeService() -> DefaultRedmineService {
        let factory = DefaultRedmineAPIClientFactory(session: MockURLProtocol.makeSession())
        return DefaultRedmineService(clientFactory: factory, cache: InMemoryCacheStore())
    }

    private func makeViewModel(service: DefaultRedmineService) -> (IssueViewModel, RecordingContentRenderer) {
        let renderer = RecordingContentRenderer()
        let vm = IssueViewModel(redmineService: service, contentRenderer: renderer)
        vm.activate(context: .stub())
        return (vm, renderer)
    }

    private func issueJSON(journals: [(id: Int, notes: String)]) -> String {
        let journalItems = journals
            .map { #"{"id":\#($0.id),"notes":"\#($0.notes)","created_on":"2026-07-01T10:00:00Z"}"# }
            .joined(separator: ",")
        return #"{"issue":{"id":42,"subject":"Target","description":"Body","journals":[\#(journalItems)]}}"#
    }

    private func requests(method: String, pathContains needle: String) -> [URLRequest] {
        MockURLProtocol.recordedRequests.filter {
            $0.httpMethod == method && $0.url?.path.contains(needle) == true
        }
    }

    // MARK: - コメント追加 E2E（送信 → PUT → 204 → 再取得 → タブ更新）

    func testAddCommentEndToEndUpdatesTabDetailAndRenderedComments() async throws {
        // PUT 前は 1 件、PUT 後の再取得は 2 件のジャーナルを返す。
        nonisolated(unsafe) var didPut = false
        MockURLProtocol.handler = { request in
            if request.httpMethod == "PUT" {
                didPut = true
                return (204, Data())
            }
            let journals: [(Int, String)] = didPut
                ? [(7, "既存コメント"), (8, "追加コメント")]
                : [(7, "既存コメント")]
            return (200, Data(self.issueJSON(journals: journals).utf8))
        }
        let service = makeService()
        let (vm, _) = makeViewModel(service: service)

        await vm.openIssue(42)
        let tab = try XCTUnwrap(vm.openTabs.first)
        XCTAssertEqual(tab.detailState.value?.journals.count, 1)
        let session = try XCTUnwrap(tab.commentCompose, "詳細取得後にコメント追加セッションが常設される")

        session.draft = "追加コメント"
        await session.submit()

        // PUT /issues/{id}.json が notes のみの JSON ボディで送信される（要件 2.2, 5.2）。
        let put = try XCTUnwrap(requests(method: "PUT", pathContains: "/issues/42.json").first)
        let body = try XCTUnwrap(MockURLProtocol.bodyData(of: put))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let issueBody = try XCTUnwrap(object["issue"] as? [String: Any])
        XCTAssertEqual(issueBody["notes"] as? String, "追加コメント")

        // 204 後に詳細を再取得している（キャッシュではなく実 GET が 2 回）。
        XCTAssertEqual(requests(method: "GET", pathContains: "/issues/42.json").count, 2)

        // タブの詳細状態とレンダリング済みコメントが更新後の内容に一致する（要件 5.3）。
        XCTAssertEqual(tab.detailState.value?.journals.map(\.id), [7, 8])
        XCTAssertEqual(tab.renderedComments.map(\.id), ["journal/7", "journal/8"])
        // 送信成功でドラフトはクリアされ、次の入力を受け付ける。
        XCTAssertEqual(session.draft, "")
        XCTAssertEqual(session.saveState, .idle)
    }

    // MARK: - 旧サーバー互換（ジャーナル更新 404 → 非対応 UI 文言）

    func testCommentEditOn404SurfacesUnsupportedMessageForUI() async throws {
        MockURLProtocol.handler = { request in
            if request.httpMethod == "PUT", request.url?.path.contains("/journals/") == true {
                return (404, Data("{}".utf8))
            }
            return (200, Data(self.issueJSON(journals: [(7, "既存コメント")]).utf8))
        }
        let service = makeService()
        let (vm, _) = makeViewModel(service: service)

        await vm.openIssue(42)
        let tab = try XCTUnwrap(vm.openTabs.first)
        vm.beginCommentEdit(tabId: tab.id, journalId: 7)
        let session = try XCTUnwrap(tab.commentEdit)

        session.draft = "修正後コメント"
        await session.save()

        // 404 が notFound のままではなく unsupported へ再マップされる（要件 3.5）。
        let error = try XCTUnwrap(session.saveState.error)
        guard case .unsupported = error else {
            return XCTFail("unsupported を期待: \(error)")
        }
        // UI が表示する文言（EditingErrorText 経由）に到達する。
        XCTAssertEqual(
            EditingErrorText.message(for: error),
            "この Redmine サーバーはコメント編集に対応していません"
        )
        // 失敗時はドラフトが保持され、入力内容は失われない（要件 3.6）。
        XCTAssertEqual(session.draft, "修正後コメント")
        XCTAssertTrue(session.hasUnsavedChanges)
    }

    // MARK: - タスク 7.1: 未保存変更判定とプレビューの非干渉（要件 5.1）

    /// draft 参照・contentFormat 参照・PreviewDisplayState.make 呼び出しからなる
    /// 「プレビュー相当の読み取り操作」。draft を書き換えず、副作用を持たない。
    private func performPreviewEquivalentRead(
        draft: String,
        format: ContentFormat,
        renderer: ContentRenderer
    ) {
        _ = PreviewDisplayState.make(text: draft, format: format, theme: .light, renderer: renderer)
    }

    func testDescriptionEditSessionUnsavedChangesSurviveAcrossPreviewRead() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(self.issueJSON(journals: [(7, "既存コメント")]).utf8))
        }
        let service = makeService()
        let (vm, renderer) = makeViewModel(service: service)

        await vm.openIssue(42)
        let tab = try XCTUnwrap(vm.openTabs.first)
        vm.beginDescriptionEdit(tabId: tab.id)
        let session = try XCTUnwrap(tab.descriptionEdit)

        session.draft = "変更後の説明文"
        XCTAssertTrue(session.hasUnsavedChanges)

        // プレビュー相当の読み取り操作（draft / contentFormat の参照 + レンダリング）を挟む。
        performPreviewEquivalentRead(draft: session.draft, format: session.contentFormat, renderer: renderer)

        // 読み取り操作の前後で draft・未保存判定が変化しない。
        XCTAssertEqual(session.draft, "変更後の説明文")
        XCTAssertTrue(session.hasUnsavedChanges)
    }

    func testCommentComposeSessionUnsavedChangesSurviveAcrossPreviewRead() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(self.issueJSON(journals: [(7, "既存コメント")]).utf8))
        }
        let service = makeService()
        let (vm, renderer) = makeViewModel(service: service)

        await vm.openIssue(42)
        let tab = try XCTUnwrap(vm.openTabs.first)
        let session = try XCTUnwrap(tab.commentCompose, "詳細取得後にコメント追加セッションが常設される")

        session.draft = "下書きコメント"
        XCTAssertTrue(session.hasUnsavedChanges)

        performPreviewEquivalentRead(draft: session.draft, format: session.contentFormat, renderer: renderer)

        XCTAssertEqual(session.draft, "下書きコメント")
        XCTAssertTrue(session.hasUnsavedChanges)
    }

    func testCommentEditSessionUnsavedChangesSurviveAcrossPreviewRead() async throws {
        MockURLProtocol.handler = { _ in
            (200, Data(self.issueJSON(journals: [(7, "既存コメント")]).utf8))
        }
        let service = makeService()
        let (vm, renderer) = makeViewModel(service: service)

        await vm.openIssue(42)
        let tab = try XCTUnwrap(vm.openTabs.first)
        vm.beginCommentEdit(tabId: tab.id, journalId: 7)
        let session = try XCTUnwrap(tab.commentEdit)

        session.draft = "編集後コメント"
        XCTAssertTrue(session.hasUnsavedChanges)

        performPreviewEquivalentRead(draft: session.draft, format: session.contentFormat, renderer: renderer)

        XCTAssertEqual(session.draft, "編集後コメント")
        XCTAssertTrue(session.hasUnsavedChanges)
    }

    func testIssueComposerViewModelUnsavedChangesSurviveAcrossPreviewRead() {
        let service = makeService()
        let renderer = RecordingContentRenderer()
        let project = Project(id: 9, identifier: "alpha", name: "Alpha")
        let viewModel = IssueComposerViewModel(
            project: project,
            context: .stub(),
            service: service
        )

        viewModel.draft.description = "新規チケットの説明文"
        XCTAssertTrue(viewModel.hasUnsavedChanges)

        performPreviewEquivalentRead(
            draft: viewModel.draft.description,
            format: viewModel.contentFormat,
            renderer: renderer
        )

        XCTAssertEqual(viewModel.draft.description, "新規チケットの説明文")
        XCTAssertTrue(viewModel.hasUnsavedChanges)
    }
}
