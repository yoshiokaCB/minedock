import XCTest
@testable import MinedockKit

/// タスク 6.1: プロジェクトツリー表示と遅延取得の検証（要件 2.1, 2.2, 2.5, 6.1）。
///
/// すべて注入したスタブ `RedmineService` で副作用を分離し、ツリー構築・遅延展開・
/// ローディング状態・エラー・ページネーションを検証する。
@MainActor
final class ProjectTreeViewModelTests: XCTestCase {

    private func makeViewModel(
        service: ConfigurableRedmineService = ConfigurableRedmineService()
    ) -> ProjectTreeViewModel {
        ProjectTreeViewModel(redmineService: service)
    }

    private func project(_ id: Int, name: String, parentId: Int? = nil) -> Project {
        Project(id: id, identifier: "p\(id)", name: name, parentId: parentId)
    }

    private func issue(_ id: Int) -> Issue {
        Issue(id: id, subject: "Issue \(id)", description: "")
    }

    // MARK: - 2.1 サーバー切替でプロジェクト取得 → ツリー構築

    func testActivateLoadsProjectsAndBuildsTreeWithNesting() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([
            project(1, name: "Root A"),
            project(2, name: "Child A1", parentId: 1),
            project(3, name: "Root B"),
            project(4, name: "Child A2", parentId: 1)
        ])
        let vm = makeViewModel(service: service)

        await vm.activate(context: .stub())

        XCTAssertEqual(service.loadProjectsCallCount, 1)
        // ルートは 2 件（Root A / Root B）。
        let roots = vm.rootNodes
        XCTAssertEqual(roots.map(\.project.id), [1, 3])
        // Root A の子は 2 件、順序は取得順を保持。
        let rootA = roots.first { $0.project.id == 1 }
        XCTAssertEqual(rootA?.children.map(\.project.id), [2, 4])
        // 子ノードは更にネストしてぶら下がる。
        XCTAssertTrue(roots.first { $0.project.id == 3 }?.children.isEmpty ?? false)
    }

    func testActivateReportsLoadedState() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(1, name: "A")])
        let vm = makeViewModel(service: service)

        await vm.activate(context: .stub())

        XCTAssertNotNil(vm.projectsState.value)
        XCTAssertNil(vm.projectsState.error)
    }

    // MARK: - 2.5 取得失敗 → error 状態

    func testActivateFailureSetsErrorState() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .failure(.unauthorized)
        let vm = makeViewModel(service: service)

        await vm.activate(context: .stub())

        XCTAssertEqual(vm.projectsState.error, .unauthorized)
        XCTAssertTrue(vm.rootNodes.isEmpty)
    }

    // MARK: - 2.2 プロジェクト展開で チケット + Wiki を遅延取得

    func testExpandProjectFetchesIssuesAndWiki() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(7, name: "Proj")])
        service.issuePages = [
            .success(Page(items: [issue(10), issue(11)], offset: 0, limit: 25, totalCount: 2))
        ]
        service.wikiIndexResult = .success([WikiPageSummary(title: "Home")])
        let vm = makeViewModel(service: service)
        await vm.activate(context: .stub())

        await vm.expand(projectId: 7)

        // チケットと Wiki が遅延取得される。
        XCTAssertEqual(service.loadIssuesArguments.count, 1)
        XCTAssertEqual(service.loadIssuesArguments.first?.filter.projectId, 7)
        XCTAssertEqual(service.loadWikiIndexProjectIds, ["p7"])
        // 取得結果がノードへ格納される。
        let node = vm.node(projectId: 7)
        XCTAssertEqual(node?.issuesState.value?.items.map(\.id), [10, 11])
        XCTAssertEqual(node?.wikiState.value?.map(\.title), ["Home"])
        XCTAssertTrue(node?.isExpanded ?? false)
    }

    func testExpandProjectErrorSetsNodeErrorState() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(7, name: "Proj")])
        service.issuePages = [.failure(.network("timeout"))]
        let vm = makeViewModel(service: service)
        await vm.activate(context: .stub())

        await vm.expand(projectId: 7)

        XCTAssertEqual(vm.node(projectId: 7)?.issuesState.error, .network("timeout"))
    }

    func testExpandTwiceDoesNotRefetch() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(7, name: "Proj")])
        service.issuePages = [
            .success(Page(items: [issue(10)], offset: 0, limit: 25, totalCount: 1))
        ]
        let vm = makeViewModel(service: service)
        await vm.activate(context: .stub())

        await vm.expand(projectId: 7)
        await vm.expand(projectId: 7)

        // 2 回目の展開では再取得しない（キャッシュ済み内容を維持）。
        XCTAssertEqual(service.loadIssuesArguments.count, 1)
    }

    // MARK: - 6.1 ページネーション（仮想スクロール）

    func testLoadNextPageAdvancesOffsetAndAppends() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(7, name: "Proj")])
        service.issuePages = [
            .success(Page(items: [issue(1), issue(2)], offset: 0, limit: 2, totalCount: 4)),
            .success(Page(items: [issue(3), issue(4)], offset: 2, limit: 2, totalCount: 4))
        ]
        let vm = makeViewModel(service: service)
        await vm.activate(context: .stub())
        await vm.expand(projectId: 7)

        // 末尾近くのアイテム到達で次ページを取得する。
        await vm.loadNextPageIfNeeded(projectId: 7, current: issue(2))

        XCTAssertEqual(service.loadIssuesArguments.count, 2)
        // 2 ページ目のオフセットが前進している。
        XCTAssertEqual(service.loadIssuesArguments.last?.page.offset, 2)
        // 取得済みリストへ追記される。
        XCTAssertEqual(vm.node(projectId: 7)?.issuesState.value?.items.map(\.id), [1, 2, 3, 4])
    }

    func testLoadNextPageNoopWhenNoMorePages() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(7, name: "Proj")])
        service.issuePages = [
            .success(Page(items: [issue(1)], offset: 0, limit: 25, totalCount: 1))
        ]
        let vm = makeViewModel(service: service)
        await vm.activate(context: .stub())
        await vm.expand(projectId: 7)

        await vm.loadNextPageIfNeeded(projectId: 7, current: issue(1))

        // 次ページが無い場合は追加取得しない。
        XCTAssertEqual(service.loadIssuesArguments.count, 1)
    }

    // MARK: - 1.3 サーバー切替で再構築

    func testActivateDifferentServerRebuildsTree() async {
        let service = ConfigurableRedmineService()
        service.projectsResult = .success([project(1, name: "A")])
        let vm = makeViewModel(service: service)
        await vm.activate(context: .stub(serverId: ServerID()))

        service.projectsResult = .success([project(99, name: "Other")])
        await vm.activate(context: .stub(serverId: ServerID()))

        XCTAssertEqual(vm.rootNodes.map(\.project.id), [99])
        XCTAssertEqual(service.loadProjectsCallCount, 2)
    }
}
