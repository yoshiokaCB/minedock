import XCTest
@testable import MinedockKit

/// タスク 2.1: API キーの Keychain 保存基盤の検証。
///
/// ヘッドレスなテスト/サンドボックス環境では実 Keychain が利用できないため、
/// ラウンドトリップはインメモリ実装（`InMemoryKeychainService`）に対して検証する。
/// 実装（`SystemKeychainService`）はコンパイル可能であることのみを担保する。
final class KeychainServiceTests: XCTestCase {

    private func makeService() -> KeychainService {
        InMemoryKeychainService()
    }

    func testStoreThenFetchRoundTrip() throws {
        let service = makeService()
        let serverId = ServerID()

        try service.storeAPIKey("secret-key", for: serverId)

        XCTAssertEqual(try service.apiKey(for: serverId), "secret-key")
    }

    func testFetchReturnsNilWhenAbsent() throws {
        let service = makeService()

        XCTAssertNil(try service.apiKey(for: ServerID()))
    }

    func testDeleteRemovesValue() throws {
        let service = makeService()
        let serverId = ServerID()
        try service.storeAPIKey("secret-key", for: serverId)

        try service.deleteAPIKey(for: serverId)

        XCTAssertNil(try service.apiKey(for: serverId))
    }

    func testDeleteAbsentKeyDoesNotThrow() throws {
        let service = makeService()

        XCTAssertNoThrow(try service.deleteAPIKey(for: ServerID()))
    }

    func testStoreUpsertsExistingValue() throws {
        let service = makeService()
        let serverId = ServerID()

        try service.storeAPIKey("old-key", for: serverId)
        try service.storeAPIKey("new-key", for: serverId)

        XCTAssertEqual(try service.apiKey(for: serverId), "new-key")
    }

    func testKeysAreIsolatedPerServer() throws {
        let service = makeService()
        let serverA = ServerID()
        let serverB = ServerID()

        try service.storeAPIKey("key-a", for: serverA)
        try service.storeAPIKey("key-b", for: serverB)

        XCTAssertEqual(try service.apiKey(for: serverA), "key-a")
        XCTAssertEqual(try service.apiKey(for: serverB), "key-b")
    }
}
