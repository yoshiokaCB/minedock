import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 2.5: チケット閲覧履歴ストアの検証。
final class IssueViewHistoryStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("IssueViewHistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func makeStore() throws -> FileIssueViewHistoryStore {
        try FileIssueViewHistoryStore(directory: directory)
    }

    func testMarkViewedPersistsAcrossFreshInstance() throws {
        let serverId = ServerID()
        let issueId = 123
        let viewedAt = Date(timeIntervalSince1970: 1_784_294_400)

        let store = try makeStore()
        store.markViewed(serverId: serverId, issueId: issueId, at: viewedAt)

        let reopened = try makeStore()
        XCTAssertEqual(reopened.lastViewedAt(serverId: serverId, issueId: issueId), viewedAt)
    }

    func testCorruptedJSONIsTreatedAsEmpty() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("issue-view-history.json", isDirectory: false)
        try Data("{".utf8).write(to: fileURL)

        let store = try makeStore()

        XCTAssertNil(store.lastViewedAt(serverId: ServerID(), issueId: 1))
    }
}
