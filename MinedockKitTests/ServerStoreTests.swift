import XCTest
@testable import MinedockKit

/// タスク 2.2: サーバー定義の永続化基盤の検証。
///
/// 各テストは一時ディレクトリを保存先として注入し、副作用を分離する。
final class ServerStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ServerStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func makeStore() throws -> ServerStore {
        try FileServerStore(directory: directory)
    }

    private func makeServer(name: String = "Server", format: ContentFormat = .markdown) -> RedmineServer {
        RedmineServer(
            name: name,
            baseURL: URL(string: "https://redmine.example.com")!,
            contentFormat: format
        )
    }

    func testEmptyStoreHasNoServers() throws {
        let store = try makeStore()

        XCTAssertTrue(try store.servers().isEmpty)
        XCTAssertNil(store.activeServerId())
    }

    func testUpsertAddsServer() throws {
        let store = try makeStore()
        let server = makeServer(name: "Alpha")

        try store.upsert(server)

        XCTAssertEqual(try store.servers(), [server])
    }

    func testUpsertUpdatesExistingServer() throws {
        let store = try makeStore()
        var server = makeServer(name: "Alpha")
        try store.upsert(server)

        server.name = "Renamed"
        server.contentFormat = .textile
        try store.upsert(server)

        let servers = try store.servers()
        XCTAssertEqual(servers.count, 1)
        XCTAssertEqual(servers.first?.name, "Renamed")
        XCTAssertEqual(servers.first?.contentFormat, .textile)
    }

    func testRemoveDeletesServer() throws {
        let store = try makeStore()
        let server = makeServer()
        try store.upsert(server)

        try store.remove(server.id)

        XCTAssertTrue(try store.servers().isEmpty)
    }

    func testSetActiveAndRead() throws {
        let store = try makeStore()
        let server = makeServer()
        try store.upsert(server)

        try store.setActive(server.id)

        XCTAssertEqual(store.activeServerId(), server.id)
    }

    func testRemovingActiveServerClearsActiveSelection() throws {
        let store = try makeStore()
        let server = makeServer()
        try store.upsert(server)
        try store.setActive(server.id)

        try store.remove(server.id)

        XCTAssertNil(store.activeServerId())
    }

    func testStatePersistsAcrossFreshInstance() throws {
        let server = makeServer(name: "Persisted", format: .textile)
        do {
            let store = try makeStore()
            try store.upsert(server)
            try store.setActive(server.id)
        }

        let reopened = try makeStore()
        XCTAssertEqual(try reopened.servers(), [server])
        XCTAssertEqual(reopened.activeServerId(), server.id)
    }

    func testPersistedJSONDoesNotContainAPIKey() throws {
        let store = try makeStore()
        let server = makeServer(name: "NoSecret")
        try store.upsert(server)

        // ディレクトリ内のいかなるファイルにも API キー痕跡がないことを確認する。
        let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in contents {
            let raw = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(raw.lowercased().contains("apikey"))
            XCTAssertFalse(raw.lowercased().contains("api_key"))
        }
    }
}
