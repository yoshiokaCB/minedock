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
        let environment = ProcessInfo.processInfo.environment
        let configurationStore: AIConfigurationStore
        let credentialStore: AICredentialStore
        let issueViewHistory: IssueViewHistoryStore
        var client: BedrockStreamingClient = DefaultBedrockStreamingClient()

        // AppCoordinator.makeDefault と同じ UITest 分岐で、ユーザー実データを汚染しない。
        if let testDir = environment["MINEDOCK_UITEST_STORE_DIR"] {
            let directory = URL(fileURLWithPath: testDir, isDirectory: true)
            configurationStore = makeFileAIConfigurationStore(directory: directory)
            credentialStore = InMemoryAICredentialStore()
            issueViewHistory = makeFileIssueViewHistoryStore(directory: directory)

            // UITest 専用のフェイク注入（実 Bedrock には接続しない）。
            // MINEDOCK_UITEST_FAKE_AI_CREDENTIAL=1: ダミー認証情報と有効化済み設定を事前投入する。
            if environment["MINEDOCK_UITEST_FAKE_AI_CREDENTIAL"] == "1" {
                try? credentialStore.store(
                    BedrockCredential(
                        accessKeyId: "UITEST-ACCESS-KEY",
                        secretAccessKey: "uitest-secret",
                        sessionToken: nil
                    )
                )
                var configuration = configurationStore.load()
                configuration.isEnabled = true
                configuration.hasConsentedToExternalTransfer = true
                configuration.modelId = "uitest.fake-model"
                configuration.region = "us-east-1"
                try? configurationStore.save(configuration)
            }
            // MINEDOCK_UITEST_FAKE_AI_STREAM=<応答テキスト>: 固定断片を逐次配送するフェイククライアントへ差し替える。
            if let fakeResponse = environment["MINEDOCK_UITEST_FAKE_AI_STREAM"] {
                client = UITestFakeBedrockStreamingClient(responseText: fakeResponse)
            }
        } else {
            configurationStore = makeFileAIConfigurationStore()
            credentialStore = KeychainAICredentialStore()
            issueViewHistory = makeFileIssueViewHistoryStore()
        }

        let service = DefaultAIService(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            client: client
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

/// UITest 専用: 固定応答テキストを断片に分けて逐次配送するフェイククライアント。
/// 実 Bedrock には接続しない（タスク 8.2 の受け入れフロー検証用）。
private struct UITestFakeBedrockStreamingClient: BedrockStreamingClient {
    let responseText: String

    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AsyncThrowingStream<String, Error> {
        let fragments = Self.split(responseText)
        return AsyncThrowingStream { continuation in
            let driver = Task {
                for fragment in fragments {
                    if Task.isCancelled { break }
                    continuation.yield(fragment)
                    // ストリーミングの逐次表示を UI 上でも観測できる程度の間隔。
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                driver.cancel()
            }
        }
    }

    func verify(connection: BedrockConnection) async throws {}

    private static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [""] }
        let characters = Array(text)
        let chunkSize = max(1, characters.count / 4)
        return stride(from: 0, to: characters.count, by: chunkSize).map {
            String(characters[$0..<min($0 + chunkSize, characters.count)])
        }
    }
}
