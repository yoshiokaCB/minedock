# AI Integration（Bedrock 入力支援）

Amazon Bedrock（ConverseStream）を使った AI 入力支援の統合パターン。`tech.md` / `structure.md` から AI 固有の規約を切り出したもの。

## アーキテクチャ

### レイヤ構成

- **`MinedockKit/Core/AI/`（AI 基盤）**: ドメイン非依存で **UI を持たない** AI 基盤。Service（`AIService` / `DefaultAIService`）・設定/認証情報ストア（`AIConfigurationStore` / `AICredentialStore`）・Bedrock クライアント（`BedrockStreamingClient` / `DefaultBedrockStreamingClient`）・プロンプトカタログ（`AIPromptCatalog`）・共通型（`AITask` / `AIResponsePhase` / `AIError`）を置く。
- **`MinedockKit/Features/AIAssist/`**: AI 実行単位のセッション（`AIProposalSession` / `IssueSummarySession` / `IssueDraftAssistSession`）と AI 用 View（`AIAssistControls` / `AIProposalReviewSheet` / `AISummaryPanel`）。
- **`MinedockKit/Features/AISettings/`**: AI 設定 UI。アプリシェルは `WindowGroup` に加えて SwiftUI の `Settings` シーンを持ち、`AppSettingsView`（`Features/AISettings/`、public）を表示する。

### 合成ルートは `AIEnvironment`（`Core/AI`）

設定・認証情報ストア・クライアント・履歴ストアの組み立てを 1 箇所（`AIEnvironment.shared`）に集約する。UITest 時は環境変数分岐でファイルストア＋フェイククライアントに差し替え、ユーザー実データを汚染しない（`AppCoordinator.makeDefault` と同じ分岐方針）。

## SDK 境界ルール

- **aws-sdk-swift**（awslabs）は Bedrock Runtime 呼び出し（ConverseStream）にのみ使う。
- **SDK 型は `DefaultBedrockStreamingClient`（`Core/AI`）の内側に閉じ込める**。プロトコル `BedrockStreamingClient` 越しには標準型（`AsyncThrowingStream<String, Error>` / `AIError`）だけを渡し、境界外へ SDK 型を露出しない。
- SDK 由来のエラーは **`BedrockErrorMapper` で `AIError` に正規化**する（認証失敗・スロットリング・タイムアウト・ネットワーク・リクエスト不正・サーバー障害・キャンセルの discriminated union）。ユーザー向け文言は `AIErrorText` に集約し、再試行可否も `AIErrorText.isRetryable` で判定する。

```swift
protocol BedrockStreamingClient: Sendable {
    func streamText(_ task: AITask, connection: BedrockConnection) async throws -> AsyncThrowingStream<String, Error>
    func verify(connection: BedrockConnection) async throws
}
```

## オプトイン＋同意ゲート（プライバシーガード）

- **AI は既定 OFF のオプトイン**。有効化には外部送信への明示同意（`hasConsentedToExternalTransfer`）が必須で、同意の記録と有効化は `AISettingsController` が管理する（認証情報なし・同意なしでは有効化できない）。
- **送信前ガードは `AIService`（actor）**: 実行前に「有効化済み・認証情報あり・設定完備（modelId / region）」を検証し、不成立なら**外部送信せず** `AIError`（`.disabled` / `.notConfigured`）を返す。
- **認証情報の無効化連動**: 認証情報を削除したら `isEnabled` も OFF に落とし、進行中リクエストを中断する。保存済み認証情報は疎通確認のフォールバック用にのみ読み出し、UI へ再表示しない。

### AI 認証情報も Keychain

Bedrock 認証情報は Redmine API キーとは**別サービス名（`bundleId + ".ai"`）**で Keychain に保存する（`KeychainAICredentialStore`、`kSecClassGenericPassword`）。

## ストリーミング＋キャンセル

- 応答は `AsyncThrowingStream<String, Error>` で断片配送する。`AIService.cancelAll()` で進行中の全リクエストを一括中断できる（設定 OFF・認証情報削除時にも呼ぶ）。
- セッション個別の中断は各 `*Session` の `cancel()`（自セッションのストリームのみ）。**一括中断は `AIService.cancelAll` の責務**で、セッションからは他セッションに影響させない。

## AI セッションパターン（ai-input-assist で確立）

- **編集セッション（`*EditSession`）と同型**に、AI の実行単位ごとに `ObservableObject` の `*Session` を作る（`Features/AIAssist/`）。
- 状態は **`AIResponsePhase`（`Core/AI`）** で表現し、読み取りの `LoadState` / 保存の `SaveState` と混ぜない。

```swift
enum AIResponsePhase: Equatable {
    case idle
    case streaming(partial: String)
    case completed(text: String)
    case failed(AIError)
}
```

- **未確定の AI 提案も破棄確認に合流**させる。セッションは `hasPendingProposal` を公開し、ホスト側の未保存変更集約（`hasUnsavedChanges` → `AppCoordinator` の破棄確認）へコールバックで反映する。

## プロンプトカタログの規約

- プロンプトは **`AIPromptCatalog`（`Core/AI`）に集約**し、タスク種別ごとのファクトリメソッド（`proofread` / `rewrite` / `paraphrase` / `issueSummary` / `updateSummary` / `issueDraft`）が `AITask`（systemPrompt / userContent / maxTokens / temperature）を返す。呼び出し側にプロンプト文字列を書かない。
- **入力は呼び出し側が明示的に抽出して渡す**（`IssueSummaryInput` 等）。要約系は `AIInputBudget` で文字数上限を適用し、省略があればプロンプト内に注意書きを挿入する。
- 出力言語は「原文の主たる言語に追従」を共通指示にする。構造化出力（チケット下書き）は出力形式をプロンプトで厳守させ、`IssueDraftProposalParser` でパースする。

## テスト戦略

- **UI テストは実 Bedrock に接続しない**。`AIEnvironment` の UITest 分岐で環境変数によりフェイクを注入する:
  - `MINEDOCK_UITEST_STORE_DIR`: ファイルストア＋インメモリ認証情報ストアへ切替（実データ非汚染）
  - `MINEDOCK_UITEST_FAKE_AI_CREDENTIAL=1`: ダミー認証情報と有効化済み設定を事前投入
  - `MINEDOCK_UITEST_FAKE_AI_STREAM=<応答テキスト>`: 固定断片を逐次配送するフェイククライアントへ差し替え
- 単体・統合テストは `BedrockStreamingClient` プロトコル経由でフェイククライアントを注入する（SDK 境界がそのままテスト境界になる）。

---
_Document patterns, not exhaustive catalogs_
_Last updated: 2026-07-13 — tech.md / structure.md から AI 統合パターンを切り出して新設_
