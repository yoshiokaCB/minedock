import XCTest
@testable import MinedockKit

@MainActor
final class SearchRerankingSessionTests: XCTestCase {
    func test対象外IDを除外して許可済み候補だけを返す() async {
        let response = """
        {"ranked":[{"id":999,"score":100,"reason":"対象外"},{"id":2,"score":80,"reason":"一致"}]}
        """
        let service = SessionAIServiceMock(plans: [.fragments([response])])
        let session = makeSession(service)

        let outcome = await session.rerank(
            intentText: "認証エラー",
            candidates: issues([1, 2])
        )

        XCTAssertEqual(
            outcome,
            .ranked([RankedIssue(id: 2, score: 80, reason: "一致")])
        )
        XCTAssertEqual(session.phase, .completed(text: response))
    }

    func testスコア範囲外は出力検証失敗として利用不可にする() async {
        let response = #"{"ranked":[{"id":1,"score":101,"reason":"不正"}]}"#
        let service = SessionAIServiceMock(plans: [.fragments([response])])
        let session = makeSession(service)

        let outcome = await session.rerank(intentText: "認証", candidates: issues([1]))

        XCTAssertEqual(outcome, .unavailable(reason: .invalidOutput))
        XCTAssertEqual(session.phase, .completed(text: response))
    }

    func test空ランキングを正常結果として返す() async {
        let response = #"{"ranked":[]}"#
        let service = SessionAIServiceMock(plans: [.fragments([response])])
        let session = makeSession(service)

        let outcome = await session.rerank(intentText: "認証", candidates: issues([1]))

        XCTAssertEqual(outcome, .ranked([]))
        XCTAssertEqual(session.phase, .completed(text: response))
    }

    func testJSON破損は出力検証失敗として利用不可にする() async {
        let service = SessionAIServiceMock(plans: [.fragments(["invalid"])])
        let session = makeSession(service)

        let outcome = await session.rerank(intentText: "認証", candidates: issues([1]))

        XCTAssertEqual(outcome, .unavailable(reason: .invalidOutput))
        XCTAssertEqual(session.phase, .completed(text: "invalid"))
    }

    func test中断は自セッションだけを停止して表示フェーズを待機へ戻す() async {
        let service = SessionAIServiceMock(plans: [.controlled, .controlled])
        let first = makeSession(service)
        let second = makeSession(service)
        let firstTask = Task {
            await first.rerank(intentText: "first", candidates: issues([1]))
        }
        await waitForDiscoveryCondition { await service.streamCallCount == 1 }
        let secondTask = Task {
            await second.rerank(intentText: "second", candidates: issues([2]))
        }
        await waitForDiscoveryCondition { await service.streamCallCount == 2 }

        first.cancel()
        await service.yield(
            #"{"ranked":[{"id":2,"score":90,"reason":"一致"}]}"#,
            streamIndex: 1
        )
        await service.finish(streamIndex: 1)

        let firstOutcome = await firstTask.value
        let secondOutcome = await secondTask.value
        XCTAssertEqual(firstOutcome, .cancelled)
        XCTAssertEqual(
            secondOutcome,
            .ranked([RankedIssue(id: 2, score: 90, reason: "一致")])
        )
        XCTAssertEqual(first.phase, .idle)
        let cancelAllCallCount = await service.cancelAllCallCount
        XCTAssertEqual(cancelAllCallCount, 0)
    }

    func test新しい世代の開始後は古い世代のフェーズ更新を棄却する() async {
        let latestResponse = #"{"ranked":[{"id":2,"score":95,"reason":"最新"}]}"#
        let service = SessionAIServiceMock(
            plans: [.controlled, .fragments([latestResponse])]
        )
        let session = makeSession(service)
        let oldTask = Task {
            await session.rerank(intentText: "old", candidates: issues([1]))
        }
        await waitForDiscoveryCondition { await service.streamCallCount == 1 }

        let latestOutcome = await session.rerank(
            intentText: "latest",
            candidates: issues([2])
        )
        let oldOutcome = await oldTask.value

        XCTAssertEqual(oldOutcome, .cancelled)
        XCTAssertEqual(
            latestOutcome,
            .ranked([RankedIssue(id: 2, score: 95, reason: "最新")])
        )
        XCTAssertEqual(session.phase, .completed(text: latestResponse))
    }

    func test送信フィールドと上限とプロンプト設定を固定する() async {
        let service = SessionAIServiceMock(plans: [.fragments([#"{"ranked":[]}"#])])
        let session = makeSession(service)
        let longSubject = String(
            repeating: "件",
            count: AIInputBudget.searchRerankSubjectMaxCharacters + 1
        )
        let longDescription = String(
            repeating: "説",
            count: AIInputBudget.searchRerankDescriptionMaxCharacters + 1
        )
        let issue = Issue(
            id: 1,
            subject: longSubject,
            description: longDescription,
            status: IssueStatus(id: 1, name: "進行中"),
            assignedTo: User(id: 2, name: "担当者"),
            priorityName: "送信禁止の優先度",
            dueDate: Date(timeIntervalSince1970: 1_700_000_000),
            updatedOn: Date(timeIntervalSince1970: 1_700_000_000),
            journals: [Journal(id: 3, author: nil, notes: "送信禁止の履歴", createdOn: nil)]
        )

        let candidates = [issue] + (2...51).map {
            Issue(id: $0, subject: "#\($0)", description: "説明")
        }
        _ = await session.rerank(intentText: "検索意図", candidates: candidates)

        let task = await service.streamedTasks.first
        XCTAssertEqual(task?.kind, .searchReranking)
        XCTAssertEqual(task?.maxTokens, 4_096)
        XCTAssertEqual(task?.temperature, 0.0)
        XCTAssertTrue(task?.systemPrompt.contains(
            #"{"ranked":[{"id":123,"score":0,"reason":"string"}]}"#
        ) == true)
        XCTAssertTrue(task?.systemPrompt.contains("0から100の整数") == true)
        XCTAssertTrue(task?.systemPrompt.contains("降順") == true)
        XCTAssertTrue(task?.systemPrompt.contains("40字以内") == true)
        XCTAssertTrue(task?.userContent.contains(String(
            longSubject.prefix(AIInputBudget.searchRerankSubjectMaxCharacters)
        )) == true)
        XCTAssertFalse(task?.userContent.contains(longSubject) == true)
        XCTAssertTrue(task?.userContent.contains("候補 1 件を省略") == true)
        XCTAssertTrue(task?.userContent.contains("候補の説明文の後半を省略") == true)
        XCTAssertFalse(task?.userContent.contains("- ID: 51\n") == true)
        XCTAssertFalse(task?.userContent.contains("送信禁止の優先度") == true)
        XCTAssertFalse(task?.userContent.contains("送信禁止の履歴") == true)
    }

    private func makeSession(_ service: SessionAIServiceMock) -> SearchRerankingSession {
        SearchRerankingSession(runner: AIStructuredTaskRunner(service: service))
    }

    private func issues(_ ids: [Int]) -> [Issue] {
        ids.map { Issue(id: $0, subject: "#\($0)", description: "説明") }
    }
}
