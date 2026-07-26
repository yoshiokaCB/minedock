import Foundation

extension AIPromptCatalog {
    /// 入力モードに応じた検索計画を生成する。
    static func searchPlan(_ input: SearchPlanInput) -> AITask {
        AITask(
            kind: .searchPlanning(mode: input.mode),
            systemPrompt: searchPlanSystemPrompt(input),
            userContent: searchPlanUserContent(input),
            maxTokens: 1_024,
            temperature: 0.0
        )
    }

    /// 検索意図に対する候補チケットの関連度順を生成する。
    static func searchReranking(_ input: SearchRerankingInput) -> AITask {
        AITask(
            kind: .searchReranking,
            systemPrompt: """
            あなたは検索意図とRedmineチケット候補の関連度を判定するアシスタントです。
            \(searchStructuredOutputInstruction)
            次のスキーマを厳守してください:
            {"ranked":[{"id":123,"score":0,"reason":"string"}]}
            score は0から100の整数とし、score の降順に並べてください。
            reason は40字以内にしてください。
            """,
            userContent: searchRerankingUserContent(input),
            maxTokens: 4_096,
            temperature: 0.0
        )
    }

    private static func searchPlanSystemPrompt(_ input: SearchPlanInput) -> String {
        switch input.mode {
        case .naturalLanguage:
            return """
            あなたは自然文をRedmineの検索計画へ変換するアシスタントです。
            \(searchStructuredOutputInstruction)
            次のスキーマを厳守してください:
            {"queries":["string"],"keywords":["string"],"project":"string|null","status":"open|closed|any|ステータス名","assignee":"me|氏名|null","created_from":"yyyy-MM-dd|null","created_to":"yyyy-MM-dd|null","updated_from":"yyyy-MM-dd|null","updated_to":"yyyy-MM-dd|null"}
            相対日付は提供された基準日を使って絶対日付へ変換してください。
            確信を持てないフィルタ条件は推測せず null にしてください。
            \(searchQueryExpansionInstruction(input))
            """
        case .keyword:
            return """
            あなたは入力されたキーワードからRedmineの検索クエリ候補を生成するアシスタントです。
            \(searchStructuredOutputInstruction)
            次のスキーマを厳守してください:
            {"queries":["string"]}
            queries 以外のフィルタ・条件フィールドは絶対に出力しないでください。
            \(searchQueryExpansionInstruction(input))
            """
        }
    }

    private static func searchPlanUserContent(_ input: SearchPlanInput) -> String {
        let omission = input.didTruncateQuery
            ? "注意: 入力上限に合わせるため、検索文の後半を省略しています。省略された内容がある前提で解釈してください。"
            : "省略なし。"

        switch input.mode {
        case .naturalLanguage:
            return """
            以下の検索文を解釈し、検索計画を生成してください。
            \(omission)

            基準日: \(searchDateOnlyString(input.referenceDate))
            検索文:
            \(input.query)
            """
        case .keyword:
            return """
            以下の検索文から検索クエリ候補を生成してください。
            \(omission)

            検索文:
            \(input.query)
            """
        }
    }

    private static func searchQueryExpansionInstruction(_ input: SearchPlanInput) -> String {
        """
        クエリ候補には同義語と、英語・日本語双方の表記バリエーションを含めてください。
        観点や検索意図が重複するクエリは生成しないでください。
        queries は最大 \(input.maxQueryCount) 本、各クエリは \(input.maxQueryCharacters) 文字以内にしてください。
        1 本のクエリ内の語は AND として評価されます。OR に相当する代替表現は必ず別のクエリとして queries に追加し、1 本のクエリ内に OR を記述しないでください。
        """
    }

    private static var searchStructuredOutputInstruction: String {
        "JSON のみを出力し、前後の説明文やコードフェンスを付けないでください。"
    }

    private static func searchRerankingUserContent(_ input: SearchRerankingInput) -> String {
        """
        以下の検索意図に対して候補チケットを関連度順に並べてください。
        \(searchRerankingOmissionBlock(input))

        検索意図:
        \(input.intentText)

        候補:
        \(searchRerankingCandidateBlock(input.candidates))
        """
    }

    private static func searchRerankingOmissionBlock(_ input: SearchRerankingInput) -> String {
        var notices: [String] = []
        if input.omittedCandidateCount > 0 {
            notices.append("候補 \(input.omittedCandidateCount) 件を省略しています。")
        }
        if input.candidates.contains(where: \.didTruncateDescription) {
            notices.append("候補の説明文の後半を省略しています。")
        }
        guard !notices.isEmpty else { return "省略なし。" }
        return "注意: 入力上限に合わせるため、\(notices.joined(separator: " ")) 省略された内容がある前提で判定してください。"
    }

    private static func searchRerankingCandidateBlock(
        _ candidates: [SearchRerankCandidate]
    ) -> String {
        guard !candidates.isEmpty else { return "（なし）" }
        return candidates.map {
            """
            - ID: \($0.id)
              件名: \($0.subject)
              説明冒頭: \($0.descriptionExcerpt.isEmpty ? "（なし）" : $0.descriptionExcerpt)
              ステータス: \($0.statusName ?? "不明")
              担当者: \($0.assigneeName ?? "未設定")
              更新日: \(searchRerankingDateString($0.updatedOn))
            """
        }.joined(separator: "\n")
    }

    private static func searchRerankingDateString(_ date: Date?) -> String {
        guard let date else { return "不明" }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func searchDateOnlyString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
