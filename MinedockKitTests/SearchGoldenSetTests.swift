import Foundation
import XCTest
@testable import MinedockKit

@MainActor
final class SearchGoldenSetTests: XCTestCase {
    func testFourConfigurationsPreserveOrImproveRelevanceMetrics() async {
        var evaluations: [Configuration: [String: Evaluation]] = [:]

        for configuration in Configuration.all {
            for goldenCase in SearchGoldenSet.cases {
                let execution = await execute(goldenCase, configuration: configuration)
                let evaluation = Evaluation(
                    resultIDs: execution.resultIDs,
                    recall: SearchRelevanceMetrics.recall(
                        expected: goldenCase.expectedIssueIDs,
                        results: execution.resultIDs
                    ),
                    precisionAt5: SearchRelevanceMetrics.precisionAtN(
                        expected: goldenCase.expectedIssueIDs,
                        results: execution.resultIDs,
                        n: 5
                    )
                )
                evaluations[configuration, default: [:]][goldenCase.id] = evaluation

                XCTAssertEqual(
                    Set(execution.candidateQueries),
                    Set(configuration.expandsQueries
                        ? goldenCase.plannedQueries
                        : [goldenCase.query]),
                    "候補取得はクエリ文字列キーで引き当てる: \(goldenCase.id)"
                )
                XCTAssertEqual(
                    execution.candidateQueries.count,
                    configuration.expandsQueries ? goldenCase.plannedQueries.count : 1,
                    "各計画クエリを1回ずつ実行する: \(goldenCase.id)"
                )
            }
        }

        XCTAssertEqual(evaluations.count, Configuration.all.count)
        XCTAssertTrue(evaluations.values.allSatisfy {
            $0.count == SearchGoldenSet.cases.count
        })

        for goldenCase in SearchGoldenSet.cases {
            for reranksResults in [false, true] {
                let withoutExpansion = evaluation(
                    in: evaluations,
                    caseID: goldenCase.id,
                    configuration: Configuration(
                        expandsQueries: false,
                        reranksResults: reranksResults
                    )
                )
                let withExpansion = evaluation(
                    in: evaluations,
                    caseID: goldenCase.id,
                    configuration: Configuration(
                        expandsQueries: true,
                        reranksResults: reranksResults
                    )
                )

                XCTAssertGreaterThanOrEqual(
                    withExpansion.recall,
                    withoutExpansion.recall,
                    "クエリ展開で Recall を悪化させない: \(goldenCase.id)"
                )
            }

            for expandsQueries in [false, true] {
                let withoutReranking = evaluation(
                    in: evaluations,
                    caseID: goldenCase.id,
                    configuration: Configuration(
                        expandsQueries: expandsQueries,
                        reranksResults: false
                    )
                )
                let withReranking = evaluation(
                    in: evaluations,
                    caseID: goldenCase.id,
                    configuration: Configuration(
                        expandsQueries: expandsQueries,
                        reranksResults: true
                    )
                )

                XCTAssertGreaterThanOrEqual(
                    withReranking.precisionAt5,
                    withoutReranking.precisionAt5,
                    "リランキングで Precision@5 を悪化させない: \(goldenCase.id)"
                )
            }
        }
    }

    func testSameCaseAndConfigurationProducesIdenticalOrderTwice() async {
        for configuration in Configuration.all {
            for goldenCase in SearchGoldenSet.cases {
                let first = await execute(goldenCase, configuration: configuration)
                let second = await execute(goldenCase, configuration: configuration)

                XCTAssertEqual(
                    first.resultIDs,
                    second.resultIDs,
                    "同一応答から得る表示順は決定的である: \(goldenCase.id), \(configuration)"
                )
            }
        }
    }

    private func execute(
        _ goldenCase: SearchGoldenCase,
        configuration: Configuration
    ) async -> Execution {
        let planningResponse = Self.encoded(
            PlanningResponse(
                queries: configuration.expandsQueries
                    ? goldenCase.plannedQueries
                    : [goldenCase.query]
            )
        )
        let rerankingPlan: SessionAIServiceMock.StreamPlan = configuration.reranksResults
            ? .fragments([Self.encoded(RerankingResponse(
                ranked: goldenCase.ranking.map {
                    RerankingResponse.Item(
                        id: $0.id,
                        score: $0.score,
                        reason: $0.reason
                    )
                }
            ))])
            : .failure(.disabled)
        let ai = SessionAIServiceMock(plansByKind: [
            .searchPlanning(mode: goldenCase.inputMode): .fragments([planningResponse]),
            .searchReranking: rerankingPlan
        ])

        let redmine = DiscoveryRedmineServiceSpy()
        redmine.candidateResultsByQuery = goldenCase.candidatesByQuery.mapValues {
            .success($0)
        }
        redmine.searchPages = [
            .success(Page(
                items: goldenCase.issuePool,
                offset: 0,
                limit: PageRequest.maxLimit,
                totalCount: goldenCase.issuePool.count
            ))
        ]

        let viewModel = makeViewModel(ai: ai, redmine: redmine)
        viewModel.inputMode = goldenCase.inputMode
        viewModel.queryText = goldenCase.query
        await viewModel.submit()

        XCTAssertEqual(viewModel.runPhase, .idle)
        XCTAssertNil(viewModel.resultsState.error)
        let streamedKinds = await ai.streamedTasks.map(\.kind)
        XCTAssertEqual(
            streamedKinds.filter { $0 == .searchPlanning(mode: goldenCase.inputMode) }.count,
            1
        )
        XCTAssertEqual(streamedKinds.filter { $0 == .searchReranking }.count, 1)
        XCTAssertEqual(redmine.searchCalls.count, 1)

        return Execution(
            resultIDs: viewModel.resultsState.value?.items.map(\.id) ?? [],
            candidateQueries: redmine.candidateCalls.map(\.query)
        )
    }

    private func makeViewModel(
        ai: SessionAIServiceMock,
        redmine: DiscoveryRedmineServiceSpy
    ) -> SearchViewModel {
        let configurationStore = InMemoryAIConfigurationStore(configuration: AIConfiguration(
            isEnabled: true,
            modelId: "golden-set-model",
            region: "ap-northeast-1",
            hasConsentedToExternalTransfer: true
        ))
        let credentialStore = InMemoryAICredentialStore(
            credential: BedrockCredential(
                accessKeyId: "test-access-key",
                secretAccessKey: "test-secret-key",
                sessionToken: nil
            )
        )
        let settings = AISettingsController(
            configurationStore: configurationStore,
            credentialStore: credentialStore,
            aiService: ai
        )

        return SearchViewModel(
            context: RedmineServerContext(
                serverId: ServerID(),
                baseURL: URL(string: "https://redmine.invalid")!,
                contentFormat: .markdown,
                apiKey: "test-api-key"
            ),
            projects: [],
            filterMetadata: IssueFilterMetadata(),
            redmineService: redmine,
            settingsController: settings,
            planningSession: SearchPlanningSession(
                runner: AIStructuredTaskRunner(service: ai)
            ),
            rerankingSession: SearchRerankingSession(
                runner: AIStructuredTaskRunner(service: ai)
            ),
            pageLimit: PageRequest.maxLimit
        )
    }

    private func evaluation(
        in evaluations: [Configuration: [String: Evaluation]],
        caseID: String,
        configuration: Configuration,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Evaluation {
        guard let evaluation = evaluations[configuration]?[caseID] else {
            XCTFail(
                "評価結果が不足している: \(caseID), \(configuration)",
                file: file,
                line: line
            )
            return Evaluation(resultIDs: [], recall: 0, precisionAt5: 0)
        }
        return evaluation
    }

    private static func encoded<Value: Encodable>(_ value: Value) -> String {
        guard
            let data = try? JSONEncoder().encode(value),
            let text = String(data: data, encoding: .utf8)
        else {
            preconditionFailure("ゴールデンセットのAI応答をJSONへ変換できませんでした")
        }
        return text
    }
}

private extension SearchGoldenSetTests {
    struct Configuration: Hashable, CustomStringConvertible {
        let expandsQueries: Bool
        let reranksResults: Bool

        static let all = [
            Configuration(expandsQueries: false, reranksResults: false),
            Configuration(expandsQueries: false, reranksResults: true),
            Configuration(expandsQueries: true, reranksResults: false),
            Configuration(expandsQueries: true, reranksResults: true)
        ]

        var description: String {
            "expansion=\(expandsQueries), reranking=\(reranksResults)"
        }
    }

    struct Evaluation {
        let resultIDs: [Int]
        let recall: Double
        let precisionAt5: Double
    }

    struct Execution {
        let resultIDs: [Int]
        let candidateQueries: [String]
    }

    struct PlanningResponse: Encodable {
        let queries: [String]
    }

    struct RerankingResponse: Encodable {
        struct Item: Encodable {
            let id: Int
            let score: Int
            let reason: String
        }

        let ranked: [Item]
    }
}

extension DiscoveryRedmineServiceSpy {
    /// ゴールデンセット用に、クエリキー応答から固定集合を組み立てる。
    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError> {
        typealias IndexedResult = (
            index: Int,
            query: String,
            result: Result<[IssueSearchCandidate], AppError>
        )

        let indexedResults = await withTaskGroup(
            of: IndexedResult.self,
            returning: [IndexedResult].self
        ) { group in
            for (index, query) in plan.queries.enumerated() {
                group.addTask {
                    let result = await self.searchIssueCandidates(
                        ctx,
                        query: query,
                        projectIdentifier: criteria.projectId.map(String.init),
                        limit: plan.candidateLimitPerQuery,
                        allWords: false
                    )
                    return (index, query, result)
                }
            }

            var completed: [IndexedResult] = []
            for await result in group {
                completed.append(result)
            }
            return completed.sorted { $0.index < $1.index }
        }

        var successfulResults: [QueryCandidateResult] = []
        var failedQueries: [FailedSearchQuery] = []
        for indexedResult in indexedResults {
            switch indexedResult.result {
            case .success(let candidates):
                successfulResults.append(QueryCandidateResult(
                    query: indexedResult.query,
                    candidateIDs: candidates.map(\.id)
                ))
            case .failure(let error):
                failedQueries.append(FailedSearchQuery(
                    query: indexedResult.query,
                    error: error
                ))
            }
        }

        guard !successfulResults.isEmpty else {
            return .failure(
                failedQueries.first?.error
                    ?? .unknown("ゴールデンセットの候補応答がありません")
            )
        }

        let merged = SearchCandidateMerger.merge(
            successfulResults,
            limit: plan.candidatePoolLimit
        )
        let issuePage = await searchIssues(
            ctx,
            criteria: criteria,
            page: .first(limit: plan.candidatePoolLimit)
        )
        guard case .success(let page) = issuePage else {
            if case .failure(let error) = issuePage {
                return .failure(error)
            }
            preconditionFailure("Result に未定義の状態はありません")
        }

        let candidateIDs = Set(merged.orderedIDs)
        let issues = page.items.filter { candidateIDs.contains($0.id) }
        return .success(ExpandedSearchOutcome(
            issues: issues,
            votesByID: merged.votesByID,
            executedQueries: successfulResults.map(\.query),
            failedQueries: failedQueries,
            didTruncateCandidates: merged.didTruncate,
            totalCandidateCount: merged.totalCandidateCount
        ))
    }
}
