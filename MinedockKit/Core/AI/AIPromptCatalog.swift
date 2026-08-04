import Foundation

/// 要約入力（呼び出し側が Issue から明示的に抽出して渡す）。
struct IssueSummaryInput: Equatable {
    let subject: String
    let description: String
    let journals: [JournalExcerpt]
}

struct UpdateSummaryInput: Equatable {
    let subject: String
    let journals: [JournalExcerpt]
}

struct JournalExcerpt: Equatable {
    let authorName: String?
    let createdOn: Date?
    let notes: String
}

/// 要約系プロンプトへ入れる明示入力の文字数を制限する。
struct AIInputBudget: Equatable {
    static let defaultMaxCharacters = 40_000
    static let searchQueryMaxCharacters = 2_000
    /// AI 入力予算とは別に、URI の長大化による HTTP 414 を避ける Redmine 検索 q パラメータ用の短い上限。
    /// 展開クエリ 1 本あたりの文字数上限にもこの値を再利用する（同じ q パラメータに載るため）。
    static let candidateSearchQueryMaxCharacters = 200
    /// AI に生成させる展開クエリの最大本数。並列 fan-out の同時実行数でもある。
    static let searchQueryCandidateMaxCount = 5
    /// リランキングへ送る候補の最大件数。超過分は Redmine 順のまま末尾に残す。
    static let searchRerankCandidateMaxCount = 50
    static let searchRerankSubjectMaxCharacters = 200
    static let searchRerankDescriptionMaxCharacters = 200
    static let discoveryDescriptionMaxCharacters = 4_000
    static let discoveryCandidateMaxCount = 20
    static let discoveryExcerptMaxCharacters = 300
    static let projectRecentIssueMaxCount = 20
    static let projectHighPriorityIssueMaxCount = 15

    let maxCharacters: Int

    init(maxCharacters: Int = AIInputBudget.defaultMaxCharacters) {
        self.maxCharacters = max(0, maxCharacters)
    }

    func apply(subject: String, description: String, journals: [JournalExcerpt]) -> AIInputBudgetResult {
        var remaining = max(0, maxCharacters - subject.count)
        var budgetedDescription = description
        var truncatedDescription = false

        if budgetedDescription.count > remaining {
            budgetedDescription = String(budgetedDescription.prefix(max(0, remaining)))
            truncatedDescription = !description.isEmpty
            remaining = 0
        } else {
            remaining -= budgetedDescription.count
        }

        var selectedJournals: [JournalExcerpt] = []
        for journal in journals.reversed() {
            let separatorCost = selectedJournals.isEmpty ? 0 : 2
            let journalCost = journal.promptBlock.count + separatorCost
            guard journalCost <= remaining else {
                break
            }
            selectedJournals.insert(journal, at: 0)
            remaining -= journalCost
        }

        return AIInputBudgetResult(
            subject: subject,
            description: budgetedDescription,
            journals: selectedJournals,
            omittedJournalCount: journals.count - selectedJournals.count,
            truncatedDescription: truncatedDescription
        )
    }
}

struct AIInputBudgetResult: Equatable {
    let subject: String
    let description: String
    let journals: [JournalExcerpt]
    let omittedJournalCount: Int
    let truncatedDescription: Bool

    var didOmitInput: Bool {
        omittedJournalCount > 0 || truncatedDescription
    }

    var omissionNotice: String? {
        guard didOmitInput else {
            return nil
        }

        var notices: [String] = []
        if omittedJournalCount > 0 {
            notices.append("入力上限に合わせるため、古いジャーナル \(omittedJournalCount) 件を省略しています。")
        }
        if truncatedDescription {
            notices.append("入力上限に合わせるため、説明文の後半を省略しています。")
        }
        return notices.joined(separator: " ")
    }
}

enum AIPromptCatalog {
    private static let languageInstruction = "原文の主たる言語に追従して出力してください。"
    private static let editMaxTokens = 4_096
    private static let summaryMaxTokens = 2_048
    private static let draftMaxTokens = 2_048

    static func proofread(text: String) -> AITask {
        AITask(
            kind: .proofread,
            systemPrompt: """
            あなたはチケット本文やコメントの校正を支援するアシスタントです。
            \(languageInstruction)
            誤字脱字、助詞、表記ゆれを自然に修正し、意味や情報量は変えないでください。
            修正後の本文だけを出力してください。
            """,
            userContent: """
            以下の原文を校正してください。

            原文:
            \(text)
            """,
            maxTokens: editMaxTokens,
            temperature: 0.1
        )
    }

    static func rewrite(text: String, style: RewriteStyle) -> AITask {
        AITask(
            kind: .rewrite(style: style),
            systemPrompt: """
            あなたはチケット本文やコメントの文体調整を支援するアシスタントです。
            \(languageInstruction)
            \(rewriteInstruction(for: style))
            原文にない事実は追加せず、調整後の本文だけを出力してください。
            """,
            userContent: """
            以下の原文を書き換えてください。

            原文:
            \(text)
            """,
            maxTokens: editMaxTokens,
            temperature: 0.3
        )
    }

    static func paraphrase(text: String) -> AITask {
        AITask(
            kind: .paraphrase,
            systemPrompt: """
            あなたはチケット本文やコメントの言い換えを支援するアシスタントです。
            \(languageInstruction)
            原文の意図と事実関係を保ったまま、読みやすい別表現にしてください。
            言い換え後の本文だけを出力してください。
            """,
            userContent: """
            以下の原文を言い換えてください。

            原文:
            \(text)
            """,
            maxTokens: editMaxTokens,
            temperature: 0.4
        )
    }

    static func issueSummary(
        _ input: IssueSummaryInput,
        budget: AIInputBudget = AIInputBudget()
    ) -> AITask {
        let budgeted = budget.apply(
            subject: input.subject,
            description: input.description,
            journals: input.journals
        )

        return AITask(
            kind: .issueSummary,
            systemPrompt: """
            あなたはRedmineチケットの内容を簡潔に要約するアシスタントです。
            \(languageInstruction)
            件名、説明文、ジャーナルから確認できる事実だけを使って、現状・論点・次のアクションが分かる要約を作ってください。
            """,
            userContent: issueSummaryContent(from: budgeted),
            maxTokens: summaryMaxTokens,
            temperature: 0.2
        )
    }

    static func updateSummary(
        _ input: UpdateSummaryInput,
        budget: AIInputBudget = AIInputBudget()
    ) -> AITask {
        let budgeted = budget.apply(
            subject: input.subject,
            description: "",
            journals: input.journals
        )

        return AITask(
            kind: .updateSummary,
            systemPrompt: """
            あなたはRedmineチケットの更新差分を要約するアシスタントです。
            \(languageInstruction)
            対象ジャーナルから確認できる変更点、決定事項、未解決事項を短く整理してください。
            """,
            userContent: updateSummaryContent(from: budgeted),
            maxTokens: summaryMaxTokens,
            temperature: 0.2
        )
    }

    static func issueDraft(brief: String) -> AITask {
        AITask(
            kind: .issueDraft,
            systemPrompt: """
            あなたはRedmineの新規チケット下書きを作るアシスタントです。
            \(languageInstruction)
            ユーザーの短い記述から、件名と説明文の下書きを作ってください。
            出力形式は厳守してください。1行目は `件名: ...`、次の行に区切り `---`、以降に説明文(背景・やること・完了条件)を書いてください。
            """,
            userContent: """
            以下の短い記述からチケット下書きを作ってください。

            記述:
            \(brief)
            """,
            maxTokens: draftMaxTokens,
            temperature: 0.4
        )
    }

    private static func rewriteInstruction(for style: RewriteStyle) -> String {
        switch style {
        case .polite:
            return "丁寧で相手に配慮した文体に整えてください。"
        case .concise:
            return "冗長な表現を削り、簡潔で要点が伝わる文体に整えてください。"
        }
    }

    private static func issueSummaryContent(from input: AIInputBudgetResult) -> String {
        """
        以下のチケットを要約してください。
        \(omissionBlock(input.omissionNotice))

        件名:
        \(input.subject)

        説明文:
        \(emptyPlaceholder(input.description))

        ジャーナル:
        \(journalsBlock(input.journals))
        """
    }

    private static func updateSummaryContent(from input: AIInputBudgetResult) -> String {
        """
        以下のチケット更新を要約してください。
        \(omissionBlock(input.omissionNotice))

        件名:
        \(input.subject)

        対象ジャーナル:
        \(journalsBlock(input.journals))
        """
    }

    private static func omissionBlock(_ notice: String?) -> String {
        guard let notice else {
            return "省略なし。"
        }
        return "注意: \(notice) 省略された内容がある前提で、確認できる範囲だけを要約してください。"
    }

    private static func emptyPlaceholder(_ text: String) -> String {
        text.isEmpty ? "（なし）" : text
    }

    private static func journalsBlock(_ journals: [JournalExcerpt]) -> String {
        guard !journals.isEmpty else {
            return "（なし）"
        }
        return journals.map(\.promptBlock).joined(separator: "\n\n")
    }
}

private extension JournalExcerpt {
    var promptBlock: String {
        let author = authorName.flatMap { $0.isEmpty ? nil : $0 } ?? "不明"

        return """
        - 作成者: \(author)
          作成日時: \(Self.format(createdOn))
          本文:
        \(notes.isEmpty ? "（なし）" : notes)
        """
    }

    static func format(_ date: Date?) -> String {
        guard let date else {
            return "不明"
        }

        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
