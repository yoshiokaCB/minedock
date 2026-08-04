import Foundation

enum RewriteStyle: String, CaseIterable, Hashable {
    case polite    // 丁寧
    case concise   // 簡潔
}

/// AI タスク種別。フェーズ2-3 で case を追加して拡張する。
enum AITaskKind: Hashable {
    case proofread                     // 誤字脱字修正（3.2）
    case rewrite(style: RewriteStyle)  // 文体調整（3.3）
    case paraphrase                    // 言い換え（3.4）
    case issueSummary                  // チケット要約（5.2）
    case updateSummary                 // 更新差分要約（6.2）
    case issueDraft                    // 作成支援（7.2）
    case searchPlanning(mode: SearchInputMode) // 検索条件の解釈とクエリ展開
    case searchReranking               // 検索候補を関連度順に並べ替え
    case relatedIssuesRanking          // 関連チケット候補をランク付け
    case duplicateDetection            // 起票前の重複候補を判定
    case projectSummary                // プロジェクト集約を要約
}

/// 1 回のテキスト生成タスク（プロンプト構築済み・自己完結）。
struct AITask: Equatable {
    let kind: AITaskKind
    let systemPrompt: String
    let userContent: String
    let maxTokens: Int
    let temperature: Double
}

/// ストリーミング応答の共通状態機械（全セッションで共有）。
enum AIResponsePhase: Equatable {
    case idle
    case streaming(partial: String)   // 9.1, 9.2
    case completed(text: String)
    case failed(AIError)              // 9.4-9.7
}
