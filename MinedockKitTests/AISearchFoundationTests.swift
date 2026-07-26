import XCTest
@testable import MinedockKit

final class AISearchFoundationTests: XCTestCase {
    func testSearchInputModesAreStringBackedHashableValues() {
        XCTAssertEqual(SearchInputMode.naturalLanguage.rawValue, "naturalLanguage")
        XCTAssertEqual(SearchInputMode.keyword.rawValue, "keyword")
        XCTAssertEqual(Set(SearchInputMode.allCases), [.naturalLanguage, .keyword])
        XCTAssertEqual(SearchInputMode.keyword.id, "keyword")
    }

    func testSearchInputBudgetConstants() {
        XCTAssertEqual(AIInputBudget.searchQueryCandidateMaxCount, 5)
        XCTAssertEqual(AIInputBudget.searchRerankCandidateMaxCount, 50)
        XCTAssertEqual(AIInputBudget.searchRerankSubjectMaxCharacters, 200)
        XCTAssertEqual(AIInputBudget.searchRerankDescriptionMaxCharacters, 200)
        XCTAssertEqual(AIInputBudget.candidateSearchQueryMaxCharacters, 200)
    }

    func testSearchTaskKindsAreHashable() {
        let kinds: Set<AITaskKind> = [
            .searchPlanning(mode: .naturalLanguage),
            .searchPlanning(mode: .keyword),
            .searchReranking
        ]

        XCTAssertEqual(kinds.count, 3)
        XCTAssertTrue(kinds.contains(.searchPlanning(mode: .naturalLanguage)))
        XCTAssertTrue(kinds.contains(.searchPlanning(mode: .keyword)))
        XCTAssertTrue(kinds.contains(.searchReranking))
    }

    func testSessionAIServiceMockUsesTaskKindPlanBeforeFIFOFallback() async throws {
        let service = SessionAIServiceMock(
            plans: [.fragments(["fifo"])],
            plansByKind: [
                .searchPlanning(mode: .keyword): .fragments(["keyed"])
            ]
        )

        let keyedText = try await streamedText(
            from: service,
            kind: .searchPlanning(mode: .keyword)
        )
        let fallbackText = try await streamedText(from: service, kind: .searchReranking)

        XCTAssertEqual(keyedText, "keyed")
        XCTAssertEqual(fallbackText, "fifo")
    }

    func testSessionAIServiceMockCanSetTaskKindPlan() async throws {
        let service = SessionAIServiceMock()
        await service.setPlan(.fragments(["reranked"]), for: .searchReranking)

        let text = try await streamedText(from: service, kind: .searchReranking)

        XCTAssertEqual(text, "reranked")
    }

    private func streamedText(
        from service: SessionAIServiceMock,
        kind: AITaskKind
    ) async throws -> String {
        let task = AITask(
            kind: kind,
            systemPrompt: "",
            userContent: "",
            maxTokens: 1,
            temperature: 0
        )
        let result = await service.stream(task)
        let stream = try result.get()
        var text = ""
        for try await fragment in stream {
            text += fragment
        }
        return text
    }
}
