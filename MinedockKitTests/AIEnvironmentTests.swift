import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 3.3: AIEnvironment の依存注入境界の検証。
final class AIEnvironmentTests: XCTestCase {

    @MainActor
    func testInitializerReturnsInjectedInstances() {
        let configurationStore = InMemoryAIConfigurationStore()
        let credentialStore = InMemoryAICredentialStore()
        let service = EnvironmentAIService()
        let settings = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: service
        )
        let issueViewHistory = InMemoryIssueViewHistoryStore()

        let environment = AIEnvironment(
            settings: settings,
            service: service,
            issueViewHistory: issueViewHistory
        )

        XCTAssertTrue(environment.settings === settings)
        XCTAssertTrue((environment.service as? EnvironmentAIService) === service)
        XCTAssertTrue((environment.issueViewHistory as? InMemoryIssueViewHistoryStore) === issueViewHistory)
    }
}

private actor EnvironmentAIService: AIService {
    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        .success(AITextStream { continuation in
            continuation.finish()
        })
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        .success(())
    }

    func cancelAll() async {}
}
