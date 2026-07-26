import Foundation
import AWSBedrockRuntime
import AWSSDKIdentity

struct DefaultBedrockStreamingClient: BedrockStreamingClient {
    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AsyncThrowingStream<String, Error> {
        if Task.isCancelled {
            throw AIError.cancelled
        }

        return AsyncThrowingStream { continuation in
            let driver = Task {
                do {
                    let client = try await makeClient(connection: connection)
                    var input = makeConverseStreamInput(task: task, connection: connection)
                    input.system = [.text(task.systemPrompt)]

                    let response = try await client.converseStream(input: input)
                    guard let stream = response.stream else {
                        continuation.finish(
                            throwing: AIError.server("ConverseStream response did not include a stream.")
                        )
                        return
                    }

                    for try await event in stream {
                        try Task.checkCancellation()
                        switch event {
                        case .contentblockdelta(let deltaEvent):
                            if case .text(let text) = deltaEvent.delta {
                                continuation.yield(text)
                            }
                        case .messagestop(let stopEvent):
                            Self.logStopReason(stopEvent.stopReason, task: task)
                        case .metadata(let metadataEvent):
                            Self.logUsage(metadataEvent.usage, task: task)
                        default:
                            break
                        }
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
            }

            continuation.onTermination = { @Sendable _ in
                driver.cancel()
            }
        }
    }

    func verify(connection: BedrockConnection) async throws {
        if Task.isCancelled {
            throw AIError.cancelled
        }

        do {
            let client = try await makeClient(connection: connection)
            let message = BedrockRuntimeClientTypes.Message(
                content: [.text("接続確認")],
                role: .user
            )
            let inferenceConfig = BedrockRuntimeClientTypes.InferenceConfiguration(
                maxTokens: 1,
                temperature: 0.0
            )
            var input = ConverseInput(
                inferenceConfig: inferenceConfig,
                messages: [message],
                modelId: connection.modelId
            )
            input.system = [.text("疎通確認です。1文字だけ返してください。")]

            _ = try await client.converse(input: input)
        } catch {
            throw BedrockErrorMapper.map(
                error,
                isCancellationRequested: Task.isCancelled
            )
        }
    }

    private func makeClient(connection: BedrockConnection) async throws -> BedrockRuntimeClient {
        guard !connection.region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !connection.modelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !connection.credential.accessKeyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !connection.credential.secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw AIError.notConfigured
        }

        let sessionToken = connection.credential.sessionToken?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let credentialIdentity = AWSCredentialIdentity(
            accessKey: connection.credential.accessKeyId,
            secret: connection.credential.secretAccessKey,
            sessionToken: sessionToken?.isEmpty == false ? sessionToken : nil
        )
        let identityResolver = StaticAWSCredentialIdentityResolver(credentialIdentity)
        let config = try await BedrockRuntimeClient.BedrockRuntimeClientConfiguration(
            region: connection.region
        )
        config.awsCredentialIdentityResolver = identityResolver
        return BedrockRuntimeClient(config: config)
    }

    /// 応答が出力上限で打ち切られたかを記録する。
    ///
    /// `maxTokens` に達した場合、構造化出力タスクでは JSON が途中で切れてパースに失敗する。
    /// 上限値の妥当性を実測で判断するための観測点。
    private static func logStopReason(
        _ stopReason: BedrockRuntimeClientTypes.StopReason?,
        task: AITask
    ) {
        guard let stopReason else { return }
        let reason = String(describing: stopReason)
        if stopReason == .maxTokens {
            Log.network.error(
                "AI response truncated by output limit: taskKind=\(String(describing: task.kind), privacy: .public), stopReason=\(reason, privacy: .public), maxTokens=\(task.maxTokens, privacy: .public)"
            )
        } else {
            Log.network.notice(
                "AI response finished: taskKind=\(String(describing: task.kind), privacy: .public), stopReason=\(reason, privacy: .public)"
            )
        }
    }

    /// トークン使用量を記録する。プロンプト・応答の本文は一切出力しない。
    private static func logUsage(
        _ usage: BedrockRuntimeClientTypes.TokenUsage?,
        task: AITask
    ) {
        guard let usage else { return }
        Log.network.notice(
            "AI token usage: taskKind=\(String(describing: task.kind), privacy: .public), inputTokens=\(usage.inputTokens ?? -1, privacy: .public), outputTokens=\(usage.outputTokens ?? -1, privacy: .public), maxTokens=\(task.maxTokens, privacy: .public)"
        )
    }

    private func makeConverseStreamInput(
        task: AITask,
        connection: BedrockConnection
    ) -> ConverseStreamInput {
        let message = BedrockRuntimeClientTypes.Message(
            content: [.text(task.userContent)],
            role: .user
        )
        let inferenceConfig = BedrockRuntimeClientTypes.InferenceConfiguration(
            maxTokens: task.maxTokens,
            temperature: Float(task.temperature)
        )

        return ConverseStreamInput(
            inferenceConfig: inferenceConfig,
            messages: [message],
            modelId: connection.modelId
        )
    }
}
