import Foundation
@testable import MinedockKit

/// セッション単体テスト用の AIService モック。
actor SessionAIServiceMock: AIService {
    enum StreamPlan {
        case fragments([String])
        case failure(AIError)
        case controlled
    }

    private var plans: [StreamPlan]
    private var plansByKind: [AITaskKind: StreamPlan]
    private var continuations: [AITextStream.Continuation] = []
    private(set) var streamCallCount = 0
    private(set) var cancelAllCallCount = 0
    /// 消費側 Task のキャンセルで中断終端した controlled ストリームの数（個別中断の観測点）。
    private(set) var cancelledStreamCount = 0
    private(set) var streamedTasks: [AITask] = []

    init(
        plans: [StreamPlan] = [],
        plansByKind: [AITaskKind: StreamPlan] = [:]
    ) {
        self.plans = plans
        self.plansByKind = plansByKind
    }

    func enqueue(_ plan: StreamPlan) {
        plans.append(plan)
    }

    func setPlan(_ plan: StreamPlan, for kind: AITaskKind) {
        plansByKind[kind] = plan
    }

    func stream(_ task: AITask) async -> Result<AITextStream, AIError> {
        streamCallCount += 1
        streamedTasks.append(task)

        let plan = plansByKind[task.kind]
            ?? (plans.isEmpty ? .fragments([]) : plans.removeFirst())
        switch plan {
        case .fragments(let fragments):
            return .success(AITextStream { continuation in
                for fragment in fragments {
                    continuation.yield(fragment)
                }
                continuation.finish()
            })
        case .failure(let error):
            return .failure(error)
        case .controlled:
            let output = Self.makeTextStream()
            output.continuation.onTermination = { @Sendable termination in
                if case .cancelled = termination {
                    Task { await self.noteStreamCancelled() }
                }
            }
            continuations.append(output.continuation)
            return .success(output.stream)
        }
    }

    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError> {
        .success(())
    }

    func cancelAll() async {
        cancelAllCallCount += 1

        for continuation in continuations {
            continuation.finish(throwing: AIError.cancelled)
        }
        continuations.removeAll()
    }

    private func noteStreamCancelled() {
        cancelledStreamCount += 1
    }

    func yield(_ fragment: String, streamIndex: Int = 0) {
        guard continuations.indices.contains(streamIndex) else {
            return
        }

        continuations[streamIndex].yield(fragment)
    }

    func finish(streamIndex: Int = 0) {
        guard continuations.indices.contains(streamIndex) else {
            return
        }

        let continuation = continuations.remove(at: streamIndex)
        continuation.finish()
    }

    func fail(_ error: Error, streamIndex: Int = 0) {
        guard continuations.indices.contains(streamIndex) else {
            return
        }

        let continuation = continuations.remove(at: streamIndex)
        continuation.finish(throwing: error)
    }

    private static func makeTextStream() -> (stream: AITextStream, continuation: AITextStream.Continuation) {
        var capturedContinuation: AITextStream.Continuation?
        let stream = AITextStream { continuation in
            capturedContinuation = continuation
        }

        guard let continuation = capturedContinuation else {
            preconditionFailure("AITextStream の continuation を作成できませんでした。")
        }
        return (stream, continuation)
    }
}
