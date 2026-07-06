# 調査と設計判断: issue-editing

## サマリ (Summary)

- **Feature**: `issue-editing`
- **Discovery Scope**: Extension（既存 redmine-client ビューアへの編集系機能の追加。ライトディスカバリ + 外部 API 検証を実施）
- **Key Findings**:
  - 既存 `RedmineAPIClient.makeRequest` は GET 専用。POST/PUT + JSON ボディ + 204/201 ハンドリングの拡張が本機能最大のギャップ。
  - コメント編集 API（`PUT /journals/{id}.json`）は **Redmine 5.0.0 以降のみ**対応（#10171）。旧サーバーでは失敗するため要件 3.5 の専用エラーへ正規化が必要。
  - Redmine REST に楽観ロック機構（If-Unmodified-Since 等）は存在しない。要件 5.4 はクライアント側の `updated_on` スナップショット比較で実現する。
  - 既存 `Issue` / `IssueDTO` は `updated_on` を保持していない（競合検知の前提として追加が必要）。
  - `IssueFilterMetadata.priorities` は名前のみで ID を持たないため作成フォームには再利用不可。`GET /enumerations/issue_priorities.json` と `GET /projects/{id}.json?include=trackers` を新規に叩く。

## 調査ログ (Research Log)

### コメント編集 API（PUT /journals/{id}.json）

- **Context**: 要件 3（コメント編集）の実現手段と、非対応サーバー（要件 3.5）の判定方法の確定。
- **Sources Consulted**:
  - https://www.redmine.org/issues/10171 （Feature #10171: Updating journal notes via REST API）
  - https://www.redmine.org/projects/redmine/wiki/Rest_IssueJournals
- **Findings**:
  - エンドポイントは `PUT /journals/{id}.json`、ボディは `{"journal": {"notes": "..."}}`。更新できるのは `notes` のみ。
  - **Redmine 5.0.0（2022-03-28 リリース）で導入**。それ以前のサーバーは API 認証を受け付けず 404 / 405 / 406 等で失敗する。
  - **`journal_details` を持たないジャーナルの notes を空にするとジャーナルレコード自体が削除される**（危険動作）。
  - 権限は `edit_issue_notes` / `edit_own_issue_notes`。権限不足時は 403。
- **Implications**:
  - 送信前に notes の空文字/空白のみを必ず検証する（意図しない削除の防止。要件 3 の保存では空を許可しない）。
  - `updateJournal` 経路の 404/405/406 は「サーバー非対応」を意味しうるため、専用エラー `AppError.unsupported` へ正規化して要件 3.5 のメッセージに使う。403 は既存 `unauthorized`（要件 3.4）。

### チケット更新・作成 API

- **Context**: 要件 1（説明編集）、2（コメント追加）、4（新規作成）のエンドポイントとレスポンス仕様。
- **Sources Consulted**:
  - https://www.redmine.org/projects/redmine/wiki/Rest_Issues
  - https://www.redmine.org/projects/redmine/wiki/Rest_IssueJournals
- **Findings**:
  - 説明編集・コメント追加はいずれも `PUT /issues/{id}.json`。ボディは `{"issue": {"description": "..."}}` / `{"issue": {"notes": "..."}}`。成功時は **204 No Content**（ボディなし）。
  - 新規作成は `POST /issues.json`、ボディは `{"issue": {"project_id", "subject", "description", "tracker_id", "priority_id"}}`。成功時は **201 Created + 作成された issue の JSON**。
  - バリデーション失敗は 422 で `{"errors": ["..."]}` を返す。既存 `RedmineAPIClient.bodyMessage` の 422 エラー抽出がそのまま再利用できる。
- **Implications**:
  - `makeRequest` を HTTP メソッド + Encodable ボディ対応に拡張し、204（デコードなし）/ 201（デコードあり）の 2 送信経路を追加する。
  - PUT が 204 を返すため、保存成功後の表示更新（要件 1.2, 2.2, 3.2）は**詳細の再取得**で行う。これが要件 5.3（キャッシュ整合）と 5.4（競合検知）の再取得と自然に統合できる。

### 作成フォームの選択肢取得（トラッカー・優先度）

- **Context**: 要件 4.3（選択中プロジェクトで利用可能なトラッカー・優先度の提示）。
- **Sources Consulted**:
  - https://www.redmine.org/projects/redmine/wiki/Rest_Enumerations
  - https://www.redmine.org/projects/redmine/wiki/Rest_Projects （`include=trackers`）
  - 既存コード `MinedockKit/Core/Models/IssueFilterMetadata.swift`
- **Findings**:
  - 優先度は `GET /enumerations/issue_priorities.json`（`id`, `name`, `is_default` を返す）。
  - プロジェクト単位のトラッカーは `GET /projects/{id}.json?include=trackers`（プロジェクトに紐づくトラッカーのみを返す。サーバー全体の `/trackers.json` より正確）。
  - 既存の `IssueFilterMetadata.priorities` は `[String]`（名前のみ）で ID を持たず、作成リクエスト（`priority_id`）には使えない。
- **Implications**:
  - 新ドメイン型 `Tracker` / `IssuePriority`（id + name + isDefault）と `IssueCreationMetadata` を追加し、Service に `loadIssueCreationMetadata` を新設する（キャッシュ対象、TTL は既存と同じ）。
  - `is_default` の優先度をフォームの初期選択に使う。

### 競合検知（要件 5.4）の実現方式

- **Context**: Redmine REST には楽観ロックがなく、PUT は無条件の last-write-wins。要件 5.4 は「保存結果に基づいて競合または上書きをユーザーへ通知」を求める。
- **Sources Consulted**: Rest_Issues wiki、既存コード（`Issue` / `IssueDTO` に `updated_on` なし）。
- **Findings**:
  - サーバー側での条件付き更新（ETag / If-Unmodified-Since 相当）は不可能。検知はクライアント側比較のみ。
  - 比較キーとしては `issue.updated_on` が唯一実用的（ジャーナル追加・属性変更・説明編集のすべてで更新される）。
- **Implications**:
  - `Issue` / `IssueDTO` / キャッシュ用 Codable ラッパーに `updatedOn` を追加する。
  - 方式は「**保存前チェック + ユーザー確認**」を採用（後述の設計判断参照）。編集開始時に `updatedOn` をスナップショットし、保存直前にキャッシュをバイパスして最新を再取得・比較。差異があれば「上書き / キャンセル」の確認を提示する。チェック後〜PUT 間の競合ウィンドウは残る（限界として明記）が、要件 5.4 の「通知」は満たす。

### 破棄確認（要件 5.1）の SwiftUI 実装方式

- **Context**: 未保存の編集（説明・コメント・新規チケット）を持つ状態でのタブクローズ・サーバー切替・キャンセル操作の横取り。
- **Sources Consulted**: 既存コード（`AppCoordinator.closeActiveTab` / `selectServer`、steering の「UI イベントは AppCoordinator の調停メソッド経由」規約）。
- **Findings**:
  - タブクローズとサーバー切替はすでに `AppCoordinator` に単一入口があるため、そこに dirty チェックを差し込むのが既存規約と整合する。
  - SwiftUI では `confirmationDialog` を `@Published` なペンディング要求（実行したいアクションを保持する値）で駆動する方式が、View 非依存（テスト可能）にできる。
  - ツリーからの別チケット選択はタブ追加であり既存タブを破壊しないため、破棄確認の対象は「タブを閉じる」「サーバー切替」「各編集のキャンセル」「作成フォームを閉じる」に限定できる。
- **Implications**:
  - `AppCoordinator` に `pendingDiscard`（確認待ちの破棄アクション）を導入し、`requestCloseTab` / `selectServer` を dirty チェック付きの調停メソッドにする。各編集セッションは `hasUnsavedChanges` を公開する。

### 既存コードの拡張ポイント分析

- **Context**: ギャップ分析（validate-gap）結果の検証。
- **Sources Consulted**: `MinedockKit/Core/Redmine/*`, `MinedockKit/Core/Persistence/CacheStore.swift`, `MinedockKit/App/AppCoordinator.swift`, `MinedockKit/Features/IssueViewer/IssueViewModel.swift`
- **Findings**:
  - `RedmineAPIClient`（actor）: 認証ヘッダー注入・`AppError` 正規化（422 の errors 抽出含む）は再利用可能。`makeRequest` は `httpMethod = "GET"` 固定。
  - `DefaultRedmineService`: リード/ライトスルーキャッシュ + `CacheKey(serverId:identifier:)`。`issue/{id}` キーの単発 invalidate は既存 `invalidate(key:)` で可能だが、一覧キャッシュはフィルタ+ページの複合キー（`issues?s=...&o=...`）のため個別失効不可。
  - `IssueTab` は `@MainActor ObservableObject` で detailState + レンダリング済み本文を保持。編集セッションを追加でぶら下げられる構造。
  - steering の「入れ子 ObservableObject は直接 `@ObservedObject` する小ビューへ分離」規約に従い、編集セッションは独立した ObservableObject + 専用サブビューにする。
  - テスト基盤 `MockURLProtocol` があり、POST/PUT のリクエストボディ検証・201/204 応答のテストに流用可能。
- **Implications**: 下記アーキテクチャ評価の Option C（ハイブリッド）が最小差分で成立する。

## アーキテクチャパターン評価 (Architecture Pattern Evaluation)

| Option | 説明 | 強み | リスク / 制約 | 備考 |
|--------|------|------|----------------|------|
| A: 編集専用の新 Service 層を新設 | `RedmineWriteService` を `RedmineService` と並列に新設 | 読み書きの分離が明確 | コンテキスト切替・キャッシュ整合が 2 系統に分裂。VM が 2 つの Service を持つ | キャッシュ整合（5.3）が責務分断でむしろ複雑化 |
| B: すべて IssueViewModel に追加 | 既存 `IssueViewModel` に編集状態・保存ロジックを直接追加 | ファイル追加最小 | VM が肥大化。入れ子 ObservableObject 監視問題を悪化させる。作成フォーム（タブ外 UI）が収まらない | steering の分割規約に反する |
| **C: Core 拡張 + 編集セッション分離（採用）** | `RedmineAPIClient`/`RedmineService`/`CacheStore` を書き込み対応に拡張し、UI は独立した編集セッション（小さな ObservableObject）+ サブビュー、作成は `Features/IssueComposer/` に新設 | 既存の依存方向・キャッシュ整合・調停規約をそのまま延長。編集状態が局所化されテスト容易 | 既存ファイルへの変更点が多い（回帰テスト必須） | ギャップ分析の推奨案。steering 規約と完全整合 |

## 設計判断 (Design Decisions)

### Decision: 競合検知は「保存前チェック + ユーザー確認」方式

- **Context**: 要件 5.4。Redmine REST に楽観ロックがなく PUT は無条件上書き。
- **Alternatives Considered**:
  1. 保存後再取得のみで「上書きが発生した可能性」を事後通知 — 実装最小だが、他者の変更を破壊した後にしか気付けない。
  2. 保存前に最新 `updated_on` を再取得して比較し、差異があれば確認ダイアログ（上書き / キャンセル）を出してから PUT — 破壊前に選択機会を与えられる。
  3. ポーリング/WebSocket による編集中のリアルタイム検知 — Redmine 標準 API に手段がなく過剰。
- **Selected Approach**: 2。編集開始時に比較キーをスナップショット、保存時に `refreshIssueDetail`（キャッシュバイパス再取得）→ 比較 → 差異があれば `ConflictPrompt` を提示し、ユーザーが「上書き保存」を選んだ場合のみ PUT を実行する。比較キーは**説明編集が `Issue.updatedOn`、コメント編集が対象ジャーナル自身の `Journal.updatedOn`**（設計レビュー指摘による粒度分離。`issue.updated_on` はステータス変更・別コメント追加でも進むため、コメント編集で Issue レベル比較を使うと偽陽性が高頻度に発生する）。
- **Rationale**: 説明編集は全文置換のため上書き事故の影響が大きい。事前確認が要件 5.4 の趣旨（データ破壊防止）に最も適合する。再取得は保存後のキャッシュ整合（5.3）処理と同一メソッドを共用でき、追加コストが小さい。
- **Trade-offs**: チェック〜PUT 間の競合ウィンドウは残る（サーバー側で防げないため許容）。コメント追加（PUT notes）は追記操作で既存データを破壊しないため、競合チェックは**説明編集とコメント編集のみ**に適用し、コメント追加では行わない。
- **Follow-up**:
  - 実装時に `updated_on` の秒精度（ISO8601）で比較が安定することを実サーバーで確認。
  - 他者のジャーナル notes 編集が `journal.updated_on` を確実に進めること、および `PUT /journals/{id}` の権限エラー時レスポンス（403 vs 404）を実サーバーで検証。
  - Redmine 5.0 未満サーバーでのコメント編集失敗 → `AppError.unsupported` 動作を実サーバー（または互換モック）で確認。

### Decision: 一覧キャッシュの失効はプレフィックス失効 API を追加

- **Context**: 要件 5.3 / 4.6。チケット作成後、一覧キャッシュ（`issues?s=...&pj=...&o=...` の複合キー）を失効させたいが、既存 `CacheStore` は完全一致 `invalidate(key:)` とサーバー単位 `invalidateAll(serverId:)` しか持たない。
- **Alternatives Considered**:
  1. `invalidateAll(serverId:)` — 実装ゼロだがプロジェクトツリー・Wiki・フィルタメタデータまで巻き添え失効し、作成のたびに全再取得が発生。
  2. `invalidate(serverId:identifierPrefix:)` を `CacheStore` に追加 — `"issues?"` プレフィックスで一覧のみ精密に失効。
- **Selected Approach**: 2。`InMemoryCacheStore` は辞書フィルタで自然に実装できる。
- **Rationale**: 失効範囲が要件（該当データとの整合）に正確に対応し、既存キャッシュの利点を損なわない。既存 `invalidateAll` 実装と同型のフィルタ処理で追加コストが極小。
- **Trade-offs**: `CacheStore` プロトコルの変更は redmine-client 仕様の再検証トリガーに該当（メソッド追加のみで既存契約は不変のため影響は加法的）。

### Decision: 書き込み Service メソッドは「PUT/POST → キャッシュ失効 → 再取得 → 最新 Issue 返却」を一体で提供

- **Context**: PUT 成功が 204（ボディなし）のため、表示更新（1.2, 2.2, 3.2）とキャッシュ整合（5.3）には再取得が必須。
- **Alternatives Considered**:
  1. Service は PUT のみ行い、VM が別途 reload を呼ぶ — 呼び忘れでキャッシュ不整合が起きうる。
  2. Service の書き込みメソッド内で失効 + 再取得まで行い、最新の `Issue` を返す — 整合性の責務が Service に閉じる。
- **Selected Approach**: 2。`updateIssueDescription` / `addComment` / `updateComment` は成功時に更新後の `Issue` を返す。`createIssue` は 201 レスポンスの issue をマップして返し、一覧キャッシュをプレフィックス失効する。
- **Rationale**: 「成功時はドメインモデルを返しキャッシュへ格納」という既存 `RedmineService` の不変条件と一致し、要件 5.3 を Service 層の事後条件として保証できる。
- **Trade-offs**: 書き込み 1 回につき GET が 1 回増える（204 仕様上不可避）。

### Decision: 新規作成フォームはシート表示（`Features/IssueComposer/`）

- **Context**: 要件 4。作成フォームは特定チケットに紐づかず、既存の中央ペイン（タブ = チケット ID）モデルに収まらない。
- **Alternatives Considered**:
  1. 中央ペインの特殊タブ — タブ ID がチケット ID 前提（`IssueTab.id: Int`）の既存モデルを壊す。
  2. モーダルシート — 既存タブモデルに無変更。破棄確認（5.1）もシートの dismiss 横取りで完結。
- **Selected Approach**: 2。プロジェクトツリーのコンテキストメニュー / ツールバーから `AppCoordinator.presentIssueComposer(project:)` で表示。作成成功時はコーディネータが「詳細タブで開く（4.5）+ ツリー一覧更新（4.6）」を調停する。
- **Rationale**: 既存タブ管理への影響ゼロ。コーディネータ調停規約（steering）に沿った単一入口にできる。
- **Trade-offs**: シート表示中は他操作がブロックされる（作成操作としては許容範囲）。

### Decision: 非対応サーバー検出は `AppError.unsupported` の新設で表現

- **Context**: 要件 3.5。`PUT /journals/{id}.json` は Redmine < 5.0 で失敗するが、既存 `AppError` に「機能非対応」を表す ケースがない（404 は `notFound` に正規化され「コメントが見つからない」と混同される）。
- **Selected Approach**: `AppError.unsupported(String)` を追加し、`updateJournal` 経路に限り 404 / 405 / 406 を `unsupported` へ再マップする（他エンドポイントの 404 は従来どおり `notFound`）。
- **Rationale**: エラー種別ごとの UI 文言分岐（3.4 権限 / 3.5 非対応）を discriminated union で型安全に表現でき、既存のエラー戦略（単一 `AppError` へ正規化）と整合する。
- **Trade-offs**: journal が本当に存在しない 404 と区別できないが、UI 上は「このサーバーではコメント編集に対応していない可能性があります」という複合文言で両ケースをカバーする。

### Decision: 編集状態は独立した「編集セッション」ObservableObject に分離

- **Context**: 要件 1/2/3 の編集 UI 状態（draft・saveState・競合プロンプト）。steering に「SwiftUI は入れ子 ObservableObject を自動監視しない → 小ビュー + 直接 `@ObservedObject`」の教訓がある。
- **Selected Approach**: `DescriptionEditSession` / `CommentComposeSession` / `CommentEditSession`（各 `@MainActor ObservableObject`）を `IssueTab` にぶら下げ、対応するサブビューが直接 `@ObservedObject` する。保存進行・失敗・入力保持は共通型 `SaveState`（`Core/Common`）で統一する。
- **Rationale**: 二重実行防止（1.5, 2.5, 3.6, 4.8）と失敗時入力保持（1.4, 2.4, 3.4, 4.7）の状態機械を 1 箇所に定義でき、`IssueViewModel` の肥大化と再描画漏れを防ぐ。
- **Trade-offs**: 小さなクラスが増えるが、それぞれ独立にユニットテスト可能。

## リスクと緩和策 (Risks & Mitigations)

- **旧 Redmine（< 5.0）でのコメント編集失敗の誤判定** — 404/405/406 を `unsupported` に正規化し、複合文言で案内（要件 3.5）。実サーバーでの挙動確認をタスク化。
- **空 notes 送信によるジャーナル削除事故** — 送信前トリム + 非空バリデーションを CommentEditSession / CommentComposeSession の事前条件として必須化（要件 2.3）。
- **競合チェック後〜PUT 間の競合ウィンドウ** — API 仕様上排除不能。確認ダイアログの文言で last-write-wins であることを明示。
- **既存 GET 経路への回帰** — `makeRequest` 拡張は既定値（GET・ボディなし）で既存呼び出しの互換を維持し、既存ユニットテストで回帰を検知。
- **`updated_on` 欠落サーバー/レスポンス** — `updatedOn` はオプショナルとして扱い、欠落時は競合チェックをスキップ（通知なしの上書き＝従来動作へグレースフルデグレード）。

## 参考文献 (References)

- [Rest Issues - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Issues) — チケット作成（POST 201）・更新（PUT 204）・422 エラー仕様
- [Rest IssueJournals - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_IssueJournals) — コメント追加（`{"issue":{"notes":...}}`）・ジャーナル取得
- [Feature #10171: Updating journal notes via REST API - Redmine](https://www.redmine.org/issues/10171) — `PUT /journals/{id}.json`（5.0.0 で導入、空 notes で削除）
- [Rest Enumerations - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Enumerations) — `GET /enumerations/issue_priorities.json`
- [Rest Projects - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Projects) — `GET /projects/{id}.json?include=trackers`
- `.kiro/specs/redmine-client/design.md` — 既存アーキテクチャ規約（依存方向・キャッシュ方針・調停規約）
