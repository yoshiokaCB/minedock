import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 2.2: Bedrock 認証情報ストアのインメモリ実装検証。
///
/// 実 Keychain は実行環境依存のため、ラウンドトリップはインメモリ実装で検証する。
final class AICredentialStoreTests: XCTestCase {

    private func makeStore() -> AICredentialStore {
        InMemoryAICredentialStore()
    }

    private func makeCredential(sessionToken: String? = "session-token") -> BedrockCredential {
        BedrockCredential(
            accessKeyId: "AKIAEXAMPLEACCESS",
            secretAccessKey: "very-secret-access-key",
            sessionToken: sessionToken
        )
    }

    func testStoreThenFetchThenDeleteReturnsNil() throws {
        let store = makeStore()
        let credential = makeCredential()

        try store.store(credential)

        XCTAssertEqual(try store.credential(), credential)

        try store.delete()

        XCTAssertNil(try store.credential())
    }

    func testFetchReturnsNilWhenAbsent() throws {
        let store = makeStore()

        XCTAssertNil(try store.credential())
    }

    func testDeleteAbsentCredentialDoesNotThrow() throws {
        let store = makeStore()

        XCTAssertNoThrow(try store.delete())
    }
}
