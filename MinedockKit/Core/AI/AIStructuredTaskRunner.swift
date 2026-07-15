import Foundation

/// 構造化出力タスクのストリームを蓄積して応答全文を返す。
struct AIStructuredTaskRunner: Sendable {
    let service: AIService

    func runAccumulating(_ task: AITask) async -> Result<String, AIError> {
        guard !Task.isCancelled else { return .failure(.cancelled) }

        let streamResult = await service.stream(task)
        guard !Task.isCancelled else { return .failure(.cancelled) }
        guard case .success(let stream) = streamResult else {
            if case .failure(let error) = streamResult { return .failure(error) }
            return .failure(.unknown("AI ストリームを開始できませんでした"))
        }

        do {
            var response = ""
            for try await fragment in stream {
                try Task.checkCancellation()
                response += fragment
            }
            try Task.checkCancellation()
            return .success(response)
        } catch let error as AIError {
            return .failure(Task.isCancelled ? .cancelled : error)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(Task.isCancelled ? .cancelled : .unknown(String(describing: error)))
        }
    }
}
