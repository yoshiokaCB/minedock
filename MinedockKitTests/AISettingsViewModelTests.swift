import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 4.1 / 4.2: AI 設定画面 ViewModel のフォーム状態と操作の検証。
@MainActor
final class AISettingsViewModelTests: XCTestCase {

    func testToggleEnabledWithoutCredentialShowsRejectionMessage() {
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: true),
            credential: nil
        )

        dependencies.viewModel.toggleEnabled(true)

        XCTAssertFalse(dependencies.viewModel.isEnabled)
        XCTAssertFalse(dependencies.viewModel.isConsentDialogPresented)
        XCTAssertEqual(dependencies.viewModel.feedbackMessage, "認証情報の設定が必要です。")
        XCTAssertEqual(dependencies.viewModel.feedbackSeverity, .warning)
    }

    func testConsentDialogPresentationThenConfirmConsentEnablesAI() {
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: false),
            credential: Self.credential
        )

        dependencies.viewModel.toggleEnabled(true)

        XCTAssertFalse(dependencies.viewModel.isEnabled)
        XCTAssertTrue(dependencies.viewModel.isConsentDialogPresented)

        dependencies.viewModel.confirmConsent()

        XCTAssertTrue(dependencies.viewModel.isEnabled)
        XCTAssertFalse(dependencies.viewModel.isConsentDialogPresented)
        XCTAssertTrue(dependencies.controller.configuration.hasConsentedToExternalTransfer)
    }

    func testCredentialSaveButtonActivationRequiresAccessKeyIdAndSecret() {
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: true),
            credential: nil
        )
        let viewModel = dependencies.viewModel

        XCTAssertFalse(viewModel.isCredentialSaveEnabled)

        viewModel.accessKeyIdInput = "AKIAEXAMPLEACCESS"
        XCTAssertFalse(viewModel.isCredentialSaveEnabled)

        viewModel.secretAccessKeyInput = "secret"
        XCTAssertTrue(viewModel.isCredentialSaveEnabled)

        viewModel.accessKeyIdInput = "   "
        XCTAssertFalse(viewModel.isCredentialSaveEnabled)
    }

    func testVerifyConnectionSuccessMessageUsesUnsavedFormValues() async throws {
        let service = ViewModelAIService(verifyResult: .success(()))
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: true),
            credential: nil,
            service: service
        )
        let viewModel = dependencies.viewModel
        viewModel.modelIdInput = "anthropic.claude-3-5-sonnet-20240620-v1:0"
        viewModel.regionInput = "us-west-2"
        viewModel.accessKeyIdInput = " AKIAFORM "
        viewModel.secretAccessKeyInput = " form-secret "
        viewModel.sessionTokenInput = " form-session "

        await viewModel.verifyConnection()

        XCTAssertEqual(viewModel.verifyState, .succeeded("疎通確認に成功しました。"))
        XCTAssertEqual(viewModel.feedbackMessage, "疎通確認に成功しました。")
        let connections = await service.verifiedConnections
        let connection = try XCTUnwrap(connections.first)
        XCTAssertEqual(connection.modelId, "anthropic.claude-3-5-sonnet-20240620-v1:0")
        XCTAssertEqual(connection.region, "us-west-2")
        XCTAssertEqual(connection.credential.accessKeyId, "AKIAFORM")
        XCTAssertEqual(connection.credential.secretAccessKey, "form-secret")
        XCTAssertEqual(connection.credential.sessionToken, "form-session")
    }

    func testVerifyConnectionFailureMessageIncludesClassifiedReason() async {
        let service = ViewModelAIService(verifyResult: .failure(.authenticationFailed))
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: true),
            credential: nil,
            service: service
        )
        let viewModel = dependencies.viewModel
        viewModel.modelIdInput = "anthropic.claude-3-5-sonnet-20240620-v1:0"
        viewModel.regionInput = "ap-northeast-1"
        viewModel.accessKeyIdInput = "AKIAFORM"
        viewModel.secretAccessKeyInput = "form-secret"

        await viewModel.verifyConnection()

        let expected = "疎通確認に失敗しました。\(AIErrorText.message(for: .authenticationFailed))"
        XCTAssertEqual(viewModel.verifyState, .failed(expected))
        XCTAssertEqual(viewModel.feedbackMessage, expected)
        XCTAssertEqual(viewModel.feedbackSeverity, .error)
    }

    func testVerifyConnectionFallsBackToStoredCredentialWhenFormEmpty() async throws {
        let service = ViewModelAIService(verifyResult: .success(()))
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: true),
            credential: Self.credential,
            service: service
        )
        let viewModel = dependencies.viewModel
        // saveCredential 後と同じ状態: 入力欄は空・hasCredential は true。
        XCTAssertTrue(viewModel.hasCredential)
        XCTAssertTrue(viewModel.accessKeyIdInput.isEmpty)
        XCTAssertTrue(viewModel.secretAccessKeyInput.isEmpty)

        await viewModel.verifyConnection()

        XCTAssertEqual(viewModel.verifyState, .succeeded("疎通確認に成功しました。"))
        let connections = await service.verifiedConnections
        let connection = try XCTUnwrap(connections.first)
        XCTAssertEqual(connection.credential, Self.credential)
        XCTAssertEqual(connection.modelId, "anthropic.claude-3-5-sonnet-20240620-v1:0")
        XCTAssertEqual(connection.region, "ap-northeast-1")
    }

    func testVerifyConnectionPrefersFormInputOverStoredCredential() async throws {
        let service = ViewModelAIService(verifyResult: .success(()))
        let dependencies = makeViewModel(
            configuration: Self.configuration(consented: true),
            credential: Self.credential,
            service: service
        )
        let viewModel = dependencies.viewModel
        viewModel.accessKeyIdInput = "AKIANEWFORM"
        viewModel.secretAccessKeyInput = "new-form-secret"

        await viewModel.verifyConnection()

        let connections = await service.verifiedConnections
        let connection = try XCTUnwrap(connections.first)
        XCTAssertEqual(connection.credential.accessKeyId, "AKIANEWFORM")
        XCTAssertEqual(connection.credential.secretAccessKey, "new-form-secret")
        XCTAssertNil(connection.credential.sessionToken)
    }

    func testDeleteCredentialTurnsOffEnabledAI() throws {
        let dependencies = makeViewModel(
            configuration: Self.configuration(isEnabled: true, consented: true),
            credential: Self.credential
        )

        dependencies.viewModel.deleteCredential()

        XCTAssertFalse(dependencies.viewModel.isEnabled)
        XCTAssertFalse(dependencies.viewModel.hasCredential)
        XCTAssertNil(try dependencies.credentialStore.credential())
        XCTAssertEqual(
            dependencies.viewModel.feedbackMessage,
            "認証情報を削除しました。AI 入力支援は自動で無効になりました。"
        )
    }

    private func makeViewModel(
        configuration: AIConfiguration,
        credential: BedrockCredential?,
        service: ViewModelAIService = ViewModelAIService()
    ) -> (
        viewModel: AISettingsViewModel,
        controller: AISettingsController,
        configurationStore: InMemoryAIConfigurationStore,
        credentialStore: InMemoryAICredentialStore,
        service: ViewModelAIService
    ) {
        let configurationStore = InMemoryAIConfigurationStore(configuration: configuration)
        let credentialStore = InMemoryAICredentialStore(credential: credential)
        let controller = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: service
        )
        let viewModel = AISettingsViewModel(
            settingsController: controller,
            aiService: service
        )

        return (viewModel, controller, configurationStore, credentialStore, service)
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

private actor ViewModelAIService: AIService {
    private let verifyResult: Result<Void, AIError>
    private(set) var verifiedConnections: [BedrockConnection] = []

    init(verifyResult: Result<Void, AIError> = .success(())) {
        self.verifyResult = verifyResult
    }

    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        .success(AITextStream { continuation in
            continuation.finish()
        })
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        verifiedConnections.append(connection)
        return verifyResult
    }

    func cancelAll() async {}
}
