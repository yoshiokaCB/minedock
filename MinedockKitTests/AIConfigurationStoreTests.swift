import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 2.1: AI 設定 JSON 永続化ストアの検証。
final class AIConfigurationStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AIConfigurationStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func makeStore() throws -> FileAIConfigurationStore {
        try FileAIConfigurationStore(directory: directory)
    }

    func testSaveThenLoadRoundTrip() throws {
        let configuration = AIConfiguration(
            isEnabled: true,
            modelId: "anthropic.claude-3-5-sonnet-20240620-v1:0",
            region: "us-west-2",
            hasConsentedToExternalTransfer: true
        )

        try makeStore().save(configuration)

        XCTAssertEqual(try makeStore().load(), configuration)
    }

    func testCorruptedJSONFallsBackToDefault() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("ai-settings.json", isDirectory: false)
        try Data("{".utf8).write(to: fileURL)

        let store = try makeStore()

        XCTAssertEqual(store.load(), .default)
    }

    func testMissingKeysAreFilledWithDefaultsAndUnknownKeysAreIgnored() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("ai-settings.json", isDirectory: false)
        let json = #"{"isEnabled":true,"unknownKey":"ignored"}"#
        try Data(json.utf8).write(to: fileURL)

        let configuration = try makeStore().load()

        XCTAssertTrue(configuration.isEnabled)
        XCTAssertEqual(configuration.modelId, AIConfiguration.default.modelId)
        XCTAssertEqual(configuration.region, AIConfiguration.default.region)
        XCTAssertEqual(
            configuration.hasConsentedToExternalTransfer,
            AIConfiguration.default.hasConsentedToExternalTransfer
        )
    }
}
