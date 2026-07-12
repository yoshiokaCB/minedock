import XCTest
@testable import MinedockKit

/// タスク 7.1-7.3: チケット詳細表示/本文レンダリング・タブ・サーバーサイドフィルタの検証
/// （要件 3.1-3.5）。
///
/// すべて注入したスタブ `RedmineService` と記録用 `ContentRenderer` で副作用を分離する。
@MainActor
final class IssueViewModelTests: XCTestCase {

    private func makeViewModel(
        service: StubIssueRedmineService = StubIssueRedmineService(),
        renderer: RecordingContentRenderer = RecordingContentRenderer(),
        aiService: AIService = SessionAIServiceMock(),
        issueViewHistory: IssueViewHistoryStore = InMemoryIssueViewHistoryStore(),
        theme: AppTheme = .light,
        context: RedmineServerContext = .stub(),
        now: @escaping () -> Date = Date.init
    ) -> IssueViewModel {
        let vm = IssueViewModel(
            redmineService: service,
            contentRenderer: renderer,
            aiService: aiService,
            issueViewHistory: issueViewHistory,
            theme: theme,
            now: now
        )
        vm.activate(context: context)
        return vm
    }

    private func issue(_ id: Int) -> Issue {
        Issue(
            id: id,
            subject: "Subject \(id)",
            description: "Body \(id)",
            status: IssueStatus(id: 1, name: "New"),
            assignedTo: User(id: 5, name: "Alice"),
            priorityName: "Normal",
            dueDate: Date(timeIntervalSince1970: 0),
            journals: [
                Journal(id: 100, author: User(id: 5, name: "Alice"), notes: "Comment A", createdOn: nil),
                Journal(id: 101, author: nil, notes: "Comment B", createdOn: nil)
            ]
        )
    }

    // MARK: - 3.1 / 3.2 詳細取得と本文レンダリング

    func testOpenIssueLoadsDetailAndRendersBody() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[42] = .success(issue(42))
        let renderer = RecordingContentRenderer()
        let vm = makeViewModel(
            service: service,
            renderer: renderer,
            theme: .dark,
            context: .stub(contentFormat: .markdown)
        )

        await vm.openIssue(42)

        let tab = vm.activeTab
        XCTAssertEqual(tab?.detailState.value?.id, 42)
        XCTAssertEqual(tab?.detailState.value?.subject, "Subject 42")
        XCTAssertEqual(tab?.detailState.value?.status?.name, "New")
        XCTAssertEqual(tab?.detailState.value?.assignedTo?.name, "Alice")
        XCTAssertEqual(tab?.detailState.value?.priorityName, "Normal")

        // 説明 + コメント 2 件が、サーバーの記法種別 + テーマで描画される。
        XCTAssertEqual(renderer.calls.count, 3)
        XCTAssertEqual(renderer.calls.first, .init(raw: "Body 42", format: .markdown, theme: .dark))
        XCTAssertTrue(renderer.calls.allSatisfy { $0.format == .markdown && $0.theme == .dark })
        XCTAssertNotNil(tab?.renderedDescription)
        XCTAssertEqual(tab?.renderedComments.count, 2)
    }

    func testOpenIssueStashesPreviousViewedAtBeforeRecordingNewView() async throws {
        let serverId = ServerID()
        let context = RedmineServerContext.stub(serverId: serverId)
        let previousViewedAt = Date(timeIntervalSince1970: 100)
        let recordedViewedAt = Date(timeIntervalSince1970: 200)
        let history = InMemoryIssueViewHistoryStore()
        history.markViewed(serverId: serverId, issueId: 42, at: previousViewedAt)
        let service = StubIssueRedmineService()
        service.issueDetailResults[42] = .success(issue(42))
        let vm = makeViewModel(
            service: service,
            issueViewHistory: history,
            context: context,
            now: { recordedViewedAt }
        )

        await vm.openIssue(42)

        let tab = try XCTUnwrap(vm.activeTab)
        XCTAssertEqual(tab.previousViewedAt, previousViewedAt)
        XCTAssertEqual(
            tab.summarySession?.selectedRange,
            .sinceLastViewed(previousViewedAt)
        )
        XCTAssertEqual(
            history.lastViewedAt(serverId: serverId, issueId: 42),
            recordedViewedAt
        )
    }

    func testRetryUsesFirstRecordedViewTimeAsNextPreviousViewedAt() async throws {
        let serverId = ServerID()
        let context = RedmineServerContext.stub(serverId: serverId)
        let firstViewedAt = Date(timeIntervalSince1970: 300)
        let secondViewedAt = Date(timeIntervalSince1970: 400)
        var nowValues = [firstViewedAt, secondViewedAt]
        let history = InMemoryIssueViewHistoryStore()
        let service = StubIssueRedmineService()
        service.issueDetailResults[42] = .success(issue(42))
        let vm = makeViewModel(
            service: service,
            issueViewHistory: history,
            context: context,
            now: { nowValues.removeFirst() }
        )

        await vm.openIssue(42)
        let tab = try XCTUnwrap(vm.activeTab)
        XCTAssertNil(tab.previousViewedAt)
        XCTAssertEqual(tab.summarySession?.selectedRange, .sinceLastViewed(nil))
        XCTAssertEqual(history.lastViewedAt(serverId: serverId, issueId: 42), firstViewedAt)

        await vm.retry(tabId: 42)

        XCTAssertEqual(tab.previousViewedAt, firstViewedAt)
        XCTAssertEqual(tab.summarySession?.selectedRange, .sinceLastViewed(firstViewedAt))
        XCTAssertEqual(history.lastViewedAt(serverId: serverId, issueId: 42), secondViewedAt)
        XCTAssertEqual(service.loadIssueDetailIds, [42, 42])
    }

    func testOpenIssueUsesServerContentFormatTextile() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(issue(1))
        let renderer = RecordingContentRenderer()
        let vm = makeViewModel(
            service: service,
            renderer: renderer,
            context: .stub(contentFormat: .textile)
        )

        await vm.openIssue(1)

        XCTAssertTrue(renderer.calls.allSatisfy { $0.format == .textile })
        if case .html = vm.activeTab?.renderedDescription?.content {} else {
            XCTFail("textile は html 描画になるべき")
        }
    }

    // MARK: - 3.4 取得失敗 → エラー + 再試行

    func testOpenIssueFailureSetsErrorState() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[7] = .failure(.network("timeout"))
        let vm = makeViewModel(service: service)

        await vm.openIssue(7)

        XCTAssertEqual(vm.activeTab?.detailState.error, .network("timeout"))
        XCTAssertNil(vm.activeTab?.renderedDescription)
    }

    func testRetryReloadsDetailAfterFailure() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[7] = .failure(.network("timeout"))
        let vm = makeViewModel(service: service)
        await vm.openIssue(7)

        // 再試行で成功するよう結果を差し替える。
        service.issueDetailResults[7] = .success(issue(7))
        await vm.retry(tabId: 7)

        XCTAssertEqual(vm.activeTab?.detailState.value?.id, 7)
        XCTAssertEqual(service.loadIssueDetailIds, [7, 7])
    }

    // MARK: - 3.3 タブ管理

    func testOpenIssueAddsTabAndActivates() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(issue(1))
        service.issueDetailResults[2] = .success(issue(2))
        let vm = makeViewModel(service: service)

        await vm.openIssue(1)
        await vm.openIssue(2)

        XCTAssertEqual(vm.openTabs.map(\.id), [1, 2])
        XCTAssertEqual(vm.activeTabId, 2)
    }

    func testOpenSameIssueTwiceDoesNotDuplicate() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(issue(1))
        service.issueDetailResults[2] = .success(issue(2))
        let vm = makeViewModel(service: service)

        await vm.openIssue(1)
        await vm.openIssue(2)
        await vm.openIssue(1)

        // 既存タブを再利用し重複しない。アクティブは再オープンしたタブへ移る。
        XCTAssertEqual(vm.openTabs.map(\.id), [1, 2])
        XCTAssertEqual(vm.activeTabId, 1)
        // 詳細取得は重複オープンで再実行されない。
        XCTAssertEqual(service.loadIssueDetailIds, [1, 2])
    }

    func testCloseTabRemovesAndMovesActive() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(issue(1))
        service.issueDetailResults[2] = .success(issue(2))
        service.issueDetailResults[3] = .success(issue(3))
        let vm = makeViewModel(service: service)
        await vm.openIssue(1)
        await vm.openIssue(2)
        await vm.openIssue(3)

        // アクティブ(3)を閉じると隣接タブへ移る。
        vm.closeTab(3)
        XCTAssertEqual(vm.openTabs.map(\.id), [1, 2])
        XCTAssertEqual(vm.activeTabId, 2)

        // 全て閉じるとアクティブ無し。
        vm.closeTab(2)
        vm.closeTab(1)
        XCTAssertTrue(vm.openTabs.isEmpty)
        XCTAssertNil(vm.activeTabId)
    }

    // MARK: - 5.3 テーマ変更で再描画

    func testUpdateThemeRerendersOpenTabs() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(issue(1))
        let renderer = RecordingContentRenderer()
        let vm = makeViewModel(service: service, renderer: renderer, theme: .light)
        await vm.openIssue(1)
        let baseline = renderer.calls.count

        vm.updateTheme(.dark)

        // 説明 + コメント 2 件が dark で再描画される。
        XCTAssertEqual(renderer.calls.count, baseline + 3)
        XCTAssertTrue(renderer.calls.suffix(3).allSatisfy { $0.theme == .dark })
    }

    // MARK: - Issue editing integration

    func testOpenIssueCreatesCommentComposeSession() async {
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(issue(1))
        let vm = makeViewModel(service: service)

        await vm.openIssue(1)

        XCTAssertNotNil(vm.activeTab?.commentCompose)
        XCTAssertFalse(vm.hasUnsavedChanges)
    }

    func testDescriptionEditSaveUpdatesDetailAndClearsSession() async {
        let original = issue(1)
        let updated = Issue(
            id: 1,
            subject: original.subject,
            description: "Updated body",
            status: original.status,
            assignedTo: original.assignedTo,
            priorityName: original.priorityName,
            dueDate: original.dueDate,
            journals: original.journals
        )
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(original)
        service.updateIssueDescriptionResults = [.success(updated)]
        let vm = makeViewModel(service: service)
        await vm.openIssue(1)

        vm.beginDescriptionEdit(tabId: 1)
        vm.activeTab?.descriptionEdit?.draft = "Updated body"
        await vm.activeTab?.descriptionEdit?.save()

        XCTAssertEqual(service.updateIssueDescriptionArguments.first?.description, "Updated body")
        XCTAssertEqual(vm.activeTab?.detailState.value?.description, "Updated body")
        XCTAssertNil(vm.activeTab?.descriptionEdit)
    }

    func testCommentEditSaveUpdatesDetailAndClearsSession() async {
        let original = issue(1)
        let updated = Issue(
            id: 1,
            subject: original.subject,
            description: original.description,
            status: original.status,
            assignedTo: original.assignedTo,
            priorityName: original.priorityName,
            dueDate: original.dueDate,
            journals: [
                Journal(id: 100, author: nil, notes: "Fixed comment", createdOn: nil),
                Journal(id: 101, author: nil, notes: "Comment B", createdOn: nil)
            ]
        )
        let service = StubIssueRedmineService()
        service.issueDetailResults[1] = .success(original)
        service.updateCommentResults = [.success(updated)]
        let vm = makeViewModel(service: service)
        await vm.openIssue(1)

        vm.beginCommentEdit(tabId: 1, journalId: 100)
        vm.activeTab?.commentEdit?.draft = "Fixed comment"
        await vm.activeTab?.commentEdit?.save()

        XCTAssertEqual(service.updateCommentArguments.first?.notes, "Fixed comment")
        XCTAssertEqual(vm.activeTab?.detailState.value?.journals.first?.notes, "Fixed comment")
        XCTAssertNil(vm.activeTab?.commentEdit)
    }

    // MARK: - 3.5 サーバーサイドフィルタ

    func testApplyFilterBuildsFilterAndReplacesList() async {
        let service = StubIssueRedmineService()
        service.issuePages = [
            .success(Page(items: [issue(10), issue(11)], offset: 0, limit: 25, totalCount: 2))
        ]
        let vm = makeViewModel(service: service)

        let filter = IssueFilter(statusId: 2, assignedToId: 5, priorityId: 4, projectId: 9)
        await vm.applyFilter(filter)

        // サーバーへ渡されたフィルタが選択内容と一致する。
        XCTAssertEqual(service.loadIssuesArguments.count, 1)
        XCTAssertEqual(service.loadIssuesArguments.first?.filter, filter)
        XCTAssertEqual(service.loadIssuesArguments.first?.page.offset, 0)
        XCTAssertEqual(vm.filter, filter)
        // 絞り込み結果が一覧を置き換える。
        XCTAssertEqual(vm.listState.value?.items.map(\.id), [10, 11])
    }

    func testApplyFilterFailureSetsErrorState() async {
        let service = StubIssueRedmineService()
        service.issuePages = [.failure(.validation("bad filter"))]
        let vm = makeViewModel(service: service)

        await vm.applyFilter(IssueFilter(statusId: 99))

        XCTAssertEqual(vm.listState.error, .validation("bad filter"))
    }

    func testLoadFilterMetadataExposesOptions() async {
        let service = StubIssueRedmineService()
        service.filterMetadataResult = .success(
            IssueFilterMetadata(
                statuses: [IssueStatus(id: 1, name: "New")],
                assignees: [User(id: 5, name: "Alice")],
                priorities: ["Low", "Normal", "High"]
            )
        )
        let vm = makeViewModel(service: service)

        await vm.loadFilterMetadata(projectId: "proj")

        XCTAssertEqual(service.loadFilterMetadataProjectIds, ["proj"])
        XCTAssertEqual(vm.filterMetadataState.value?.statuses.map(\.name), ["New"])
        XCTAssertEqual(vm.filterMetadataState.value?.priorities, ["Low", "Normal", "High"])
    }

    // MARK: - 6.1 ページネーション

    func testLoadNextPageAppendsToList() async {
        let service = StubIssueRedmineService()
        service.issuePages = [
            .success(Page(items: [issue(1), issue(2)], offset: 0, limit: 2, totalCount: 4)),
            .success(Page(items: [issue(3), issue(4)], offset: 2, limit: 2, totalCount: 4))
        ]
        let vm = makeViewModel(service: service)
        await vm.reloadList()

        await vm.loadNextPageIfNeeded(current: issue(2))

        XCTAssertEqual(service.loadIssuesArguments.count, 2)
        XCTAssertEqual(service.loadIssuesArguments.last?.page.offset, 2)
        XCTAssertEqual(vm.listState.value?.items.map(\.id), [1, 2, 3, 4])
    }
}
