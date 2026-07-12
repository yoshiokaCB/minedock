import Foundation

@MainActor
final class AIEnvironment {
    static let shared: AIEnvironment = makeShared()

    let settings: AISettingsController
    let service: AIService
    let issueViewHistory: IssueViewHistoryStore

    init(
        settings: AISettingsController,
        service: AIService,
        issueViewHistory: IssueViewHistoryStore
    ) {
        self.settings = settings
        self.service = service
        self.issueViewHistory = issueViewHistory
    }

    private static func makeShared() -> AIEnvironment {
        let configurationStore: AIConfigurationStore
        let credentialStore: AICredentialStore
        let issueViewHistory: IssueViewHistoryStore

        // AppCoordinator.makeDefault と同じ UITest 分岐で、ユーザー実データを汚染しない。
        if let testDir = ProcessInfo.processInfo.environment["MINEDOCK_UITEST_STORE_DIR"] {
            let directory = URL(fileURLWithPath: testDir, isDirectory: true)
            configurationStore = makeFileAIConfigurationStore(directory: directory)
            credentialStore = InMemoryAICredentialStore()
            issueViewHistory = makeFileIssueViewHistoryStore(directory: directory)
        } else {
            configurationStore = makeFileAIConfigurationStore()
            credentialStore = KeychainAICredentialStore()
            issueViewHistory = makeFileIssueViewHistoryStore()
        }

        let service = DefaultAIService(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            client: DefaultBedrockStreamingClient()
        )
        let settings = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: service
        )

        return AIEnvironment(
            settings: settings,
            service: service,
            issueViewHistory: issueViewHistory
        )
    }

    private static func makeFileAIConfigurationStore(directory: URL? = nil) -> AIConfigurationStore {
        if let directory,
           let store = try? FileAIConfigurationStore(directory: directory)
        {
            return store
        }

        if directory == nil,
           let store = try? FileAIConfigurationStore()
        {
            return store
        }

        return InMemoryAIConfigurationStore()
    }

    private static func makeFileIssueViewHistoryStore(directory: URL? = nil) -> IssueViewHistoryStore {
        if let directory,
           let store = try? FileIssueViewHistoryStore(directory: directory)
        {
            return store
        }

        if directory == nil,
           let store = try? FileIssueViewHistoryStore()
        {
            return store
        }

        return InMemoryIssueViewHistoryStore()
    }
}
