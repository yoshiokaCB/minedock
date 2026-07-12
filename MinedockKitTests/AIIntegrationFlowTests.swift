import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 8.1: ストリーミング・中断・永続化の層をまたいだ統合検証。
/// モッククライアント + 実 DefaultAIService + 実セッション/コントローラの結線で確認する。
final class AIIntegrationFlowTests: XCTestCase {

    // MARK: - ストリーム断片の逐次配送 → 累積 → 完了（9.1）

    @MainActor
    func testFragmentsAccumulateThroughServiceIntoProposalSession() async {
        let client = DripFeedBedrockClient()
        let service = Self.makeService(client: client)
        let session = AIProposalSession(
            originalText: "統合テストの原文",
            action: .proofread,
            service: service
        )

        let runTask = Task { await session.start() }
        await waitUntil { await client.streamCallCount == 1 }

        await client.yield("校正")
        await waitUntil { session.phase == .streaming(partial: "校正") }

        await client.yield("済み")
        await waitUntil { session.phase == .streaming(partial: "校正済み") }

        await client.finish()
        await runTask.value

        XCTAssertEqual(session.phase, .completed(text: "校正済み"))
    }

    // MARK: - 中断伝播（1.7, 9.3）

    /// ユーザーの個別中断は自分のストリームだけを終端し、他セッションの受信は継続する。
    @MainActor
    func testUserCancelStopsOwnStreamAndKeepsOtherSessionsAlive() async {
        let client = DripFeedBedrockClient()
        let service = Self.makeService(client: client)
        let first = AIProposalSession(originalText: "一本目", action: .proofread, service: service)
        let second = AIProposalSession(originalText: "二本目", action: .paraphrase, service: service)

        let firstRun = Task { await first.start() }
        await waitUntil { await client.streamCallCount == 1 }
        let secondRun = Task { await second.start() }
        await waitUntil { await client.streamCallCount == 2 }

        await client.yield("A", streamIndex: 0)
        await waitUntil { first.phase == .streaming(partial: "A") }

        first.cancel()
        await firstRun.value
        XCTAssertEqual(first.phase, .idle)

        // 中断していない側は引き続き断片を受信して完了できる。
        await client.yield("B", streamIndex: 1)
        await waitUntil { second.phase == .streaming(partial: "B") }
        await client.finish(streamIndex: 1)
        await secondRun.value
        XCTAssertEqual(second.phase, .completed(text: "B"))
    }

    /// OFF 切り替えは進行中ストリームを中断エラーで終端させ、セッションのテキストへ影響しない。
    @MainActor
    func testDisableViaControllerCancelsInFlightStream() async {
        let client = DripFeedBedrockClient()
        let stores = Self.makeConfiguredStores()
        let service = DefaultAIService(
            configurationStore: stores.configuration,
            credentialStore: stores.credential,
            client: client
        )
        let controller = AISettingsController(
            configurationStore: stores.configuration,
            credentialStore: stores.credential,
            aiService: service
        )
        let session = AIProposalSession(
            originalText: "OFF で中断される原文",
            action: .rewrite(.polite),
            service: service
        )
        var appliedText: String?
        session.onApply = { appliedText = $0 }

        let runTask = Task { await session.start() }
        await waitUntil { await client.streamCallCount == 1 }
        await client.yield("途中")
        await waitUntil { session.phase == .streaming(partial: "途中") }

        let result = controller.setEnabled(false)
        guard case .success = result else {
            return XCTFail("OFF 切り替えに失敗: \(result)")
        }
        await runTask.value

        // 中断終端はセッションでは idle 扱い（9.3）。適用コールバックは呼ばれない。
        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(appliedText)
        XCTAssertFalse(controller.isEnabled)
    }

    // MARK: - 保存 → ON → 実行 → 削除 → 自動 OFF のエンドツーエンド（2.7）

    @MainActor
    func testEndToEndCredentialLifecycle() async {
        let client = DripFeedBedrockClient()
        let configurationStore = InMemoryAIConfigurationStore(
            configuration: AIConfiguration(
                isEnabled: false,
                modelId: "anthropic.claude-3-5-sonnet-20240620-v1:0",
                region: "ap-northeast-1",
                hasConsentedToExternalTransfer: false
            )
        )
        let credentialStore = InMemoryAICredentialStore(credential: nil)
        let service = DefaultAIService(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            client: client
        )
        let controller = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: service
        )

        // 認証情報なしの ON は拒否される（1.4）。
        guard case .failure(.credentialRequired) = controller.setEnabled(true) else {
            return XCTFail("認証情報なしの ON が拒否されなかった")
        }

        // 保存 → ON（初回は同意要求 → 同意付き有効化）。
        guard case .success = controller.saveCredential(Self.credential) else {
            return XCTFail("認証情報の保存に失敗")
        }
        guard case .failure(.consentRequired) = controller.setEnabled(true) else {
            return XCTFail("初回 ON が同意要求にならなかった")
        }
        guard case .success = controller.recordConsentAndEnable() else {
            return XCTFail("同意付き有効化に失敗")
        }
        XCTAssertTrue(controller.isEnabled)

        // 実行: ガードを通過してクライアントまで到達し、断片が届く。
        let session = AIProposalSession(originalText: "実行対象", action: .proofread, service: service)
        let runTask = Task { await session.start() }
        await waitUntil { await client.streamCallCount == 1 }
        await client.yield("結果")
        await client.finish()
        await runTask.value
        XCTAssertEqual(session.phase, .completed(text: "結果"))

        // 削除 → 自動 OFF（2.7）。以降の実行はネットワークに触れず拒否される（1.6）。
        guard case .success = controller.deleteCredential() else {
            return XCTFail("認証情報の削除に失敗")
        }
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(controller.hasCredential)

        let callCountBefore = await client.streamCallCount
        let rejected = await service.stream(Self.task)
        let callCountAfter = await client.streamCallCount
        guard case .failure(let error) = rejected else {
            return XCTFail("削除後の実行が拒否されなかった")
        }
        XCTAssertEqual(error, .disabled)
        XCTAssertEqual(callCountBefore, callCountAfter)
    }

    // MARK: - Helpers

    private static func makeService(client: DripFeedBedrockClient) -> DefaultAIService {
        let stores = makeConfiguredStores()
        return DefaultAIService(
            configurationStore: stores.configuration,
            credentialStore: stores.credential,
            client: client
        )
    }

    private static func makeConfiguredStores() -> (
        configuration: InMemoryAIConfigurationStore,
        credential: InMemoryAICredentialStore
    ) {
        (
            InMemoryAIConfigurationStore(
                configuration: AIConfiguration(
                    isEnabled: true,
                    modelId: "anthropic.claude-3-5-sonnet-20240620-v1:0",
                    region: "ap-northeast-1",
                    hasConsentedToExternalTransfer: true
                )
            ),
            InMemoryAICredentialStore(credential: credential)
        )
    }

    private static let credential = BedrockCredential(
        accessKeyId: "AKIAINTEGRATION",
        secretAccessKey: "integration-secret",
        sessionToken: nil
    )

    private static let task = AITask(
        kind: .proofread,
        systemPrompt: "校正してください。",
        userContent: "てすと",
        maxTokens: 128,
        temperature: 0.1
    )

    private func waitUntil(
        _ condition: @escaping () async -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<100 {
            if await condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("waitUntil timed out", file: file, line: line)
    }
}

/// 断片をテストから任意のタイミングで配送できるモッククライアント。
private actor DripFeedBedrockClient: BedrockStreamingClient {
    private var continuations: [AITextStream.Continuation] = []
    private(set) var streamCallCount = 0

    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AITextStream {
        streamCallCount += 1
        var capturedContinuation: AITextStream.Continuation?
        let stream = AITextStream { continuation in
            capturedContinuation = continuation
        }
        guard let continuation = capturedContinuation else {
            preconditionFailure("AITextStream continuation was not created.")
        }
        continuations.append(continuation)
        return stream
    }

    func verify(connection: BedrockConnection) async throws {}

    func yield(_ fragment: String, streamIndex: Int = 0) {
        guard continuations.indices.contains(streamIndex) else { return }
        continuations[streamIndex].yield(fragment)
    }

    func finish(streamIndex: Int = 0) {
        guard continuations.indices.contains(streamIndex) else { return }
        continuations[streamIndex].finish()
    }
}
