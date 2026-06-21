import XCTest
@testable import MinedockKit

/// タスク 10.2: 連携フローの統合テスト（要件 1.2, 1.3, 1.5, 6.2）。
///
/// 既存の単体テストはコンポーネントごとにスタブで分離検証している。本ファイルは
/// `MockURLProtocol` で駆動する実 `DefaultRedmineService` を `ServerViewModel` /
/// `ProjectTreeViewModel` 経由でエンドツーエンドに結線し、コンポーネント横断の
/// フロー（登録→永続化／切替→キャッシュ分離／取得のヒット・ミス）を検証する。
@MainActor
final class IntegrationFlowTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        MockURLProtocol.reset()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("IntegrationFlowTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        MockURLProtocol.reset()
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - ファクトリ

    /// 実 `DefaultRedmineService`（API + キャッシュ統合）を MockURLProtocol で駆動する。
    private func makeService(cache: CacheStore = InMemoryCacheStore()) -> DefaultRedmineService {
        let factory = DefaultRedmineAPIClientFactory(session: MockURLProtocol.makeSession())
        return DefaultRedmineService(clientFactory: factory, cache: cache)
    }

    private func makeServerViewModel(
        service: DefaultRedmineService,
        keychain: KeychainService,
        store: ServerStore,
        cache: CacheStore = SpyCacheStore()
    ) -> ServerViewModel {
        ServerViewModel(
            redmineService: service,
            keychainService: keychain,
            serverStore: store,
            cacheStore: cache
        )
    }

    private func draft(
        name: String = "Alpha",
        urlString: String = "https://redmine.example.com",
        apiKey: String = "secret-key"
    ) -> ServerDraft {
        ServerDraft(name: name, urlString: urlString, apiKey: apiKey, contentFormat: .markdown)
    }

    private func requestCount(pathContains needle: String) -> Int {
        MockURLProtocol.recordedRequests.filter {
            $0.url?.path.contains(needle) == true
        }.count
    }

    // MARK: - 登録フロー（接続テスト成功 → Keychain + ServerStore 永続化）

    func testServerRegisterFlowPersistsAcrossKeychainAndStore() async throws {
        // 接続テスト（current user）は成功を返す。
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"user":{"id":1,"login":"alice","firstname":"Alice"}}"#.utf8))
        }
        let keychain = InMemoryKeychainService()
        let store = try FileServerStore(directory: directory)
        let vm = makeServerViewModel(service: makeService(), keychain: keychain, store: store)

        await vm.save(draft: draft(apiKey: "live-key"))

        // 接続テストが実ネットワーク経路（MockURLProtocol）を通っている。
        XCTAssertEqual(requestCount(pathContains: "/users/current.json"), 1)
        // ServerStore へ永続化される。
        let servers = try store.servers()
        XCTAssertEqual(servers.count, 1)
        let serverId = try XCTUnwrap(servers.first?.id)
        // API キーが Keychain に永続化される。
        XCTAssertEqual(try keychain.apiKey(for: serverId), "live-key")
        XCTAssertNil(vm.saveState.error)
    }

    // MARK: - 登録フロー（接続テスト失敗 → ロールバック）

    func testServerRegisterFlowRollsBackOnConnectionFailure() async throws {
        // 接続テストが 401 を返す → 永続化されない。
        MockURLProtocol.handler = { _ in (401, Data("{}".utf8)) }
        let keychain = InMemoryKeychainService()
        let store = try FileServerStore(directory: directory)
        let vm = makeServerViewModel(service: makeService(), keychain: keychain, store: store)

        await vm.save(draft: draft())

        // 何も永続化されない（ServerStore / Keychain ともに空）。
        XCTAssertTrue(try store.servers().isEmpty)
        XCTAssertEqual(vm.saveState.error, .unauthorized)
    }

    // MARK: - サーバー切替 → ツリー/コンテンツのキャッシュ分離（要件 1.3, 6.2）

    /// 2 つのサーバーを実サービス経由で順に活性化し、サーバー B が
    /// サーバー A のキャッシュを参照しない（serverId で分離される）ことを検証する。
    func testServerSwitchSeparatesCachePerServer() async throws {
        // どちらのサーバーも同一プロジェクト JSON を返すが、リクエスト回数で分離を確認する。
        MockURLProtocol.handler = { _ in
            (200, Data(#"{"projects":[{"id":1,"identifier":"a","name":"A"}],"total_count":1,"offset":0,"limit":100}"#.utf8))
        }
        let service = makeService()
        let serverA = RedmineServerContext.stub(serverId: ServerID())
        let serverB = RedmineServerContext.stub(serverId: ServerID())

        // サーバー A: ミス → API。再取得はキャッシュヒットで API を呼ばない。
        _ = await service.loadProjects(serverA)
        _ = await service.loadProjects(serverA)
        XCTAssertEqual(requestCount(pathContains: "/projects.json"), 1, "A の 2 回目はキャッシュヒット")

        // サーバー B へ切替: A のキャッシュは破棄され、B は自分のキャッシュを持たないため API を叩く。
        _ = await service.loadProjects(serverB)
        XCTAssertEqual(requestCount(pathContains: "/projects.json"), 2, "B は A のキャッシュを共有しない")

        // 再び A: 切替で A のキャッシュは破棄済みのため再取得が発生する。
        _ = await service.loadProjects(serverA)
        XCTAssertEqual(requestCount(pathContains: "/projects.json"), 3, "切替後の A は再取得")
    }

    /// ProjectTreeViewModel を実サービスに結線し、別サーバー活性化で
    /// ツリーが再構築され（旧サーバーのノードを引き継がない）ることを検証する。
    func testTreeRebuildsContentOnServerSwitchThroughRealService() async throws {
        MockURLProtocol.handler = { request in
            // baseURL のホストでサーバーを区別し、別内容を返す。
            if request.url?.host == "b.example.com" {
                return (200, Data(#"{"projects":[{"id":99,"identifier":"b","name":"Server B Proj"}],"total_count":1,"offset":0,"limit":100}"#.utf8))
            }
            return (200, Data(#"{"projects":[{"id":1,"identifier":"a","name":"Server A Proj"}],"total_count":1,"offset":0,"limit":100}"#.utf8))
        }
        let service = makeService()
        let tree = ProjectTreeViewModel(redmineService: service)

        let ctxA = RedmineServerContext.stub(
            serverId: ServerID(),
            baseURL: URL(string: "https://a.example.com")!
        )
        await tree.activate(context: ctxA)
        XCTAssertEqual(tree.rootNodes.map(\.project.name), ["Server A Proj"])

        let ctxB = RedmineServerContext.stub(
            serverId: ServerID(),
            baseURL: URL(string: "https://b.example.com")!
        )
        await tree.activate(context: ctxB)
        XCTAssertEqual(tree.rootNodes.map(\.project.name), ["Server B Proj"], "切替でツリーが再構築されるべき")
    }

    // MARK: - チケット取得 キャッシュ ヒット/ミス（end-to-end）

    /// ProjectTreeViewModel.expand → 実サービス → MockURLProtocol の経路で
    /// チケットを取得し、二度目の展開が API を再呼び出ししない（キャッシュヒット）ことを検証する。
    func testIssueFetchCacheHitMissThroughTreeAndService() async throws {
        MockURLProtocol.handler = { request in
            if request.url?.path.contains("/projects.json") == true {
                return (200, Data(#"{"projects":[{"id":7,"identifier":"p7","name":"Proj"}],"total_count":1,"offset":0,"limit":100}"#.utf8))
            }
            if request.url?.path.contains("/issues.json") == true {
                return (200, Data(#"{"issues":[{"id":10,"subject":"Ticket"}],"total_count":1,"offset":0,"limit":25}"#.utf8))
            }
            // wiki index 等。
            return (200, Data(#"{"wiki_pages":[]}"#.utf8))
        }
        let service = makeService()
        // ツリーと後続の直接呼び出しで同一 serverId を共有し、コンテキスト切替による
        // キャッシュ破棄が起きないようにする（キャッシュは serverId 単位）。
        let ctx = RedmineServerContext.stub(serverId: ServerID())
        let tree = ProjectTreeViewModel(redmineService: service)
        await tree.activate(context: ctx)

        // 1 回目の展開: チケットをミス → API 取得。
        await tree.expand(projectId: 7)
        XCTAssertEqual(tree.node(projectId: 7)?.issuesState.value?.items.map(\.id), [10])
        XCTAssertEqual(requestCount(pathContains: "/issues.json"), 1)

        // ツリーの expand と同一の filter/page（serverId も同一）で再度サービスへ問い合わせる
        // → キャッシュヒットで API は増えない。
        _ = await service.loadIssues(
            ctx,
            filter: IssueFilter(projectId: 7),
            page: PageRequest(offset: 0, limit: PageRequest.defaultLimit)
        )
        XCTAssertEqual(requestCount(pathContains: "/issues.json"), 1, "同一クエリ 2 回目はキャッシュヒット")
    }
}
