import Foundation

/// ストリーミングテキスト（断片列）。
typealias AITextStream = AsyncThrowingStream<String, Error>

protocol AIService: Sendable {
    /// タスクを実行しストリームを返す。ガード不成立時は failure（送信なし）。
    func stream(_ task: AITask) async -> Result<AITextStream, AIError>
    /// 疎通確認。設定保存前の値も検証できるよう接続情報を明示的に受け取る。
    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError>
    /// 進行中の全リクエストを中断する。
    func cancelAll() async
}

actor DefaultAIService: AIService {
    private let configurationStore: AIConfigurationStore
    private let credentialStore: AICredentialStore
    private let client: BedrockStreamingClient
    private var runningTasks: [UUID: Task<Void, Never>] = [:]
    private var streamContinuations: [UUID: AITextStream.Continuation] = [:]

    init(
        configurationStore: AIConfigurationStore,
        credentialStore: AICredentialStore,
        client: BedrockStreamingClient
    ) {
        self.configurationStore = configurationStore
        self.credentialStore = credentialStore
        self.client = client
    }

    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        let configuration = configurationStore.load()
        guard configuration.isEnabled else {
            return .failure(.disabled)
        }

        let credential: BedrockCredential
        do {
            guard let storedCredential = try credentialStore.credential() else {
                return .failure(.notConfigured)
            }
            credential = storedCredential
        } catch {
            return .failure(.unknown(String(describing: error)))
        }

        let region = configuration.region.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelId = configuration.modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelId.isEmpty, !region.isEmpty else {
            return .failure(.notConfigured)
        }

        let connection = BedrockConnection(
            credential: credential,
            region: region,
            modelId: modelId
        )
        let requestId = UUID()
        let output = Self.makeTextStream()
        let continuation = output.continuation
        let driver = Task { [client] in
            do {
                try Task.checkCancellation()
                let upstream = try await client.streamText(task, connection: connection)
                for try await fragment in upstream {
                    try Task.checkCancellation()
                    continuation.yield(fragment)
                }
                continuation.finish()
            } catch {
                continuation.finish(
                    throwing: BedrockErrorMapper.map(
                        error,
                        isCancellationRequested: Task.isCancelled
                    )
                )
            }

            self.unregister(requestId)
        }

        continuation.onTermination = { @Sendable termination in
            if case .cancelled = termination {
                driver.cancel()
            }
            Task { await self.unregister(requestId) }
        }

        runningTasks[requestId] = driver
        streamContinuations[requestId] = continuation
        return .success(output.stream)
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        guard !connection.modelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !connection.region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !connection.credential.accessKeyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !connection.credential.secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return .failure(.notConfigured)
        }

        do {
            try await client.verify(connection: connection)
            return .success(())
        } catch {
            return .failure(
                BedrockErrorMapper.map(
                    error,
                    isCancellationRequested: Task.isCancelled
                )
            )
        }
    }

    func cancelAll() async {
        let tasks = runningTasks
        let continuations = streamContinuations
        runningTasks.removeAll()
        streamContinuations.removeAll()

        for task in tasks.values {
            task.cancel()
        }
        for continuation in continuations.values {
            continuation.finish(throwing: AIError.cancelled)
        }
    }

    private func unregister(_ requestId: UUID) {
        runningTasks[requestId] = nil
        streamContinuations[requestId] = nil
    }

    private static func makeTextStream() -> (stream: AITextStream, continuation: AITextStream.Continuation) {
        var capturedContinuation: AITextStream.Continuation?
        let stream = AITextStream { continuation in
            capturedContinuation = continuation
        }

        guard let continuation = capturedContinuation else {
            preconditionFailure("AITextStream continuation was not created.")
        }
        return (stream, continuation)
    }
}
