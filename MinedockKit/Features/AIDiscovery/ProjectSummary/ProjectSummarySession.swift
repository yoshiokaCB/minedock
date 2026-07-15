import Combine
import Foundation

@MainActor
final class ProjectSummarySession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle
    @Published private(set) var aggregateState: LoadState<ProjectIssueAggregate> = .idle
    @Published private(set) var validationMessage: String?

    private let context: RedmineServerContext
    private let project: Project
    private let redmineService: RedmineService
    private let service: AIService
    private var activeRunID: UUID?
    private var streamTask: Task<Void, Never>?

    init(
        context: RedmineServerContext,
        project: Project,
        redmineService: RedmineService,
        service: AIService
    ) {
        self.context = context
        self.project = project
        self.redmineService = redmineService
        self.service = service
    }

    func run() async {
        validationMessage = nil
        cancelActiveRequest()
        let runID = UUID()
        activeRunID = runID
        aggregateState = .loading
        phase = .idle

        let driver = Task { [weak self] in
            guard let self else { return }
            let aggregateResult = await self.redmineService.loadProjectIssueAggregate(
                self.context,
                project: self.project
            )
            guard self.isCurrentRun(runID) else { return }

            switch aggregateResult {
            case .failure(let error):
                self.aggregateState = .error(error)
                self.activeRunID = nil
                self.streamTask = nil
            case .success(let aggregate):
                self.aggregateState = .loaded(aggregate)
                guard !aggregate.isEmpty else {
                    self.activeRunID = nil
                    self.streamTask = nil
                    self.validationMessage = "サマリー対象のチケットがありません。"
                    return
                }
                await self.streamSummary(aggregate, runID: runID)
            }
        }
        streamTask = driver
        await driver.value
    }

    func cancel() {
        cancelActiveRequest()
        phase = .idle
        aggregateState = .idle
        validationMessage = nil
    }

    private func streamSummary(_ aggregate: ProjectIssueAggregate, runID: UUID) async {
        phase = .streaming(partial: "")
        let input = ProjectSummaryInput(
            projectName: aggregate.projectName,
            totalIssueCount: aggregate.totalIssueCount,
            statusDistribution: aggregate.statusDistribution,
            recentIssues: aggregate.recentIssues,
            highPriorityOpenIssues: aggregate.highPriorityOpenIssues
        )
        let streamResult = await service.stream(AIPromptCatalog.projectSummary(input))
        guard isCurrentRun(runID) else { return }
        switch streamResult {
        case .failure(let error):
            finish(runID: runID, phase: .failed(error))
        case .success(let stream):
            await consume(stream, runID: runID)
        }
    }

    private func consume(_ stream: AITextStream, runID: UUID) async {
        var accumulated = ""
        do {
            for try await fragment in stream {
                guard isCurrentRun(runID) else { return }
                accumulated += fragment
                phase = .streaming(partial: accumulated)
            }
            finish(runID: runID, phase: .completed(text: accumulated))
        } catch {
            guard isCurrentRun(runID) else { return }
            if let aiError = error as? AIError, aiError == .cancelled {
                finish(runID: runID, phase: .idle)
            } else {
                finish(runID: runID, phase: .failed(Self.mapError(error)))
            }
        }
    }

    private func finish(runID: UUID, phase newPhase: AIResponsePhase) {
        guard isCurrentRun(runID) else { return }
        activeRunID = nil
        streamTask = nil
        phase = newPhase
    }

    /// 自 run の駆動 Task だけを中断し、他セッションや AIService 全体には触れない。
    private func cancelActiveRequest() {
        activeRunID = nil
        streamTask?.cancel()
        streamTask = nil
    }

    private func isCurrentRun(_ runID: UUID) -> Bool { activeRunID == runID }

    private static func mapError(_ error: Error) -> AIError {
        (error as? AIError) ?? .unknown(String(describing: error))
    }
}

