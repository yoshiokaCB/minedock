import Foundation

extension AIPromptCatalog {
    static func searchInterpretation(_ input: SearchInterpretationInput) -> AITask {
        let omission = input.didTruncateQuery
            ? "注意: 入力上限に合わせるため、検索文の後半を省略しています。省略された内容がある前提で解釈してください。"
            : "省略なし。"
        return AITask(
            kind: .searchInterpretation,
            systemPrompt: """
            あなたは自然文をRedmineの検索条件へ変換するアシスタントです。
            \(structuredOutputInstruction)
            次のスキーマを厳守してください:
            {"keywords":["string"],"project":"string|null","status":"open|closed|any|ステータス名","assignee":"me|氏名|null","created_from":"yyyy-MM-dd|null","created_to":"yyyy-MM-dd|null","updated_from":"yyyy-MM-dd|null","updated_to":"yyyy-MM-dd|null"}
            相対日付は基準日を使って絶対日付へ変換してください。
            """,
            userContent: """
            以下の検索文を解釈してください。
            \(omission)

            基準日: \(dateOnlyString(input.referenceDate))
            検索文:
            \(input.query)
            """,
            maxTokens: 1_024,
            temperature: 0.0
        )
    }

    static func relatedIssuesRanking(_ input: RelatedRankingInput) -> AITask {
        AITask(
            kind: .relatedIssuesRanking,
            systemPrompt: """
            あなたは表示中のRedmineチケットと候補の関連度を判定するアシスタントです。
            \(structuredOutputInstruction)
            候補の説明は全文ではなく抜粋です。抜粋から確認できる範囲だけで判定してください。
            次のスキーマを厳守してください:
            {"ranked":[{"id":123,"score":0,"reason":"string"}]}
            score は0から100の整数とし、関連度の高い順に並べてください。
            """,
            userContent: rankingContent(input),
            maxTokens: 1_024,
            temperature: 0.0
        )
    }

    static func duplicateDetection(_ input: DuplicateDetectionInput) -> AITask {
        AITask(
            kind: .duplicateDetection,
            systemPrompt: """
            あなたはRedmineの起票ドラフトと既存候補の重複可能性を判定するアシスタントです。
            \(structuredOutputInstruction)
            候補の説明は全文ではなく抜粋です。抜粋から確認できる範囲だけで判定してください。
            次のスキーマを厳守してください:
            {"duplicates":[{"id":123,"confidence":"high|medium|low","reason":"string"}]}
            重複候補がなければ duplicates を空配列にしてください。
            """,
            userContent: duplicateContent(input),
            maxTokens: 1_024,
            temperature: 0.0
        )
    }

    static func projectSummary(_ input: ProjectSummaryInput) -> AITask {
        AITask(
            kind: .projectSummary,
            systemPrompt: """
            あなたはRedmineプロジェクトの現状を簡潔に要約するアシスタントです。
            対象チケット群の主たる言語に追従して出力してください。
            集約から確認できる事実だけを使い、ステータス分布、最近の活動、優先度の高い未解決事項を整理してください。
            ステータス分布は最新100件を上限とした母集団に基づく点を考慮してください。
            """,
            userContent: projectSummaryContent(input),
            maxTokens: 2_048,
            temperature: 0.2
        )
    }

    private static var structuredOutputInstruction: String {
        "JSON のみを出力し、前後の説明文やコードフェンスを付けないでください。"
    }

    private static func rankingContent(_ input: RelatedRankingInput) -> String {
        """
        以下の対象チケットと候補を比較してください。
        \(discoveryOmissionBlock(
            omittedCandidateCount: input.omittedCandidateCount,
            didTruncateDescription: input.didTruncateDescription,
            candidates: input.candidates
        ))

        対象件名:
        \(input.targetSubject)

        対象説明:
        \(input.targetDescription.isEmpty ? "（なし）" : input.targetDescription)

        候補:
        \(candidateBlock(input.candidates))
        """
    }

    private static func duplicateContent(_ input: DuplicateDetectionInput) -> String {
        """
        以下の起票ドラフトと候補を比較してください。
        \(discoveryOmissionBlock(
            omittedCandidateCount: input.omittedCandidateCount,
            didTruncateDescription: input.didTruncateDescription,
            candidates: input.candidates
        ))

        ドラフト件名:
        \(input.draftSubject)

        ドラフト説明:
        \(input.draftDescription.isEmpty ? "（なし）" : input.draftDescription)

        候補:
        \(candidateBlock(input.candidates))
        """
    }

    private static func projectSummaryContent(_ input: ProjectSummaryInput) -> String {
        var notices: [String] = []
        if input.omittedRecentIssueCount > 0 {
            notices.append("最近のチケット \(input.omittedRecentIssueCount) 件を省略しています。")
        }
        if input.omittedHighPriorityIssueCount > 0 {
            notices.append("優先度上位の未解決チケット \(input.omittedHighPriorityIssueCount) 件を省略しています。")
        }
        let omission = notices.isEmpty
            ? "省略なし。"
            : "注意: 入力上限に合わせるため、\(notices.joined(separator: " ")) 省略された内容がある前提で要約してください。"

        return """
        以下のプロジェクト集約を要約してください。
        \(omission)

        プロジェクト名: \(input.projectName)
        総チケット数: \(input.totalIssueCount)

        ステータス分布:
        \(input.statusDistribution.map { "- \($0.statusName): \($0.count)" }.joined(separator: "\n"))

        最近の活動:
        \(digestBlock(input.recentIssues))

        優先度上位の未解決チケット:
        \(digestBlock(input.highPriorityOpenIssues))
        """
    }

    private static func discoveryOmissionBlock(
        omittedCandidateCount: Int,
        didTruncateDescription: Bool,
        candidates: [DiscoveryCandidate]
    ) -> String {
        var notices: [String] = []
        if omittedCandidateCount > 0 {
            notices.append("候補 \(omittedCandidateCount) 件を省略しています。")
        }
        if didTruncateDescription {
            notices.append("説明文の後半を省略しています。")
        }
        if candidates.contains(where: \.didTruncateExcerpt) {
            notices.append("候補の抜粋の後半を省略しています。")
        }
        guard !notices.isEmpty else { return "省略なし。" }
        return "注意: 入力上限に合わせるため、\(notices.joined(separator: " ")) 省略された内容がある前提で判定してください。"
    }

    private static func candidateBlock(_ candidates: [DiscoveryCandidate]) -> String {
        guard !candidates.isEmpty else { return "（なし）" }
        return candidates.map {
            "- ID: \($0.id)\n  件名: \($0.title)\n  説明抜粋: \($0.excerpt.isEmpty ? "（なし）" : $0.excerpt)"
        }.joined(separator: "\n")
    }

    private static func digestBlock(_ digests: [AggregateIssueDigest]) -> String {
        guard !digests.isEmpty else { return "（なし）" }
        return digests.map {
            "- #\($0.id) \($0.subject) / \($0.statusName) / \(iso8601String($0.updatedOn))"
        }.joined(separator: "\n")
    }

    private static func dateOnlyString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func iso8601String(_ date: Date?) -> String {
        guard let date else { return "不明" }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
