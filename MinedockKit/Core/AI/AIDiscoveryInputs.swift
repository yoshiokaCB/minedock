import Foundation

/// 自然文検索の解釈に送信する最小入力。
struct SearchInterpretationInput: Equatable {
    let query: String
    let referenceDate: Date
    let didTruncateQuery: Bool

    init(query: String, referenceDate: Date) {
        self.query = String(query.prefix(AIInputBudget.searchQueryMaxCharacters))
        self.referenceDate = referenceDate
        self.didTruncateQuery = query.count > AIInputBudget.searchQueryMaxCharacters
    }
}

/// 関連度・重複判定に送信する軽量候補。
struct DiscoveryCandidate: Equatable {
    let id: Int
    let title: String
    let excerpt: String
    let didTruncateExcerpt: Bool

    init(id: Int, title: String, excerpt: String) {
        self.id = id
        self.title = title
        self.excerpt = String(excerpt.prefix(AIInputBudget.discoveryExcerptMaxCharacters))
        self.didTruncateExcerpt = excerpt.count > AIInputBudget.discoveryExcerptMaxCharacters
    }
}

/// 関連チケットのランク付けに送信する最小入力。
struct RelatedRankingInput: Equatable {
    let targetSubject: String
    let targetDescription: String
    let candidates: [DiscoveryCandidate]
    let omittedCandidateCount: Int
    let didTruncateDescription: Bool

    init(targetSubject: String, targetDescription: String, candidates: [DiscoveryCandidate]) {
        self.targetSubject = targetSubject
        self.targetDescription = String(
            targetDescription.prefix(AIInputBudget.discoveryDescriptionMaxCharacters)
        )
        self.candidates = Array(candidates.prefix(AIInputBudget.discoveryCandidateMaxCount))
        self.omittedCandidateCount = max(0, candidates.count - AIInputBudget.discoveryCandidateMaxCount)
        self.didTruncateDescription = targetDescription.count > AIInputBudget.discoveryDescriptionMaxCharacters
    }
}

/// 起票ドラフトの重複判定に送信する最小入力。
struct DuplicateDetectionInput: Equatable {
    let draftSubject: String
    let draftDescription: String
    let candidates: [DiscoveryCandidate]
    let omittedCandidateCount: Int
    let didTruncateDescription: Bool

    init(draftSubject: String, draftDescription: String, candidates: [DiscoveryCandidate]) {
        self.draftSubject = draftSubject
        self.draftDescription = String(
            draftDescription.prefix(AIInputBudget.discoveryDescriptionMaxCharacters)
        )
        self.candidates = Array(candidates.prefix(AIInputBudget.discoveryCandidateMaxCount))
        self.omittedCandidateCount = max(0, candidates.count - AIInputBudget.discoveryCandidateMaxCount)
        self.didTruncateDescription = draftDescription.count > AIInputBudget.discoveryDescriptionMaxCharacters
    }
}

/// プロジェクトサマリーに送信する集約済みの入力。
struct ProjectSummaryInput: Equatable {
    let projectName: String
    let totalIssueCount: Int
    let statusDistribution: [StatusCount]
    let recentIssues: [AggregateIssueDigest]
    let highPriorityOpenIssues: [AggregateIssueDigest]
    let omittedRecentIssueCount: Int
    let omittedHighPriorityIssueCount: Int

    init(
        projectName: String,
        totalIssueCount: Int,
        statusDistribution: [StatusCount],
        recentIssues: [AggregateIssueDigest],
        highPriorityOpenIssues: [AggregateIssueDigest]
    ) {
        self.projectName = projectName
        self.totalIssueCount = totalIssueCount
        self.statusDistribution = statusDistribution
        self.recentIssues = Array(recentIssues.prefix(AIInputBudget.projectRecentIssueMaxCount))
        self.highPriorityOpenIssues = Array(
            highPriorityOpenIssues.prefix(AIInputBudget.projectHighPriorityIssueMaxCount)
        )
        self.omittedRecentIssueCount = max(
            0,
            recentIssues.count - AIInputBudget.projectRecentIssueMaxCount
        )
        self.omittedHighPriorityIssueCount = max(
            0,
            highPriorityOpenIssues.count - AIInputBudget.projectHighPriorityIssueMaxCount
        )
    }
}
