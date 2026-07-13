import Foundation
@testable import MinedockKit

/// Bedrock 実通信を避けるためのテスト支援型。
struct MockBedrockStreamingClient: BedrockStreamingClient {
    var chunks: [String]
    var streamFailure: AIError?
    var verifyFailure: AIError?

    init(
        chunks: [String] = [],
        streamFailure: AIError? = nil,
        verifyFailure: AIError? = nil
    ) {
        self.chunks = chunks
        self.streamFailure = streamFailure
        self.verifyFailure = verifyFailure
    }

    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
            }

            if let streamFailure {
                continuation.finish(throwing: streamFailure)
            } else {
                continuation.finish()
            }
        }
    }

    func verify(connection: BedrockConnection) async throws {
        if let verifyFailure {
            throw verifyFailure
        }
    }
}
