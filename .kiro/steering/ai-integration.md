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

## 2 段階 AI パイプライン（ai-search-relevance で確立）

AI 呼び出しを直列に重ねると体感が壊れるため、**確定できる結果を先に出し、AI の判断は後追いで適用する**。

- **段階 1** で API の結果を即時表示し、**段階 2** で AI の判断（並べ替え等）を反映する。段階 2 は表示をブロックしない。
- **世代 ID は 1 本**（`activeRunID`）で通貫管理し、段階ごとに第 2 の ID を持たない。新しい実行が ID を更新するだけで、先行する段階 2 の結果は破棄される。
- **中断は 2 系統に分ける**。「全体の中断」は直前の状態へ巻き戻し、「段階 2 のみの中断」は表示を一切変えない。両者は**巻き戻し用スナップショットを段階 1 のコミット時点で破棄する**という単一の不変条件で成立させる（スナップショットが無い＝巻き戻し不能）。ID を 2 本持つ設計より中間状態が少ない。
- AI の判断は**既存の結果集合の順序だけを変える**。件数を増減させない（AI が言及しなかった要素は元の順序で末尾に残す）。AI 応答が壊れても結果が消えない構造にする。

## AI 由来の失敗は非致命

「AI のための追加処理が、機能そのものの可用性を下げない」を原則とする。

- 致命的になり得るのは**外部 API（Redmine）への到達失敗のみ**。AI の失敗・中断・出力検証失敗はすべて縮退で吸収する。
- 構造化出力の扱いは 2 原則:**未検証の内容を一切使わない**／**検証失敗でも結果を空にしない**。
- 複数の AI 出力を 1 プロンプトで受け取る場合は**独立に劣化させる**（片方が壊れてももう片方は活かす）。デコードは `decodeIfPresent` + `try?` で受け、キー欠落や型不一致で全体を捨てない。
- 外部送信する内容は**型でフィールドを制限**する（ドメインモデルをそのまま渡す API を設けない）。上限適用と切り詰め有無の算出は**型のイニシャライザで完結**させ、呼び出し側に切り詰めさせない。

## 監視ログ

- 記録するのは**件数・種別・エラー種別のみ**。検索文・チケット本文・件名・AI 応答本文・生成したクエリ文字列は出力しない。
- Bedrock のストリームからは `.metadata`（トークン使用量）と `.messagestop`（停止理由）を拾う。`stopReason == .maxTokens` は出力上限による打ち切りで、構造化出力なら JSON が壊れてパースに失敗するため **error レベル**で記録する。`maxTokens` の妥当性はこの観測点で実測して判断する。

## テスト戦略

- **UI テストは実 Bedrock に接続しない**。`AIEnvironment` の UITest 分岐で環境変数によりフェイクを注入する:
  - `MINEDOCK_UITEST_STORE_DIR`: ファイルストア＋インメモリ認証情報ストアへ切替（実データ非汚染）
  - `MINEDOCK_UITEST_FAKE_AI_CREDENTIAL=1`: ダミー認証情報と有効化済み設定を事前投入
  - `MINEDOCK_UITEST_FAKE_AI_STREAM=<応答テキスト>`: 固定断片を逐次配送するフェイククライアントへ差し替え
- 単体・統合テストは `BedrockStreamingClient` プロトコル経由でフェイククライアントを注入する（SDK 境界がそのままテスト境界になる）。

### フェイクの引き当ては「キー」で行う（順序依存はハングを生む）

複数セッション・並列実行が絡むと、順序前提のフェイクは**失敗ではなくハングとして現れる**（ai-search-relevance で 2 度踏んだ）。

- **AI モックは `AITaskKind` をキーに引き当てる**（`SessionAIServiceMock.plansByKind`）。FIFO（`plans`）を複数セッションで共有すると、消費順のわずかなズレで別セッションの応答を掴む。終端しないストリームを掴むと永久に停止する。
- **Redmine スパイはクエリ文字列をキーに引き当てる**（`DiscoveryRedmineServiceSpy`）。配列順の引き当ては並列 fan-out の完了順で壊れる。
- **終端しないストリーム（`.controlled`）を操作する前に、そのタスク種別のストリームが実際に開始されたことを待つ**（`SearchViewModelTests.waitUntilStreamStarted`）。ViewModel のフェーズはセッション呼び出しの**直前**に更新されるため、フェーズだけを待つとドライバが `stream` を呼ぶ前に `yield`／中断が届き、以後終端しなくなる。
- 並列実行を検証するスタブで `Thread.sleep` を使わない。`URLProtocol` のロードが直列化され、実際には並行な要求の重なりを観測できない。応答は**非同期に遅延**させてスレッドを占有しない。

### スパイのプロトコル適合

`extension RedmineService` の既定実装は**一部メソッドのみ**を提供する。新しいスパイを足すときは `testConnection` / `loadProjects` / `loadIssues` / `loadIssueDetail` / `loadFilterMetadata` / `loadWikiIndex` / `loadWikiPage` を自前で持つ必要がある。

### 精度の検証（ゴールデンセット）

- AI の品質改善は体感で判断すると迷走する。**入力と期待結果の組を固定資産として持ち、指標で比較する**。
- ケースは **Swift 定数**として保持する（JSON リソースは xcodegen の `resources:` 配線が必要になるため）。指標算出もテストターゲット側の純関数に置き、プロダクションへ出荷しない。
- 構成の切り替え（機能の有無の比較）は**フェイク応答の差し替えのみ**で表現する。プロダクションコードにテスト専用の分岐を持ち込まない。
- ゴールデンセットが検証するのは**配管**であり、**プロンプト品質そのものではない**。プロンプト編集やモデル更新による劣化は検知できない点を理解して使う。

---
_Document patterns, not exhaustive catalogs_
_Last updated: 2026-07-26 — ai-search-relevance の 2 段階パイプライン・縮退原則・フェイク引き当て規約を追記_
