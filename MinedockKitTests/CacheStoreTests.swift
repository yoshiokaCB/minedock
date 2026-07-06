import XCTest
@testable import MinedockKit

/// タスク 2.3: セッションキャッシュ基盤の検証。
///
/// TTL 失効は実時間 sleep を避け、注入可能な now プロバイダを進めて検証する。
final class CacheStoreTests: XCTestCase {

    /// テストが時刻を制御できる可変クロック。
    private final class MutableClock {
        var now: Date
        init(_ start: Date) { self.now = start }
    }

    private func makeStore(clock: MutableClock) -> InMemoryCacheStore {
        InMemoryCacheStore(now: { clock.now })
    }

    private func makeKey(serverId: ServerID = ServerID(), name: String) -> CacheKey {
        CacheKey(serverId: serverId, identifier: name)
    }

    func testStoreThenValueHit() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let key = makeKey(name: "projects")

        await store.store(["a", "b"], key: key, ttl: 300)
        let value = await store.value([String].self, key: key)

        XCTAssertEqual(value, ["a", "b"])
    }

    func testMissReturnsNil() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)

        let value = await store.value([String].self, key: makeKey(name: "absent"))

        XCTAssertNil(value)
    }

    func testValueExpiresAfterTTL() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let key = makeKey(name: "projects")
        await store.store([1, 2, 3], key: key, ttl: 300)

        clock.now = clock.now.addingTimeInterval(301)
        let value = await store.value([Int].self, key: key)

        XCTAssertNil(value)
    }

    func testValueAliveBeforeTTL() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let key = makeKey(name: "projects")
        await store.store([1, 2, 3], key: key, ttl: 300)

        clock.now = clock.now.addingTimeInterval(299)
        let value = await store.value([Int].self, key: key)

        XCTAssertEqual(value, [1, 2, 3])
    }

    func testInvalidateRemovesKey() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let key = makeKey(name: "projects")
        await store.store(["x"], key: key, ttl: 300)

        await store.invalidate(key: key)

        let value = await store.value([String].self, key: key)
        XCTAssertNil(value)
    }

    func testInvalidateAllRemovesOnlyMatchingServer() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let serverA = ServerID()
        let serverB = ServerID()
        let keyA = makeKey(serverId: serverA, name: "projects")
        let keyB = makeKey(serverId: serverB, name: "projects")
        await store.store(["a"], key: keyA, ttl: 300)
        await store.store(["b"], key: keyB, ttl: 300)

        await store.invalidateAll(serverId: serverA)

        let valueA = await store.value([String].self, key: keyA)
        let valueB = await store.value([String].self, key: keyB)
        XCTAssertNil(valueA)
        XCTAssertEqual(valueB, ["b"])
    }

    func testInvalidatePrefixRemovesOnlyMatchingIdentifiersForServer() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let serverA = ServerID()
        let serverB = ServerID()
        let issueListA = makeKey(serverId: serverA, name: "issues?s=&a=&p=&pj=1&o=0&l=25")
        let anotherIssueListA = makeKey(serverId: serverA, name: "issues?s=1&a=&p=&pj=1&o=0&l=25")
        let detailA = makeKey(serverId: serverA, name: "issue/42")
        let issueListB = makeKey(serverId: serverB, name: "issues?s=&a=&p=&pj=1&o=0&l=25")
        await store.store(["a1"], key: issueListA, ttl: 300)
        await store.store(["a2"], key: anotherIssueListA, ttl: 300)
        await store.store(["detail"], key: detailA, ttl: 300)
        await store.store(["b1"], key: issueListB, ttl: 300)

        await store.invalidate(serverId: serverA, identifierPrefix: "issues?")

        let valueIssueListA = await store.value([String].self, key: issueListA)
        let valueAnotherIssueListA = await store.value([String].self, key: anotherIssueListA)
        let valueDetailA = await store.value([String].self, key: detailA)
        let valueIssueListB = await store.value([String].self, key: issueListB)
        XCTAssertNil(valueIssueListA)
        XCTAssertNil(valueAnotherIssueListA)
        XCTAssertEqual(valueDetailA, ["detail"])
        XCTAssertEqual(valueIssueListB, ["b1"])
    }

    func testCrossServerKeySeparation() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let serverA = ServerID()
        let serverB = ServerID()
        // identifier は同一だが serverId が異なるためキーは衝突しない。
        let keyA = makeKey(serverId: serverA, name: "issues")
        let keyB = makeKey(serverId: serverB, name: "issues")

        await store.store(["a-value"], key: keyA, ttl: 300)
        await store.store(["b-value"], key: keyB, ttl: 300)

        let valueA = await store.value([String].self, key: keyA)
        let valueB = await store.value([String].self, key: keyB)
        XCTAssertEqual(valueA, ["a-value"])
        XCTAssertEqual(valueB, ["b-value"])
    }

    func testTypeMismatchReturnsNil() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 0))
        let store = makeStore(clock: clock)
        let key = makeKey(name: "projects")
        await store.store(["a", "b"], key: key, ttl: 300)

        let value = await store.value(Int.self, key: key)

        XCTAssertNil(value)
    }
}
