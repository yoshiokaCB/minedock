import XCTest
@testable import MinedockKit

/// タスク 5.1 / 5.2: サーバー登録・接続テスト・永続化・切替・削除フローの検証。
///
/// すべてのテストはインメモリ／一時ディレクトリの差し替えダブルを注入し、副作用を分離する。
@MainActor
final class ServerViewModelTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ServerViewModelTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - ファクトリ

    private func makeStore() throws -> ServerStore {
        try FileServerStore(directory: directory)
    }

    private func makeViewModel(
        redmineService: RedmineService = StubRedmineService(),
        keychainService: KeychainService = InMemoryKeychainService(),
        serverStore: ServerStore,
        cacheStore: CacheStore = SpyCacheStore()
    ) -> ServerViewModel {
        ServerViewModel(
            redmineService: redmineService,
            keychainService: keychainService,
            serverStore: serverStore,
            cacheStore: cacheStore
        )
    }

    private func makeDraft(
        name: String = "Alpha",
        urlString: String = "https://redmine.example.com",
        apiKey: String = "secret-key",
        format: ContentFormat = .markdown
    ) -> ServerDraft {
        ServerDraft(name: name, urlString: urlString, apiKey: apiKey, contentFormat: format)
    }

    // MARK: - 5.1 保存成功

    func testSaveSuccessPersistsServerAndAPIKey() async throws {
        let keychain = InMemoryKeychainService()
        let store = try makeStore()
        let service = StubRedmineService()
        service.testConnectionResult = .success(RedmineUser(id: 1, displayName: "T"))
        let vm = makeViewModel(redmineService: service, keychainService: keychain, serverStore: store)

        await vm.save(draft: makeDraft(format: .textile))

        // 接続テストが保存前に走っている。
        XCTAssertEqual(service.testConnectionCallCount, 1)
        // ServerStore に記法込みで登録される。
        let servers = try store.servers()
        XCTAssertEqual(servers.count, 1)
        XCTAssertEqual(servers.first?.name, "Alpha")
        XCTAssertEqual(servers.first?.contentFormat, .textile)
        // Keychain に API キーが保存される。
        let serverId = try XCTUnwrap(servers.first?.id)
        XCTAssertEqual(try keychain.apiKey(for: serverId), "secret-key")
        // エラーは無い。
        XCTAssertNil(vm.saveState.error)
        XCTAssertNil(vm.warning)
    }

    // MARK: - 5.1 保存失敗（接続テスト失敗）

    func testSaveFailsWhenConnectionTestFailsAndNothingPersisted() async throws {
        let keychain = InMemoryKeychainService()
        let store = try makeStore()
        let service = StubRedmineService()
        service.testConnectionResult = .failure(.unauthorized)
        let vm = makeViewModel(redmineService: service, keychainService: keychain, serverStore: store)

        await vm.save(draft: makeDraft())

        // 何も永続化されない。
        XCTAssertTrue(try store.servers().isEmpty)
        // エラーが LoadState に集約される。
        XCTAssertEqual(vm.saveState.error, .unauthorized)
    }

    func testRetrySaveSucceedsAfterTransientFailure() async throws {
        let store = try makeStore()
        let service = StubRedmineService()
        service.testConnectionResult = .failure(.network("timeout"))
        let vm = makeViewModel(redmineService: service, serverStore: store)

        await vm.save(draft: makeDraft())
        XCTAssertNotNil(vm.saveState.error)

        // 再試行手段（同じ入力で再保存）が成功する。
        service.testConnectionResult = .success(RedmineUser(id: 1, displayName: "T"))
        await vm.retrySave()

        XCTAssertNil(vm.saveState.error)
        XCTAssertEqual(try store.servers().count, 1)
    }

    // MARK: - 5.1 Keychain 保存失敗 → ロールバック

    func testKeychainStoreFailureRollsBackPersistedServer() async throws {
        let store = try makeStore()
        let keychain = FailingStoreKeychainService(shouldFailStore: true)
        let service = StubRedmineService()
        service.testConnectionResult = .success(RedmineUser(id: 1, displayName: "T"))
        let vm = makeViewModel(redmineService: service, keychainService: keychain, serverStore: store)

        await vm.save(draft: makeDraft())

        // 部分状態を残さない: ServerStore は空のままロールバックされる。
        XCTAssertTrue(try store.servers().isEmpty)
        // エラーが surface される。
        if case .keychain = vm.saveState.error {} else {
            XCTFail("Keychain エラーが surface されること: \(String(describing: vm.saveState.error))")
        }
    }

    // MARK: - 5.1 非 HTTPS 警告

    func testNonHTTPSURLSurfacesWarning() async throws {
        let store = try makeStore()
        let vm = makeViewModel(serverStore: store)

        await vm.save(draft: makeDraft(urlString: "http://redmine.example.com"))

        XCTAssertNotNil(vm.warning)
        // 警告はブロッカーではなく、保存自体は成功する。
        XCTAssertEqual(try store.servers().count, 1)
    }

    // MARK: - 5.2 一覧表示

    func testLoadServersExposesRegisteredServers() async throws {
        let store = try makeStore()
        let vm = makeViewModel(serverStore: store)
        await vm.save(draft: makeDraft(name: "One"))
        await vm.save(draft: makeDraft(name: "Two", urlString: "https://two.example.com"))

        XCTAssertEqual(vm.servers.count, 2)
    }

    // MARK: - 5.2 切替 → アクティブコンテキスト構築

    func testSelectServerBuildsActiveContextWithKeychainAPIKey() async throws {
        let keychain = InMemoryKeychainService()
        let store = try makeStore()
        let vm = makeViewModel(keychainService: keychain, serverStore: store)
        await vm.save(draft: makeDraft(name: "Ctx", apiKey: "ctx-key", format: .textile))
        let serverId = try XCTUnwrap(try store.servers().first?.id)

        await vm.selectServer(serverId)

        let ctx = try XCTUnwrap(vm.activeContext)
        XCTAssertEqual(ctx.serverId, serverId)
        XCTAssertEqual(ctx.apiKey, "ctx-key")
        XCTAssertEqual(ctx.contentFormat, .textile)
        XCTAssertEqual(store.activeServerId(), serverId)
    }

    // MARK: - 5.2 削除カスケード

    func testDeleteServerCascadesStoreKeychainAndCache() async throws {
        let keychain = InMemoryKeychainService()
        let cache = SpyCacheStore()
        let store = try makeStore()
        let vm = makeViewModel(keychainService: keychain, serverStore: store, cacheStore: cache)
        await vm.save(draft: makeDraft(name: "ToDelete", apiKey: "del-key"))
        let serverId = try XCTUnwrap(try store.servers().first?.id)

        await vm.deleteServer(serverId)

        // ServerStore から削除。
        XCTAssertTrue(try store.servers().isEmpty)
        // Keychain から削除。
        XCTAssertNil(try keychain.apiKey(for: serverId))
        // 当該 serverId のキャッシュが失効。
        let invalidated = await cache.invalidatedServerIds
        XCTAssertTrue(invalidated.contains(serverId))
        // VM の published 一覧も反映。
        XCTAssertTrue(vm.servers.isEmpty)
    }

    func testDeletingActiveServerClearsActiveContext() async throws {
        let store = try makeStore()
        let vm = makeViewModel(serverStore: store)
        await vm.save(draft: makeDraft(name: "Active"))
        let serverId = try XCTUnwrap(try store.servers().first?.id)
        await vm.selectServer(serverId)
        XCTAssertNotNil(vm.activeContext)

        await vm.deleteServer(serverId)

        XCTAssertNil(vm.activeContext)
    }
}
