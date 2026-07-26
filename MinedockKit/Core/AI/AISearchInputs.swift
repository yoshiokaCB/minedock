import Foundation

/// 検索計画の生成に送信する最小入力。
struct SearchPlanInput: Equatable {
    let query: String
    let mode: SearchInputMode
    let referenceDate: Date
    let maxQueryCount: Int
    let maxQueryCharacters: Int
    let didTruncateQuery: Bool

    init(query: String, mode: SearchInputMode, referenceDate: Date) {
        self.query = String(query.prefix(AIInputBudget.searchQueryMaxCharacters))
        self.mode = mode
        self.referenceDate = referenceDate
        self.maxQueryCount = AIInputBudget.searchQueryCandidateMaxCount
        self.maxQueryCharacters = AIInputBudget.candidateSearchQueryMaxCharacters
        self.didTruncateQuery = query.count > AIInputBudget.searchQueryMaxCharacters
    }
}

/// 検索リランキングへ送信する、チケットの限定済みフィールド。
struct SearchRerankCandidate: Equatable {
    let id: Int
    let subject: String
    let descriptionExcerpt: String
    let didTruncateDescription: Bool
    let statusName: String?
    let assigneeName: String?
    let updatedOn: Date?

    init(
        id: Int,
        subject: String,
        descriptionExcerpt: String,
        statusName: String?,
        assigneeName: String?,
        updatedOn: Date?
    ) {
        self.id = id
        self.subject = String(subject.prefix(AIInputBudget.searchRerankSubjectMaxCharacters))
        self.descriptionExcerpt = String(
            descriptionExcerpt.prefix(AIInputBudget.searchRerankDescriptionMaxCharacters)
        )
        self.didTruncateDescription =
            descriptionExcerpt.count > AIInputBudget.searchRerankDescriptionMaxCharacters
        self.statusName = statusName
        self.assigneeName = assigneeName
        self.updatedOn = updatedOn
    }
}

/// 検索意図と候補を上限内に収めたリランキング入力。
struct SearchRerankingInput: Equatable {
    let intentText: String
    let candidates: [SearchRerankCandidate]
    let omittedCandidateCount: Int

    init(intentText: String, candidates: [SearchRerankCandidate]) {
        self.intentText = String(intentText.prefix(AIInputBudget.searchQueryMaxCharacters))
        self.candidates = Array(candidates.prefix(AIInputBudget.searchRerankCandidateMaxCount))
        self.omittedCandidateCount = max(
            0,
            candidates.count - AIInputBudget.searchRerankCandidateMaxCount
        )
    }
}
