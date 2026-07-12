import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 3.2: AI 設定コントローラの有効化条件と不変条件の検証。
final class AISettingsControllerTests: XCTestCase {

    @MainActor
    func testSetEnabledTrueWithoutCredentialIsRejected() async {
        let dependencies = makeController(
            configuration: Self.configuration(consented: true),
            credential: nil
        )

        let result = dependencies.controller.setEnabled(true)

        assertFailure(result, .credentialRequired)
        XCTAssertFalse(dependencies.controller.isEnabled)
        XCTAssertFalse(dependencies.controller.hasCredential)
        assertInvariant(dependencies.controller)
        let cancelAllCallCount = await dependencies.service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }

    @MainActor
    func testConsentFlowEnablesAfterRecordingConsent() async {
        let dependencies = makeController(
            configuration: Self.configuration(consented: false),
            credential: Self.credential
        )

        assertFailure(dependencies.controller.setEnabled(true), .consentRequired)
        XCTAssertFalse(dependencies.controller.isEnabled)

        assertSuccess(dependencies.controller.recordConsentAndEnable())

        XCTAssertTrue(dependencies.controller.isEnabled)
        XCTAssertTrue(dependencies.controller.hasCredential)
        XCTAssertTrue(dependencies.controller.configuration.hasConsentedToExternalTransfer)
        XCTAssertEqual(dependencies.configurationStore.load(), dependencies.controller.configuration)
        assertInvariant(dependencies.controller)
    }

    @MainActor
    func testSetEnabledFalseCallsCancelAll() async {
        let dependencies = makeController(
            configuration: Self.configuration(isEnabled: true, consented: true),
            credential: Self.credential
        )

        assertSuccess(dependencies.controller.setEnabled(false))

        XCTAssertFalse(dependencies.controller.isEnabled)
        await waitUntil { await dependencies.service.cancelAllCallCount == 1 }
        let cancelAllCallCount = await dependencies.service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 1)
        assertInvariant(dependencies.controller)
    }

    @MainActor
    func testDeleteCredentialTurnsOffAndCallsCancelAll() async throws {
        let dependencies = makeController(
            configuration: Self.configuration(isEnabled: true, consented: true),
            credential: Self.credential
        )

        assertSuccess(dependencies.controller.deleteCredential())

        XCTAssertFalse(dependencies.controller.isEnabled)
        XCTAssertFalse(dependencies.controller.hasCredential)
        XCTAssertNil(try dependencies.credentialStore.credential())
        await waitUntil { await dependencies.service.cancelAllCallCount == 1 }
        let cancelAllCallCount = await dependencies.service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 1)
        assertInvariant(dependencies.controller)
    }

    @MainActor
    func testEnabledImpliesCredentialInvariantIsPreserved() async {
        let dependencies = makeController(
            configuration: Self.configuration(isEnabled: true, consented: true),
            credential: nil
        )

        XCTAssertFalse(dependencies.controller.isEnabled)
        XCTAssertFalse(dependencies.controller.hasCredential)
        assertInvariant(dependencies.controller)

        assertFailure(dependencies.controller.setEnabled(true), .credentialRequired)
        assertInvariant(dependencies.controller)

        assertSuccess(dependencies.controller.saveCredential(Self.credential))
        assertInvariant(dependencies.controller)

        assertSuccess(dependencies.controller.setEnabled(true))
        XCTAssertTrue(dependencies.controller.isEnabled)
        assertInvariant(dependencies.controller)

        assertSuccess(dependencies.controller.deleteCredential())
        XCTAssertFalse(dependencies.controller.isEnabled)
        XCTAssertFalse(dependencies.controller.hasCredential)
        assertInvariant(dependencies.controller)
    }

    @MainActor
    private func makeController(
        configuration: AIConfiguration,
        credential: BedrockCredential?
    ) -> (
        controller: AISettingsController,
        configurationStore: InMemoryAIConfigurationStore,
        credentialStore: InMemoryAICredentialStore,
        service: CancelCountingAIService
    ) {
        let configurationStore = InMemoryAIConfigurationStore(configuration: configuration)
        let credentialStore = InMemoryAICredentialStore(credential: credential)
        let service = CancelCountingAIService()
        let controller = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: service
        )

        return (controller, configurationStore, credentialStore, service)
    }

    private func assertSuccess(
        _ result: Result<Void, AISettingsError>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if case .failure(let error) = result {
            XCTFail("Expected success, got \(error)", file: file, line: line)
        }
    }

    private func assertFailure(
        _ result: Result<Void, AISettingsError>,
        _ expected: AISettingsError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch result {
        case .success:
            XCTFail("Expected \(expected), got success", file: file, line: line)
        case .failure(let error):
            XCTAssertEqual(error, expected, file: file, line: line)
        }
    }

    @MainActor
    private func assertInvariant(
        _ controller: AISettingsController,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(
            controller.configuration.isEnabled && !controller.hasCredential,
            "configuration.isEnabled implies hasCredential",
            file: file,
            line: line
        )
    }

    private func waitUntil(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private static func configuration(
        isEnabled: Bool = false,
        consented: Bool
    ) -> AIConfiguration {
        AIConfiguration(
            isEnabled: isEnabled,
            modelId: "anthropic.claude-3-5-sonnet-20240620-v1:0",
            region: "ap-northeast-1",
            hasConsentedToExternalTransfer: consented
        )
    }

    private static let credential = BedrockCredential(
        accessKeyId: "AKIAEXAMPLEACCESS",
        secretAccessKey: "very-secret-access-key",
        sessionToken: "session-token"
    )
}

private actor CancelCountingAIService: AIService {
    private(set) var cancelAllCallCount = 0

    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        .success(AITextStream { continuation in
            continuation.finish()
        })
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        .success(())
    }

    func cancelAll() async {
        cancelAllCallCount += 1
    }
}
