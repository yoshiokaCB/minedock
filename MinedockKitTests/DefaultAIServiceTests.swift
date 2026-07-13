import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 3.1: AI 実行サービスの送信ガード・中断・転送検証。
final class DefaultAIServiceTests: XCTestCase {

    func testStreamGuardsDoNotCallClientWhenDisabledOrNotConfigured() async {
        let cases: [(configuration: AIConfiguration, credential: BedrockCredential?, expected: AIError)] = [
            (
                AIConfiguration(
                    isEnabled: false,
                    modelId: "anthropic.claude-3-5-sonnet-20240620-v1:0",
                    region: "ap-northeast-1",
                    hasConsentedToExternalTransfer: true
                ),
                Self.credential,
                .disabled
            ),
            (Self.enabledConfiguration(), nil, .notConfigured),
            (Self.enabledConfiguration(modelId: ""), Self.credential, .notConfigured),
            (Self.enabledConfiguration(region: ""), Self.credential, .notConfigured),
        ]

        for testCase in cases {
            let client = CountingBedrockStreamingClient(behavior: .chunks(["unused"]))
            let service = DefaultAIService(
                configurationStore: InMemoryAIConfigurationStore(configuration: testCase.configuration),
                credentialStore: InMemoryAICredentialStore(credential: testCase.credential),
                client: client
            )

            let result = await service.stream(Self.task)

            let streamCallCount = await client.streamCallCount
            XCTAssertEqual(streamCallCount, 0)
            switch result {
            case .success:
                XCTFail("Expected \(testCase.expected), got success")
            case .failure(let error):
                XCTAssertEqual(error, testCase.expected)
            }
        }
    }

    func testCancelAllTerminatesAllRunningStreamsWithCancelled() async throws {
        let client = CountingBedrockStreamingClient(behavior: .pending)
        let service = DefaultAIService(
            configurationStore: InMemoryAIConfigurationStore(configuration: Self.enabledConfiguration()),
            credentialStore: InMemoryAICredentialStore(credential: Self.credential),
            client: client
        )

        let firstResult = await service.stream(Self.task)
        let secondResult = await service.stream(Self.task)
        let first = try XCTUnwrap(successStream(firstResult))
        let second = try XCTUnwrap(successStream(secondResult))
        let firstCollector = Task { try await Self.collect(first) }
        let secondCollector = Task { try await Self.collect(second) }

        await waitUntil { await client.streamCallCount == 2 }
        await service.cancelAll()

        await assertCancelled(firstCollector)
        await assertCancelled(secondCollector)
    }

    func testVerifyConnectionGuardsEmptyFieldsWithoutCallingClient() async {
        let client = CountingBedrockStreamingClient(behavior: .chunks([]))
        let service = DefaultAIService(
            configurationStore: InMemoryAIConfigurationStore(configuration: Self.enabledConfiguration()),
            credentialStore: InMemoryAICredentialStore(credential: Self.credential),
            client: client
        )
        let emptyConnection = BedrockConnection(
            credential: BedrockCredential(accessKeyId: "", secretAccessKey: "", sessionToken: nil),
            region: "ap-northeast-1",
            modelId: "anthropic.claude-3-5-sonnet-20240620-v1:0"
        )

        let result = await service.verifyConnection(emptyConnection)

        let verifyCallCount = await client.verifyCallCount
        XCTAssertEqual(verifyCallCount, 0)
        guard case .failure(let error) = result else {
            return XCTFail("Expected notConfigured, got success")
        }
        XCTAssertEqual(error, .notConfigured)
    }

    func testStreamTransfersFragmentsFromClient() async throws {
        let client = CountingBedrockStreamingClient(behavior: .chunks(["min", "ed", "ock"]))
        let service = DefaultAIService(
            configurationStore: InMemoryAIConfigurationStore(configuration: Self.enabledConfiguration()),
            credentialStore: InMemoryAICredentialStore(credential: Self.credential),
            client: client
        )

        let result = await service.stream(Self.task)
        let stream = try XCTUnwrap(successStream(result))
        let fragments = try await Self.collect(stream)
        let streamCallCount = await client.streamCallCount

        XCTAssertEqual(fragments, ["min", "ed", "ock"])
        XCTAssertEqual(streamCallCount, 1)
    }

    private func successStream(
        _ result: Result<AITextStream, AIError>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> AITextStream? {
        switch result {
        case .success(let stream):
            return stream
        case .failure(let error):
            XCTFail("Expected stream, got \(error)", file: file, line: line)
            return nil
        }
    }

    private func assertCancelled(
        _ task: Task<[String], Error>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await task.value
            XCTFail("Expected AIError.cancelled", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? AIError, .cancelled, file: file, line: line)
        }
    }

    private func waitUntil(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private static func collect(_ stream: AITextStream) async throws -> [String] {
        var fragments: [String] = []
        for try await fragment in stream {
            fragments.append(fragment)
        }
        return fragments
    }

    private static func enabledConfiguration(
        modelId: String = "anthropic.claude-3-5-sonnet-20240620-v1:0",
        region: String = "ap-northeast-1"
    ) -> AIConfiguration {
        AIConfiguration(
            isEnabled: true,
            modelId: modelId,
            region: region,
            hasConsentedToExternalTransfer: true
        )
    }

    private static let credential = BedrockCredential(
        accessKeyId: "AKIAEXAMPLEACCESS",
        secretAccessKey: "very-secret-access-key",
        sessionToken: "session-token"
    )

    private static let task = AITask(
        kind: .proofread,
        systemPrompt: "校正してください。",
        userContent: "てすと",
        maxTokens: 128,
        temperature: 0.1
    )
}

private actor CountingBedrockStreamingClient: BedrockStreamingClient {
    enum Behavior {
        case chunks([String])
        case pending
        case failure(AIError)
    }

    private let behavior: Behavior
    private var pendingContinuations: [AITextStream.Continuation] = []
    private(set) var streamCallCount = 0
    private(set) var verifyCallCount = 0

    init(behavior: Behavior) {
        self.behavior = behavior
    }

    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AITextStream {
        streamCallCount += 1
        let output = Self.makeTextStream()

        switch behavior {
        case .chunks(let fragments):
            for fragment in fragments {
                output.continuation.yield(fragment)
            }
            output.continuation.finish()
        case .pending:
            pendingContinuations.append(output.continuation)
        case .failure(let error):
            output.continuation.finish(throwing: error)
        }

        return output.stream
    }

    func verify(connection: BedrockConnection) async throws {
        verifyCallCount += 1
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
