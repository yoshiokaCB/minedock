# Technical Design Document: ai-search-relevance

## Overview

本機能は ai-search-discovery（フェーズ2）で実装済みのチケット検索に、**クエリ展開**（AI が同義語・英日表記を含む複数の検索クエリを生成し `/search.json` へ並列実行）と **AI リランキング**（フィルタ適用後のチケット実体を検索意図との関連度順へ並べ替え）を追加し、再現率と上位精度を同時に引き上げる。あわせて検索結果の並び順を安定させるため、候補集合を固定してからローカルでページングする経路を新設する。

**Users**: minedock でチケットを探す全ユーザー。自然文で検索するユーザーは「フィルタ抽出＋クエリ展開＋リランキング」を、キーワードで検索するユーザーは「クエリ展開＋リランキング」を、同一の導線・同一の結果表示で受け取る。

**Impact**: 現行の `SearchViewModel → RedmineService.searchIssues → RedmineAPIClient.search / issues` という 2 段ハイブリッド検索に対し、(1) `RedmineService` へ複数クエリ取得メソッドを 1 本追加、(2) マージ・順序統合を `Core/Search` の純関数として新設、(3) AI セッションを 2 本（統合解釈・リランキング）新設、(4) `SearchViewModel` を「AI 有効＝固定集合＋ローカルページング／AI 無効＝従来ページング」の 2 系統状態機械へ再構成する。既存 `searchIssues` は AI OFF 経路および縮退経路として温存する。

### Goals

- 同義語・英日表記ゆれによる取りこぼしを、複数クエリの和集合マージで削減する（要件 1・2）。
- 検索結果を更新日順ではなく検索意図との関連度順で提示し、上位数件で目的に到達できるようにする（要件 3）。
- AI 呼び出しが直列 2 回になっても体感待ち時間を増やさない 2 段階表示（早期表示＋遅延並べ替え）を実現する（要件 4）。
- 2 ページ目以降でも並び順が破綻しない候補集合固定＋ローカルページングを実現する（要件 5）。
- 自然文／キーワードの両入力を単一パイプラインで処理し、二重実装を作らない（要件 6）。
- AI 無効・失敗・中断のいずれでも検索の可用性を落とさない（要件 8・10）。
- 精度改善の効果と退行を、実 Bedrock・実 Redmine に接続せず再現可能に測定する（要件 11）。

### Non-Goals

- 埋め込み（embeddings）・ベクトル検索・ローカル検索インデックスの導入。
- サーバー横断検索、検索結果の永続キャッシュ。
- 関連チケット表示・重複チケット検出・プロジェクトサマリーの判定ロジック変更（`RelatedIssuesSession` 等は無改修）。
- AI 設定 UI と外部送信同意ゲート自体の変更（ai-input-assist で確立済み）。
- Redmine サーバー側の検索機能拡張、`/search.json` へのフィルタ条件の前倒し。
- 検索 UI の全面的な作り直し（入力モードトグル・通知・結果行の増設に留める）。

## Boundary Commitments

### This Spec Owns

- **検索クエリ計画の生成と検証**: 自然文／キーワードから「検索条件（フィルタ）＋展開クエリ集合」を得る AI 呼び出しと、その構造化出力の検証（`SearchQueryPlan`）。
- **候補の和集合マージと切り詰め**: 票数の算出、決定的タイブレーク、Redmine `issue_id` 上限への適合（`SearchCandidateMerger`）。
- **固定候補集合の取得契約**: 複数クエリで候補 ID を集め、既存検索条件でフィルタした `[Issue]` を部分成功込みで返す `RedmineService.searchExpandedIssues`。
- **AI 順序と基準線順序の統合**: 未言及候補を末尾に保持し件数を不変に保つ順序統合（`SearchResultOrderer`）。
- **検索実行の状態機械**: 実行フェーズ、世代管理、中断意味論の分離、検索意図の保持、ローカルページング（`SearchViewModel`）。
- **検索 UI の提示責務**: 入力モードトグル、実行クエリの提示、スコア・理由の提示、通知の集約（`SearchPanelView`）。
- **精度検証資産**: ゴールデンセットと指標算出、フェイク注入経路（テストターゲット）。

### Out of Boundary

- `AIService` / `AIStructuredTaskRunner` / `AIEnvironment` / `AISettingsController` の契約変更。送信前ガードと `cancelAll()` はそのまま利用する。
- `RedmineAPIClient` のエンドポイント追加。既存 `search` / `issues` の呼び出し組み合わせのみで実現する。
- `RelevanceRankingParser` の挙動変更。未言及候補を落としているのは呼び出し側（`RelatedIssuesSession`）であり、パーサーは無改修で再利用する。
- キャッシュ層（`CacheStore`）。検索は鮮度優先で従来どおりキャッシュ対象外。
- `IssueSearchCriteria` / `Issue` / `Page` のフィールド追加。

### Allowed Dependencies

- `Core/Models`（`Issue` / `IssueSearchCriteria` / `IssueSearchCandidate` / `Page` / `PageRequest`）
- `Core/AI` 基盤（`AITask` / `AIResponsePhase` / `AIError` / `AIErrorText` / `AIInputBudget` / `AIPromptCatalog` / `AIStructuredTaskRunner` / `AIJSONPayloadExtractor` / `RelevanceRankingParser` / `SearchInterpretationParser`）
- `Core/Redmine`（`RedmineService` プロトコル、`RedmineAPIClient`、`RedmineMapper`）
- `Core/DesignSystem`（`DesignTokens` / `Chips` / `Card` / `SharedStyles` / `MessageRow` / `LoadingRow`）
- 依存制約: Features 層から `RedmineAPIClient` を直接呼ばない。View から `RedmineService` を直接呼ばない。`Core/Search` は `Core/AI` に依存しない（逆も同様）。

### Revalidation Triggers

- `RedmineService` プロトコルへのメソッド追加・シグネチャ変更（テスト側 `extension RedmineService` の既定実装と全フェイクへ波及）。
- `AITaskKind` の case 追加・`Hashable` 準拠の追加（`SessionAIServiceMock` のキー引き当てへ波及）。
- `AIInputBudget` の定数追加・変更（外部送信量と `maxTokens` の整合へ波及）。
- `SearchInterpretationSession` の廃止（`AppCoordinator.presentSearch` / `SearchPanelView` / `AIDiscoveryCrossCuttingTests` へ波及）。
- `SearchViewModel` の中断意味論の変更（既存 `SearchViewModelTests` の巻き戻し前提ケースへ波及）。

## Architecture

### Existing Architecture Analysis

| 観点 | 現状 | 本設計での扱い |
|------|------|----------------|
| 検索の入口 | `SearchViewModel.submit()` が `settingsController.isEnabled` の真偽のみで分岐 | 入力モード（自然文／キーワード）× AI ON/OFF の 2 軸へ分解。AI OFF は既存経路を温存 |
| 候補取得 | `RedmineService.searchIssues` が `/search.json` 1 本 →`/issues.json` にページングを委譲 | AI ON 時は新設 `searchExpandedIssues` が複数クエリ fan-out → マージ → `/issues.json` 1 回で固定集合を取得 |
| 中断 | `cancelActiveRun(restoringResults: true)` が直前の結果へ巻き戻す | 「検索全体の中断」と「リランキングのみの中断」に分離。巻き戻し用スナップショットを stage-1 コミット時点で破棄 |
| 検索意図 | `queryText`（`@Published`・TextField と双方向バインド）のみ | 独立フィールド `searchIntent` を新設。`queryText` は入力欄の状態としてのみ扱う |
| 通知 | `interpretationNotice: String?` 1 本 | `notices: [SearchNotice]`（種別キーで重複排除）へ拡張 |
| 予算 | `discoveryCandidateMaxCount = 20` / `maxTokens = 1_024` | 検索専用定数を新設。リランキングの `maxTokens` は 4,096 |
| 部分成功 | `Result<_, AppError>` で単一失敗しか表現できない | `ExpandedSearchOutcome` が成功クエリ・失敗クエリ・切り詰め有無を同時に返す |
| 未言及候補 | `RelatedIssuesSession` が `score >= 30` + `compactMap` で落とす | 検索側は `SearchResultOrderer`（純関数）が末尾保持・件数不変を保証。既存セッションは無改修 |

**技術的負債の扱い**: `SearchInterpretationSession` は「統合解釈」に吸収されて廃止する（AI 呼び出しを 2 回に抑える決定の帰結）。`SearchInterpretation` 型と `SearchInterpretationParser` はフィルタ部分のパースに再利用し、破棄しない。

### Architecture Pattern & Boundary Map

**Selected pattern**: Option C（ハイブリッド）。責務を「純関数（Core/Search）／AI セッション（Features/Search）／状態機械（ViewModel）／Redmine 取得（Core/Redmine）」へ分配する。

```mermaid
graph TB
    subgraph L5_View
        SearchPanelView
        SearchCriteriaEditorView
    end
    subgraph L4_ViewModel
        SearchViewModel
    end
    subgraph L3_FeaturesSearch
        SearchPlanningSession
        SearchRerankingSession
    end
    subgraph L2_CoreRedmine
        RedmineService
        RedmineAPIClient
    end
    subgraph L1_CoreSearch
        SearchCandidateMerger
        SearchResultOrderer
        ExpandedSearchTypes
    end
    subgraph L1_CoreAI
        AIPromptCatalogSearch
        SearchPlanParser
        RelevanceRankingParser
        AIStructuredTaskRunner
        AIService
    end
    subgraph L0_CoreModels
        SearchInputMode
        Issue
        IssueSearchCriteria
        IssueSearchCandidate
    end

    SearchPanelView --> SearchViewModel
    SearchCriteriaEditorView --> SearchViewModel
    SearchViewModel --> SearchPlanningSession
    SearchViewModel --> SearchRerankingSession
    SearchViewModel --> SearchResultOrderer
    SearchViewModel --> RedmineService
    SearchPlanningSession --> AIPromptCatalogSearch
    SearchPlanningSession --> SearchPlanParser
    SearchPlanningSession --> AIStructuredTaskRunner
    SearchRerankingSession --> AIPromptCatalogSearch
    SearchRerankingSession --> RelevanceRankingParser
    SearchRerankingSession --> AIStructuredTaskRunner
    AIStructuredTaskRunner --> AIService
    RedmineService --> SearchCandidateMerger
    RedmineService --> ExpandedSearchTypes
    RedmineService --> RedmineAPIClient
    L1_CoreSearch --> L0_CoreModels
    L1_CoreAI --> L0_CoreModels
```

**Architecture Integration**:

- **Domain/feature boundaries**: アルゴリズム（マージ・順序統合）は副作用のない `Core/Search` に閉じ、AI 呼び出しは `Features/Search` のセッションに閉じ、Redmine の往復は `Core/Redmine` に閉じる。`SearchViewModel` は「どのステージをどの順で回すか」と「表示状態」のみを持つ。
- **Existing patterns preserved**: `*Session` + `AIResponsePhase`（steering `ai-integration.md`）、`AIPromptCatalog` へのプロンプト集約、`AIStructuredTaskRunner.runAccumulating`、`AIService` の送信前ガードと `cancelAll()`、`Result<_, AppError>` による Service 契約、`LoadState<Page<Issue>>` による結果表示。
- **New components rationale**: 純関数 2 種は要件 2.4 / 3.3 / 3.4 / 11.5（決定性・件数不変）を単体テストで直接固定するため。セッション 2 種は AI 呼び出しの世代管理とキャンセルを既存パターンで表現するため。Service メソッド 1 本は「複数クエリ fan-out とマージ」を VM から隔離しつつ、既存 `searchIssues` を無改修で温存するため。
- **Steering compliance**: フィーチャーファースト配置、View にビジネスロジックを置かない、外部依存はプロトコル経由、`DesignTokens` 参照、AI はオプトイン＋同意ゲート、SDK 型を境界外へ露出しない。

### Dependency Direction

`Core/Models` → { `Core/AI`, `Core/Search` } → `Core/Redmine` → `Features/Search`（セッション） → `SearchViewModel` → `SearchPanelView`

- 各層は左側の層のみを参照する。上位へ import しない。
- `Core/AI` と `Core/Search` は**兄弟であり相互に依存しない**。AI 応答のパース結果型（`SearchQueryPlan`）は `Core/AI` に、Redmine 取得用の計画・結果型（`ExpandedSearchPlan` / `ExpandedSearchOutcome`）は `Core/Search` に置き、`SearchViewModel` が両者を変換する。
- 違反はレビューでエラー扱いとする。

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI（macOS 14 以上） | 入力モードトグル、実行クエリ提示、スコア・理由提示、リランク中インジケータ | `Core/DesignSystem` の `Chips` / `Card` / `MessageRow` / `LoadingRow` を再利用。新規プリミティブなし |
| ViewModel / Session | Swift Concurrency（`@MainActor` + `Task` + `withTaskGroup`） | 2 段階表示、世代管理、並列 fan-out | 新規ライブラリなし |
| AI | aws-sdk-swift（既存 `1.0.0+`）/ Bedrock ConverseStream | 統合解釈 1 回、リランキング 1 回 | `AIService` 経由。SDK 型は `DefaultBedrockStreamingClient` の内側に閉じたまま |
| Redmine API | 既存 `RedmineAPIClient`（`/search.json`, `/issues.json`） | 展開クエリの並列実行と固定集合の一括取得 | エンドポイント追加なし。`all_words=1`（既定）を維持 |
| Build | xcodegen（`project.yml`） | ソース追加のみ | `sources` はディレクトリ glob のため `resources:` の配線変更は不要。ファイル追加後に `xcodegen generate` |
| Test | XCTest | 純関数テスト、セッションテスト、VM テスト、ゴールデンセット | 実 Bedrock・実 Redmine へ接続しない |

新規外部依存はゼロ。既存スタックからの逸脱もない。

## File Structure Plan

### Directory Structure

```
MinedockKit/
├── Core/
│   ├── Models/
│   │   └── SearchInputMode.swift        # 入力モード列挙。Core/AI と View の双方が参照するため最下層へ配置
│   ├── Search/                          # 新設。副作用のない検索アルゴリズムのみを置く
│   │   ├── SearchCandidateMerger.swift  # 和集合マージ・票数・決定的タイブレーク・切り詰め
│   │   ├── SearchResultOrderer.swift    # AI 順序と基準線順序の安定マージ（件数不変）
│   │   └── ExpandedSearchTypes.swift    # ExpandedSearchPlan / ExpandedSearchOutcome / QueryCandidateResult
│   └── AI/
│       ├── AISearchInputs.swift         # SearchPlanInput / SearchRerankCandidate / SearchRerankingInput
│       ├── AIPromptCatalogSearch.swift  # searchPlan（mode 分岐で 2 種）/ searchReranking
│       └── SearchPlanParser.swift       # SearchQueryPlan と構造化出力検証
└── Features/Search/
    ├── SearchPlanningSession.swift      # 統合解釈セッション（AI 1 回目）
    ├── SearchRerankingSession.swift     # リランキングセッション（AI 2 回目）
    └── SearchRunState.swift             # SearchRunPhase / SearchIntent / SearchNotice / FixedResultSet
```

### Modified Files

- `MinedockKit/Features/Search/SearchViewModel.swift` — 2 系統の状態機械、世代管理、中断意味論の分離、検索意図の保持、ローカルページング、通知集約。本仕様で最も変更量が大きい。
- `MinedockKit/Features/Search/SearchPanelView.swift` — `SearchPanelState` を `isSearching` / `isReranking` へ分解。入力モードトグル、実行クエリチップ、スコア・理由行、リランク中断ボタン、複数通知の描画。
- `MinedockKit/Core/Redmine/RedmineService.swift` — プロトコルへ `searchExpandedIssues` を追加し、`DefaultRedmineService` に実装（fan-out → マージ → `/issues.json`）。既存 `searchIssues` と `normalizedKeywords` は無改修で温存。
- `MinedockKit/Core/AI/AIPromptCatalog.swift` — `AIInputBudget` に検索専用定数を追加（既存定数は変更しない）。
- `MinedockKit/Core/AI/AITask.swift` — `AITaskKind` に `searchPlanning(mode:)` / `searchReranking` を追加し、`searchInterpretation` を削除。`AITaskKind` を `Hashable` へ引き上げる。
- `MinedockKit/Core/AI/AIPromptCatalogDiscovery.swift` — `searchInterpretation(_:)` を削除（`AIPromptCatalogSearch.swift` の `searchPlan` に吸収）。`relatedIssuesRanking` 等は無改修。
- `MinedockKit/Core/AI/AIDiscoveryInputs.swift` — `SearchInterpretationInput` を削除（`SearchPlanInput` へ移行）。`DiscoveryCandidate` 系は無改修。
- `MinedockKit/App/AppCoordinator.swift` — `presentSearch()` の合成を `SearchPlanningSession` + `SearchRerankingSession` の 2 本注入へ変更。`dismissSearch()` は「検索全体の中断」を呼ぶ。

### Removed Files

- `MinedockKit/Features/Search/SearchInterpretationSession.swift` — `SearchPlanningSession` に統合。`FallbackReason` は `SearchRunState.swift` へ移設して存続させる。

### Test Files

```
MinedockKitTests/
├── SearchCandidateMergerTests.swift     # 新規: 票数・タイブレーク・切り詰め・決定性
├── SearchResultOrdererTests.swift       # 新規: 件数不変・未言及末尾保持・未知 ID 無視
├── SearchPlanParserTests.swift          # 新規: 構造化出力検証と部分劣化
├── SearchPlanningSessionTests.swift     # SearchInterpretationSessionTests.swift を移行・拡張
├── SearchRerankingSessionTests.swift    # 新規
├── SearchExpandedIssuesTests.swift      # 新規: MockURLProtocol による fan-out / 部分失敗 / 414 回避
├── SearchGoldenSet.swift                # 新規: ゴールデンケースの Swift 定数（要件 11.1）
├── SearchRelevanceMetrics.swift         # 新規: Recall / Precision@N（テスト資産。出荷しない）
├── SearchGoldenSetTests.swift           # 新規: 4 通りの切替と指標比較・決定性
├── SearchViewModelTests.swift           # 変更: 中断意味論、2 段階表示、ローカルページング、run 単位リセット
├── AIDiscoveryTestSupport.swift         # 変更: DiscoveryRedmineServiceSpy のクエリキー引き当て
├── SessionAIServiceMock.swift           # 変更: AITaskKind キーの応答引き当て
├── ServerManagementTestSupport.swift    # 変更: extension RedmineService に searchExpandedIssues 既定実装
├── AIPromptCatalogDiscoveryTests.swift  # 変更必須: 13/17 行が AIPromptCatalog.searchInterpretation と .searchInterpretation を参照
└── AIDiscoveryCrossCuttingTests.swift   # 変更必須: 88/168/207/395 行が .searchInterpretation を参照
```

`AITaskKind.searchInterpretation` の削除により最後の 2 ファイルは**確実にコンパイルが壊れる**ため、タスク化の際に改修を必ず計上する。

`project.yml` の変更は不要（`sources` はディレクトリ glob）。ファイル追加後に `xcodegen generate` を再実行する。

## System Flows

### 検索全体のシーケンス（AI ON・自然文モード）

```mermaid
sequenceDiagram
    participant User
    participant View as SearchPanelView
    participant VM as SearchViewModel
    participant Plan as SearchPlanningSession
    participant Svc as RedmineService
    participant Merge as SearchCandidateMerger
    participant Rank as SearchRerankingSession
    participant Order as SearchResultOrderer

    User->>View: 検索実行
    View->>VM: submit
    VM->>VM: searchIntent を新規入力で置換
    VM->>Plan: plan 自然文モード
    Plan-->>VM: SearchQueryPlan 展開クエリと解釈
    VM->>VM: 検索条件を解決し criteria を確定
    VM->>Svc: searchExpandedIssues 計画と条件
    Svc->>Svc: 各クエリを並列で全文検索
    Svc->>Merge: 候補を和集合マージし票数を付与
    Merge-->>Svc: 票数順の候補 ID と切り詰め有無
    Svc->>Svc: チケット取得 API へ候補 ID と条件を一括適用
    Svc-->>VM: ExpandedSearchOutcome 固定集合
    VM->>View: 段階1 基準線順で即時表示
    VM->>Rank: rerank 検索意図と上位50件
    Rank-->>VM: RankedIssue 配列
    VM->>Order: apply ランキングを基準線へ統合
    Order-->>VM: 件数不変の表示順序
    VM->>View: 段階2 関連度順へ並べ替え
```

段階 1 の表示が確定した時点で**巻き戻し用スナップショットを破棄する**。これが後述の中断意味論の要である。リランキングは表示をブロックせず、完了時に一度だけ並べ替える（ページ送りでは並べ替えを再実行しない）。

### 実行フェーズと中断意味論

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Planning: submit AI ON
    Idle --> Fetching: submit AI OFF もしくは updateCriteria
    Planning --> Fetching: 計画確定 または 計画失敗で縮退
    Planning --> Idle: 検索全体の中断で巻き戻し
    Fetching --> Reranking: 段階1コミット後 AI ON かつ候補あり かつ 固定集合あり かつ 実行クエリあり
    Fetching --> Idle: 候補ゼロ または 取得失敗 または 検索全体の中断
    Fetching --> Idle: 全文検索API非対応の縮退 固定集合なし
    Fetching --> Idle: フィルタのみ経路 実行クエリなし
    Reranking --> Idle: 並べ替え完了 または リランクのみ中断 または リランク失敗
    Reranking --> Planning: 新しい検索で世代更新
    Reranking --> Fetching: 条件調整で世代更新
```

**中断ボタンの意味はフェーズで切り替わる**:

| フェーズ | ボタン表記 | 呼び出し | 結果表示への影響 |
|---|---|---|---|
| `planning` / `fetching` | 中断 | `cancelSearch()` | 直前の結果へ巻き戻す（スナップショットが存在する） |
| `reranking` | 並べ替えを中断 | `cancelReranking()` | **変更しない**（スナップショットは破棄済み・要件 4.5） |

世代管理は `activeRunID: UUID?` の 1 本で行う。新しい検索または条件調整は `activeRunID` を更新するため、先行するリランキング結果は `isCurrentRun` 判定で棄却される（要件 4.6）。

### ページングの 2 系統分岐

```mermaid
flowchart TD
    A[さらに読み込む] --> B{固定候補集合を保持しているか}
    B -- はい AI 経路 --> C[visibleCount に pageLimit を加算]
    C --> D[固定集合の表示順序から先頭 visibleCount 件を切り出す]
    D --> E[Page を再構築して表示 API 呼び出しなし]
    B -- いいえ AI OFF 経路 --> F[searchIssues を次ページで呼ぶ]
    F --> G[取得結果を既存ページへ連結]
```

AI 経路ではページ送りが**ネットワーク往復も AI 呼び出しも伴わない**ため、要件 5.2 / 5.3 が構造的に満たされる。`Page<Issue>` の生成責務は `RedmineService` から `SearchViewModel` へ移る（AI 経路のみ。AI OFF 経路は従来どおり Service が生成する）。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1, 1.2 | 複数クエリ候補の生成と同義語・英日指示 | SearchPlanningSession, AIPromptCatalogSearch | `plan(query:mode:referenceDate:)`, `searchPlan(_:)` | 検索シーケンス |
| 1.3 | 候補件数・1 件あたり文字数の上限適用 | SearchPlanParser, AIInputBudget | `SearchPlanParser.parse(_:mode:)` | — |
| 1.4 | 各クエリの並行実行と候補 ID 収集 | RedmineService（`searchExpandedIssues`） | `searchExpandedIssues(_:plan:criteria:)` | 検索シーケンス |
| 1.5, 2.5 | HTTP 414 回避 | AIInputBudget, RedmineService, RedmineAPIClient | `candidateSearchQueryMaxCharacters`, `candidatePoolLimit` | — |
| 1.6 | 一部クエリ失敗時の継続 | ExpandedSearchOutcome, RedmineService | `failedQueries` / `executedQueries` | 検索シーケンス |
| 1.7 | 全クエリ失敗時のエラー表示と再実行 | SearchViewModel, SearchPanelView | `resultsState = .error`, 再検索ボタン | フェーズ状態機械 |
| 1.8 | 展開失敗時の単一クエリ縮退 | SearchViewModel | `fallbackPlan(from:)` | フェーズ状態機械 |
| 1.9 | 実行クエリの提示 | SearchViewModel, SearchPanelView | `executedQueries` | — |
| 2.1, 2.2 | 和集合マージと票数保持 | SearchCandidateMerger | `merge(_:limit:)` → `MergedCandidates` | 検索シーケンス |
| 2.3 | 上限超過時の票数順切り詰め | SearchCandidateMerger | `MergedCandidates.didTruncate` | 検索シーケンス |
| 2.4 | 同票時の決定的順序規則 | SearchCandidateMerger | タイブレーク規約（票数→最良順位→ID） | — |
| 2.6 | 候補集合への既存条件フィルタ適用 | RedmineService | `/issues.json` に `issue_id` + criteria | 検索シーケンス |
| 2.7 | 候補 0 件で AI 送信しない | SearchViewModel | `guard !issues.isEmpty` | フェーズ状態機械 |
| 2.8, 5.4 | 切り詰め・上限到達の通知 | SearchNotice, SearchPanelView | `.candidateTruncated` | — |
| 3.1 | 関連度スコア順への並べ替え | SearchRerankingSession, SearchResultOrderer | `rerank(intent:candidates:)`, `apply(ranking:to:)` | 検索シーケンス |
| 3.2 | 入力にチケット実体を用いる | SearchRerankCandidate | `SearchRerankCandidate` 6 フィールド | — |
| 3.3, 3.4 | 未言及候補の末尾保持・件数不変 | SearchResultOrderer | `apply(ranking:to:)` の事後条件 | 検索シーケンス |
| 3.5 | 対象外 ID の除外 | RelevanceRankingParser（既存再利用） | `parse(_:allowedIds:)` | — |
| 3.6 | リランク失敗・中断時に Redmine 順維持 | SearchViewModel | `cancelReranking()`, `baselineOrder` | フェーズ状態機械 |
| 3.7 | スコア・理由の提示 | SearchViewModel, SearchPanelView | `relevanceByID: [Int: RankedIssue]` | — |
| 4.1 | リランク完了を待たない早期表示 | SearchViewModel | 段階 1 コミット | 検索シーケンス |
| 4.2 | 並べ替え進行中の表示と中断手段 | SearchRunPhase, SearchPanelView | `.reranking`, `cancelReranking()` | 中断意味論表 |
| 4.3 | 完了時の並べ替え反映 | SearchViewModel, SearchResultOrderer | `displayOrder` の差し替え | 検索シーケンス |
| 4.4 | リランク中も選択・タブ操作を阻害しない | SearchPanelView | 非モーダルなインジケータ | — |
| 4.5 | リランク中断時に表示順を変えない | SearchViewModel | スナップショット破棄の不変条件 | 中断意味論表 |
| 4.6 | 先行リランク結果を新検索へ適用しない | SearchViewModel | `activeRunID` / `isCurrentRun` | フェーズ状態機械 |
| 5.1 | 候補集合を確定してからリランク | RedmineService, FixedResultSet | `ExpandedSearchOutcome.issues` | 検索シーケンス |
| 5.2, 5.3 | ローカルページングと相対順序の維持 | SearchViewModel, FixedResultSet | `loadNextPage()`, `visibleCount` | ページング分岐 |
| 5.5 | AI OFF は従来ページング | SearchViewModel, RedmineService（既存） | `searchIssues(_:criteria:page:)` | ページング分岐 |
| 6.1, 6.2 | 単一パイプライン・差異は解釈段のみ | SearchViewModel, SearchPlanningSession | `SearchInputMode` による mode 分岐 | 検索シーケンス |
| 6.3 | キーワードモードはフィルタ抽出なし | AIPromptCatalogSearch, SearchPlanParser | `searchPlan(_:)` の keyword 分岐 | — |
| 6.4 | 自然文モードはフィルタ抽出＋展開 | AIPromptCatalogSearch, SearchCriteriaResolver | `searchPlan(_:)` の naturalLanguage 分岐 | — |
| 6.5 | 両モードで同一導線 | SearchPanelView | 単一の `SearchPanelState` | — |
| 7.1, 7.5 | 検索意図の保持と新入力での置換 | SearchIntent, SearchViewModel | `searchIntent` は `submit()` でのみ更新 | — |
| 7.2 | 条件調整後も元の意図でリランク | SearchViewModel | `updateCriteria` が `searchIntent` を触らない | フェーズ状態機械 |
| 7.3 | 条件調整で再解釈リクエストを送らない | SearchViewModel | `updateCriteria` は Planning を起動しない | フェーズ状態機械 |
| 7.4 | 意図未保持時は条件キーワードを使用 | SearchViewModel | `effectiveIntentText(for:)` | — |
| 7.6 | キーワード削除時も意図を保持 | SearchViewModel | 展開クエリの再利用／縮退規則 | — |
| 8.1, 8.2 | AI OFF 時は展開・リランクを行わず送信もしない | SearchViewModel, AIService（既存ガード） | `settingsController.isEnabled` 分岐 | フェーズ状態機械 |
| 8.3 | ON→OFF 切替で進行中リクエストを中断 | AIService（既存 `cancelAll`）, AISettingsController | `cancelAll()` | — |
| 8.4 | 展開失敗時の単一クエリ縮退と通知 | SearchViewModel, SearchNotice | `.queryExpansionUnavailable` | フェーズ状態機械 |
| 8.5 | リランク失敗時の順序維持と通知 | SearchViewModel, SearchNotice | `.rerankingUnavailable` | フェーズ状態機械 |
| 8.6 | 空クエリで AI を呼ばない | SearchViewModel | `guard !query.isEmpty` | — |
| 8.7 | 全文検索 API 非対応時の縮退 | SearchViewModel, RedmineService（既存） | `.unsupported` → `searchIssues` 経路 | フェーズ状態機械 |
| 9.1 | 送信内容を 6 フィールドに限定 | SearchRerankCandidate | 型定義そのものが上限 | — |
| 9.2 | 件数・説明文の上限適用 | AIInputBudget, SearchRerankingInput | `searchRerankCandidateMaxCount` 他 | — |
| 9.3 | 省略前提の指示をプロンプトへ反映 | AIPromptCatalogSearch | `omittedCandidateCount` の注意書き | — |
| 9.4 | プロンプトをカタログへ集約 | AIPromptCatalogSearch | セッションは文字列を持たない | — |
| 9.5 | 同意ゲート未成立なら送信しない | AIService（既存 actor ガード） | `.disabled` / `.notConfigured` | — |
| 9.6 | アクティブサーバーの候補に限定 | SearchViewModel, RedmineService | `RedmineServerContext` の受け渡し | — |
| 10.1, 10.2 | クエリ展開出力の検証と不正候補の除外 | SearchPlanParser | `parse(_:mode:)` の正規化規則 | — |
| 10.3 | スコア範囲と ID 帰属の検証 | RelevanceRankingParser（既存再利用） | `parse(_:allowedIds:)` | — |
| 10.4 | 未検証の内容を使わない | SearchPlanParser, RelevanceRankingParser | `nil` 返却で全体不採用 | — |
| 10.5 | リランク検証失敗でも結果を空にしない | SearchViewModel | 基準線順を維持 | フェーズ状態機械 |
| 11.1 | ゴールデンセットの保持 | SearchGoldenSet（テスト） | `SearchGoldenCase` 配列 | — |
| 11.2 | 展開有無・リランク有無の切替経路 | SearchGoldenHarness（テスト） | フェイク応答の差し替えのみ | — |
| 11.3 | 再現率・上位 N 適合率の算出 | SearchRelevanceMetrics（テスト） | `recall(...)` / `precisionAtN(...)` | — |
| 11.4 | 実 Bedrock・実 Redmine 非接続 | SessionAIServiceMock, DiscoveryRedmineServiceSpy | プロトコル注入 | — |
| 11.5 | 同一入力・同一フェイクで同一順序 | SearchCandidateMerger, SearchResultOrderer, Spy | 決定的タイブレーク＋キー引き当て | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies | Contracts |
|-----------|--------------|--------|--------------|------------------|-----------|
| `SearchCandidateMerger` | Core/Search | 複数クエリの候補を票数付きで和集合マージし上限内へ切り詰める | 2.1, 2.2, 2.3, 2.4, 11.5 | `IssueSearchCandidate` (P0) | Service |
| `SearchResultOrderer` | Core/Search | AI 順序を基準線順序へ統合し件数不変を保証する | 3.1, 3.3, 3.4, 11.5 | `Issue` (P0), `RankedIssue` (P0) | Service |
| `ExpandedSearchPlan` / `ExpandedSearchOutcome` | Core/Search | 複数クエリ取得の入出力契約（部分成功を表現） | 1.4, 1.6, 1.7, 2.3, 5.1 | `Issue` (P0) | State |
| `SearchPlanParser` | Core/AI | 統合解釈の構造化出力を検証し `SearchQueryPlan` を返す | 1.3, 10.1, 10.2, 10.4 | `AIJSONPayloadExtractor` (P0), `SearchInterpretationParser` (P1) | Service |
| `AIPromptCatalog` 検索拡張 | Core/AI | 統合解釈 2 種とリランキングのプロンプトを集約 | 1.2, 6.3, 6.4, 9.3, 9.4 | `AIInputBudget` (P0) | Service |
| `SearchRerankCandidate` / `SearchRerankingInput` | Core/AI | リランキングへ送る最小入力（6 フィールド・上限適用） | 3.2, 9.1, 9.2 | `AIInputBudget` (P0) | State |
| `RedmineService.searchExpandedIssues` | Core/Redmine | 展開クエリの並列実行・マージ・フィルタ適用済み固定集合の取得 | 1.4, 1.5, 1.6, 1.7, 2.5, 2.6, 8.7, 9.6 | `RedmineAPIClient` (P0), `SearchCandidateMerger` (P0) | Service |
| `SearchPlanningSession` | Features/Search | AI 1 回目（フィルタ抽出＋クエリ展開／クエリ展開のみ）の実行と世代管理 | 1.1, 1.8, 6.2, 6.3, 6.4, 8.4 | `AIStructuredTaskRunner` (P0), `SearchPlanParser` (P0) | Service, State |
| `SearchRerankingSession` | Features/Search | AI 2 回目（リランキング）の実行と世代管理 | 3.1, 3.5, 3.6, 8.5, 10.3 | `AIStructuredTaskRunner` (P0), `RelevanceRankingParser` (P0) | Service, State |
| `SearchViewModel` | Features/Search | 2 系統の検索状態機械・検索意図の保持・ローカルページング・通知集約 | 2.7, 4.1–4.6, 5.1–5.5, 6.1, 7.1–7.6, 8.1–8.7, 10.5 | 上記全て (P0) | State |
| `SearchPanelView` / `SearchPanelState` | Features/Search (UI) | 入力モードトグル・2 段階表示・実行クエリ・スコア提示 | 1.9, 2.8, 3.7, 4.2, 4.4, 5.4, 6.5 | `SearchViewModel` (P0), `Core/DesignSystem` (P1) | — |
| `SearchGoldenSet` / `SearchRelevanceMetrics` | Test | 精度検証資産と指標算出 | 11.1–11.5 | テストターゲットのみ | Batch |

### Core/Search（純関数）

#### SearchCandidateMerger

| Field | Detail |
|-------|--------|
| Intent | 複数クエリの `/search.json` 結果を票数付きで和集合マージし、決定的順序で上限内へ切り詰める |
| Requirements | 2.1, 2.2, 2.3, 2.4, 11.5 |

**Responsibilities & Constraints**

- 純粋関数のみ。ネットワーク・時刻・乱数・グローバル状態に触れない。
- 入力は**クエリ順に整列済み**の配列として受け取る。並列実行の完了順に依存してはならない（要件 11.5 の前提）。
- 票数 = そのチケット ID がヒットしたクエリの本数。同一クエリ内の重複 ID は 1 票に丸める。

**Dependencies**

- Inbound: `DefaultRedmineService.searchExpandedIssues` — 候補統合のため (P0)
- Outbound: `IssueSearchCandidate`（Core/Models） (P0)

**Contracts**: Service [x]

##### Service Interface

```swift
/// 1 本のクエリとその全文検索結果（クエリ順に整列して渡す）。
///
/// マージが必要とするのは ID と各クエリ内での順位だけなので、候補の実体ではなく
/// ID 列を持つ。チケット実体は後段の `/issues.json` から得る。
struct QueryCandidateResult: Equatable {
    let query: String
    let candidateIDs: [Int]
}

struct MergedCandidates: Equatable {
    /// 票数降順・決定的タイブレーク済みで limit 以内に収めた候補 ID。
    let orderedIDs: [Int]
    /// 候補 ID ごとの票数（切り詰めで除外された ID は含まない）。
    let votesByID: [Int: Int]
    /// limit により切り詰めが発生したか。
    let didTruncate: Bool
    /// 切り詰め前の一意候補数。
    let totalCandidateCount: Int
}

enum SearchCandidateMerger {
    static func merge(_ results: [QueryCandidateResult], limit: Int) -> MergedCandidates
}
```

- **Preconditions**: `limit >= 0`。`results` はクエリ順に整列済み。
- **Postconditions**:
  - `orderedIDs.count == min(totalCandidateCount, limit)`、`orderedIDs` に重複はない。
  - `votesByID.keys == Set(orderedIDs)`。
  - 順序規則は `票数降順 → 最良順位昇順 → チケット ID 昇順` の全順序。「最良順位」は各クエリ内での 0 始まり index の最小値。
  - `didTruncate == (totalCandidateCount > limit)`。
- **Invariants**: 同一の `results`（同一クエリ順・同一要素順）と同一 `limit` に対し、常に同一の `MergedCandidates` を返す。

**Implementation Notes**

- Integration: 最終キーを ID 昇順に置くことで、`/search.json` の順序が仕様未定義（research.md R3）でも全順序が確定する。
- Validation: 空入力・全クエリ 0 件・`limit = 0` を境界ケースとして単体テストで固定する。
- Risks: 票数は「クエリ展開の質」に依存するため、AI が意味の近すぎるクエリを 5 本出すと票数が均一化して切り詰めの選別力が落ちる。プロンプトで「観点の異なるクエリ」を指示して緩和する。

#### SearchResultOrderer

| Field | Detail |
|-------|--------|
| Intent | AI の関連度ランキングを基準線順序へ統合し、件数不変で未言及候補を末尾に残す |
| Requirements | 3.1, 3.3, 3.4, 11.5 |

**Responsibilities & Constraints**

- 純粋関数のみ。**出力は入力 `baseline` の順列であることを保証する**（要素の追加・削除・重複を行わない）。
- `RelatedIssuesSession` の `compactMap` + スコア閾値による欠落挙動を持ち込まない。スコア閾値による除外は行わない。

**Dependencies**

- Inbound: `SearchViewModel` — リランク結果の適用 (P0)
- Outbound: `Issue`（Core/Models）, `RankedIssue`（Core/AI 既存） (P0)

**Contracts**: Service [x]

##### Service Interface

```swift
enum SearchResultOrderer {
    /// AI ランキングを基準線順序へ統合する。
    /// - Returns: `baseline` の順列。AI が言及した候補が score 降順で先頭、
    ///            残りは `baseline` の相対順序を保ったまま末尾に続く。
    static func apply(ranking: [RankedIssue], to baseline: [Issue]) -> [Issue]
}
```

- **Preconditions**: `baseline` の `Issue.id` は一意。
- **Postconditions**:
  - `Set(result.map(\.id)) == Set(baseline.map(\.id))` かつ `result.count == baseline.count`（要件 3.4）。
  - `ranking` 中の未知 ID・重複 ID（2 回目以降）は無視する（要件 3.5 の二重防御）。
  - 言及済み集合は `score` 降順の**安定ソート**。同点は `ranking` 内の出現順を保つ。
  - 未言及集合は `baseline` の相対順序を保持する（要件 3.3）。
  - `ranking` が空なら `result == baseline`。
- **Invariants**: 同一入力に対し常に同一出力（要件 11.5）。

**Implementation Notes**

- Integration: `RelevanceRankingParser` が既に `allowedIds` で対象外 ID を落としているため、本関数の未知 ID 無視は冗長な安全策として機能する。
- Validation: 「全件言及」「一部言及」「未言及のみ」「同点多数」「空 ranking」を単体テストで固定する。
- Risks: なし（外部 I/O を持たない）。

#### ExpandedSearchPlan / ExpandedSearchOutcome

| Field | Detail |
|-------|--------|
| Intent | 複数クエリ取得の入出力契約。単一 `Result` では表せない部分成功を型で表現する |
| Requirements | 1.4, 1.6, 1.7, 2.3, 5.1 |

**Contracts**: State [x]

##### State Management

```swift
struct ExpandedSearchPlan: Equatable {
    /// 検証・正規化・上限適用済みの展開クエリ。
    /// 空配列は「キーワードを持たないフィルタのみ検索」を表す（/search.json を呼ばない）。
    let queries: [String]
    /// クエリ 1 本あたりの /search.json の limit。
    let candidateLimitPerQuery: Int
    /// マージ後に保持する候補上限（Redmine の issue_id 上限に合わせる）。
    let candidatePoolLimit: Int
}
```

プロジェクト配下検索に使う識別子は `ExpandedSearchPlan` に持たせず、`searchExpandedIssues` が受け取る `criteria.projectId` から導出する（既存 `searchIssues` と同じ `criteria.projectId.map(String.init)`）。計画と条件の二重管理による齟齬を避けるため。

```swift
struct ExpandedSearchOutcome: Equatable {
    /// 条件フィルタ適用済みの固定集合。順序は Redmine 返却順（基準線順）。
    let issues: [Issue]
    /// 候補 ID ごとの票数。リランキング対象の選抜に用いる。
    let votesByID: [Int: Int]
    /// 実際に成功したクエリ（要件 1.9 の提示元）。
    let executedQueries: [String]
    /// 失敗したクエリとその原因（要件 1.6 の可視化）。
    let failedQueries: [FailedSearchQuery]
    /// 候補が candidatePoolLimit で切り詰められたか（要件 2.8 / 5.4）。
    let didTruncateCandidates: Bool
    /// 切り詰め前の一意候補数。
    let totalCandidateCount: Int
}

struct FailedSearchQuery: Equatable {
    let query: String
    let error: AppError
}
```

- **State model**: `ExpandedSearchOutcome` は値型のスナップショット。`SearchViewModel` が `FixedResultSet` へ写して保持する。
- **Persistence & consistency**: 永続化しない。検索ごとに破棄される。
- **Concurrency strategy**: `Sendable` な値型として actor 境界を越える。

### Core/AI

#### AIInputBudget（検索専用定数の追加）

| Field | Detail |
|-------|--------|
| Intent | 検索のクエリ展開・リランキングに固有の外部送信上限を定義する |
| Requirements | 1.3, 1.5, 2.5, 9.2 |

**Contracts**: State [x]

##### State Management

```swift
extension AIInputBudget {
    /// クエリ展開で採用する検索クエリの最大本数。
    static let searchQueryCandidateMaxCount = 5
    /// リランキングへ送る候補チケットの最大件数。
    static let searchRerankCandidateMaxCount = 50
    /// リランキング候補 1 件あたりの説明文の最大文字数。
    static let searchRerankDescriptionMaxCharacters = 200
    /// リランキング候補 1 件あたりの件名の最大文字数。
    static let searchRerankSubjectMaxCharacters = 200
}
```

- 既存 `candidateSearchQueryMaxCharacters = 200` を展開クエリ 1 本の長さ上限として**そのまま再利用**する（要件 1.3 / 1.5）。
- 既存 `discoveryCandidateMaxCount = 20` / `discoveryExcerptMaxCharacters = 300` は関連チケット・重複検出用として無改修で残す。検索は上記の専用定数のみを使う。
- `maxTokens`: `searchPlanning` は 1,024、`searchReranking` は **4,096**（research.md R1 の見積り 3,000〜3,800 トークンに対するヘッドルーム）。

#### AIPromptCatalog 検索拡張

| Field | Detail |
|-------|--------|
| Intent | 統合解釈（2 種）とリランキングのプロンプトを集約し、呼び出し側に文字列を持たせない |
| Requirements | 1.2, 6.3, 6.4, 9.3, 9.4 |

**Dependencies**

- Inbound: `SearchPlanningSession`, `SearchRerankingSession` (P0)
- Outbound: `AIInputBudget` (P0), `AITask` (P0)

**Contracts**: Service [x]

##### Service Interface

```swift
enum SearchInputMode: String, CaseIterable, Identifiable, Hashable {
    case naturalLanguage
    case keyword
    var id: String { rawValue }
}

struct SearchPlanInput: Equatable {
    let query: String                 // searchQueryMaxCharacters で切り詰め済み
    let mode: SearchInputMode
    let referenceDate: Date           // 相対日付の解決基準（naturalLanguage のみ使用）
    let maxQueryCount: Int
    let maxQueryCharacters: Int
    let didTruncateQuery: Bool
}

struct SearchRerankCandidate: Equatable {
    let id: Int
    let subject: String               // searchRerankSubjectMaxCharacters で切り詰め済み
    let descriptionExcerpt: String    // searchRerankDescriptionMaxCharacters で切り詰め済み
    let didTruncateDescription: Bool
    let statusName: String?
    let assigneeName: String?
    let updatedOn: Date?
}

struct SearchRerankingInput: Equatable {
    let intentText: String
    let candidates: [SearchRerankCandidate]   // searchRerankCandidateMaxCount で切り詰め済み
    let omittedCandidateCount: Int
}

extension AIPromptCatalog {
    /// mode により 2 種のシステムプロンプトを出し分ける（AI 呼び出し 1 回目）。
    static func searchPlan(_ input: SearchPlanInput) -> AITask
    /// 検索意図と候補チケット実体から関連度順を得る（AI 呼び出し 2 回目）。
    static func searchReranking(_ input: SearchRerankingInput) -> AITask
}
```

- **Preconditions**: 入力型のイニシャライザが上限適用と `didTruncate*` の算出を行う（呼び出し側で切り詰めない）。
- **Postconditions**: 返す `AITask.kind` は `.searchPlanning(mode:)` または `.searchReranking`。
- **出力スキーマ**:
  - 自然文モード: `{"queries":["string"],"keywords":["string"],"project":"string|null","status":"open|closed|any|ステータス名","assignee":"me|氏名|null","created_from":"yyyy-MM-dd|null","created_to":"yyyy-MM-dd|null","updated_from":"yyyy-MM-dd|null","updated_to":"yyyy-MM-dd|null"}`
  - キーワードモード: `{"queries":["string"]}`
  - リランキング: `{"ranked":[{"id":123,"score":0,"reason":"string"}]}`（既存 `RelevanceRankingParser` と同一スキーマ）
- **プロンプト上の必須指示**:
  - クエリ候補には**同義語および英語・日本語双方の表記**を含める（要件 1.2）。観点の重複するクエリを避ける。
  - クエリは最大 `maxQueryCount` 本、1 本あたり `maxQueryCharacters` 文字以内。1 本の内部は AND 検索として評価される前提で語を選ぶ（OR は別クエリで表現する）。
  - リランキングの `reason` は 40 字以内（出力トークンの上振れ抑制）。`score` は 0〜100 の整数で降順。
  - 候補件数・説明文が省略されている場合は、省略がある前提で判定する旨を注意書きとして挿入する（要件 9.3）。

**Implementation Notes**

- Integration: 既存 `AIPromptCatalogDiscovery.searchInterpretation` は削除し、自然文モードのスキーマへ `queries` を足す形で吸収する。既存 `structuredOutputInstruction`（JSON のみ出力）を共有する。
- Validation: `AITask` の `temperature` は両タスクとも 0.0（決定性優先）。
- Risks: 1 プロンプトで 2 種の情報（フィルタとクエリ）を返させるため、片方の品質が他方に引きずられる可能性がある。パーサー側で `queries` とフィルタを**独立に劣化**させることで影響を局所化する。

#### SearchPlanParser

| Field | Detail |
|-------|--------|
| Intent | 統合解釈の構造化出力を検証し、採用可能なクエリ集合と検索条件ヒントを返す |
| Requirements | 1.3, 10.1, 10.2, 10.4 |

**Contracts**: Service [x]

##### Service Interface

```swift
struct SearchQueryPlan: Equatable {
    /// 検証・正規化・上限適用済みのクエリ候補。空になり得る（要件 1.8 の縮退契機）。
    let queries: [String]
    /// 自然文モードのみ非 nil。キーワードモードでは常に nil（要件 6.3）。
    let interpretation: SearchInterpretation?
}

enum SearchPlanParser {
    /// - Returns: JSON 抽出・デコードに失敗した場合は nil（要件 10.4）。
    static func parse(
        _ responseText: String,
        mode: SearchInputMode,
        maxQueryCount: Int,
        maxQueryCharacters: Int
    ) -> SearchQueryPlan?
}
```

- **Preconditions**: `maxQueryCount >= 1`、`maxQueryCharacters >= 1`。
- **Postconditions（クエリ正規化規則。この順に適用する）**:
  1. 前後空白を除去し、連続空白を単一空白へ正規化する。
  2. `maxQueryCharacters` を超えるものは先頭 `maxQueryCharacters` 文字へ**切り詰める**（要件 1.3）。
  3. 空文字になったものを**除外**する（要件 10.2）。
  4. 大文字小文字を無視した重複を**除外**し、初出のみ残す（要件 10.2）。
  5. `maxQueryCount` を超える分を末尾から**除外**する（要件 1.3 / 10.2）。
- **独立劣化**: 自然文モードで `queries` が空になっても `interpretation` は返す（フィルタは活かす）。逆に日付検証などでフィルタ部分が不正なら `interpretation = nil` として `queries` のみ返す。両方が得られない場合のみ `nil` を返す。
- **Invariants**: `mode == .keyword` のとき `interpretation == nil`。

**Implementation Notes**

- Integration: フィルタ部分のデコードと日付検証は既存 `SearchInterpretationParser` の実装を再利用する（`keywords` / `project` / `status` / `assignee` / 各日付レンジのスキーマは不変）。
- Validation: 「`queries` が空配列」「全て空白文字」「大小文字違いの重複」「6 本以上」「フィルタのみ不正」「JSON 破損」を単体テストで固定する。
- Risks: `maxQueryCharacters` 切り詰めが多バイト文字の途中で起きても Swift の `String.prefix` は書記素単位で安全。

#### AITaskKind の変更

```swift
enum AITaskKind: Hashable {          // Equatable から Hashable へ引き上げ
    // ... 既存 case は据え置き ...
    case searchPlanning(mode: SearchInputMode)   // 追加: 統合解釈（1 回目）
    case searchReranking                          // 追加: リランキング（2 回目）
    // case searchInterpretation は削除
}
```

`Hashable` 化は `SessionAIServiceMock` がタスク種別をキーにフェイク応答を引き当てるために必要（要件 11.5）。associated value（`RewriteStyle` / `SearchInputMode`）はいずれも `String` raw value を持つため準拠は機械的。以後 `AITaskKind` の associated value に非 `Hashable` 型を追加できない制約が入る。

### Core/Redmine

#### RedmineService.searchExpandedIssues

| Field | Detail |
|-------|--------|
| Intent | 展開クエリを並列実行し、票数マージ・切り詰め・条件フィルタを経た固定集合を部分成功込みで返す |
| Requirements | 1.4, 1.5, 1.6, 1.7, 2.5, 2.6, 8.7, 9.6 |

**Responsibilities & Constraints**

- Redmine への往復をこのメソッド内に閉じる。`SearchViewModel` は `RedmineAPIClient` を知らない。
- 既存 `searchIssues(_:criteria:page:)` は**無改修で温存**する（AI OFF 経路・全文検索 API 非対応時の縮退経路）。
- 候補の切り詰めは**マージ直後・`/issues.json` 呼び出し前**に行う（research.md「候補切り詰めのタイミング」の決定）。
- 単一の `RedmineServerContext` のみを扱い、サーバー横断はしない（要件 9.6）。

**Dependencies**

- Inbound: `SearchViewModel` — AI 経路の固定集合取得 (P0)
- Outbound: `RedmineAPIClient.search` / `.issues` (P0), `SearchCandidateMerger.merge` (P0), `RedmineMapper` (P0)

**Contracts**: Service [x]

##### Service Interface

```swift
protocol RedmineService {
    // ... 既存メソッドは不変 ...

    /// 展開クエリで候補を集め、条件フィルタ適用済みの固定集合を返す。
    /// - Returns: 1 本でも成功すれば `.success`（部分成功）。全て失敗した場合のみ `.failure`。
    func searchExpandedIssues(
        _ ctx: RedmineServerContext,
        plan: ExpandedSearchPlan,
        criteria: IssueSearchCriteria
    ) async -> Result<ExpandedSearchOutcome, AppError>
}
```

- **Preconditions**: 各クエリは検証・切り詰め済み（空白のみのクエリを含まない）。`plan.candidatePoolLimit <= PageRequest.maxLimit`。**`plan.queries` は空を許容する**（下記フィルタのみ経路）。
- **Postconditions**:
  - **フィルタのみ経路（`plan.queries.isEmpty`）**: `/search.json` を一切呼ばず、`/issues.json` を `issue_id` 無し・`criteria` ＋ `sort=updated_on:desc` ＋ `limit=candidatePoolLimit` で 1 回だけ呼ぶ。`executedQueries = []`、`votesByID = [:]`、`didTruncateCandidates = (totalCount > candidatePoolLimit)`。これは既存 `searchIssues` の `guard !keywords.isEmpty` による `/issues.json` 直接取得（`RedmineService.swift:156-159`）と同じ挙動を固定集合として再現するものであり、日付・担当者のみの検索の退行を防ぐ（要件 2.6 / 6.4 / 7.6）。
  - 各クエリは `withTaskGroup` で並行実行し、結果は**クエリ順のインデックスで再整列**してから `SearchCandidateMerger.merge` へ渡す（完了順に依存しない＝要件 11.5）。
  - `/issues.json` は `issue_id`（マージ済み ID）＋ `criteria` ＋ `sort=updated_on:desc` ＋ `limit=candidatePoolLimit` で**1 回だけ**呼ぶ（要件 2.6 / 5.1）。
  - `outcome.issues` の順序は `/issues.json` の返却順（＝基準線順）。
  - 1 本以上のクエリが成功した場合、失敗クエリは `failedQueries` に格納して継続する（要件 1.6）。
  - 全クエリが失敗した場合は、最初の失敗の `AppError` を `.failure` として返す（要件 1.7）。全クエリが `.unsupported` の場合は `.unsupported` を返し、呼び出し側の縮退契機とする（要件 8.7）。
  - マージ後の候補が 0 件なら `issues == []` の `.success` を返し、`/issues.json` を呼ばない。
- **Invariants**:
  - URL 長: `q` は 200 文字上限（`candidateSearchQueryMaxCharacters`）、`issue_id` は 100 件上限（`RedmineAPIClient.searchCriteriaQuery` の `prefix(PageRequest.maxLimit)` と `candidatePoolLimit` の二重防御）→ 要件 1.5 / 2.5。
  - 同時実行数は `plan.queries.count`（最大 5 本）。追加のスロットリングは設けない。

##### API Contract

| Method | Endpoint | Request | Response | Errors |
|--------|----------|---------|----------|--------|
| GET | `/search.json` または `/projects/{id}/search.json` | `q`, `issues=1`, `offset`, `limit`（`all_words` は既定の AND） | `SearchResultDTO` のページ | 404 → `.unsupported` へ正規化、401/5xx → `AppError` |
| GET | `/issues.json` | `issue_id`（カンマ区切り最大 100）, criteria 由来のフィルタ, `sort=updated_on:desc`, `limit` | `IssueDTO` のページ | 401/404/5xx → `AppError` |

**Implementation Notes**

- Integration: `DefaultRedmineService` / `RedmineAPIClient` はいずれも actor だが、`URLSession` の `await` 点でアクター再入が起きるため fan-out した HTTP は実際に重畳する。並列化のための nonisolated 層は不要。
- Validation: `MockURLProtocol` による統合テストで「5 本並列 → マージ → 1 回の `/issues.json`」「1 本 404 で残り継続」「全本 404 で `.unsupported`」「`issue_id` が 100 件を超えない」を固定する。
- Risks: `/search.json` の並列本数に対するサーバー側レート制限は未検証（research.md R2）。上限 5 本で保守的に運用し、引き上げは実測後の別変更とする。

### Features/Search

#### SearchPlanningSession

| Field | Detail |
|-------|--------|
| Intent | AI 1 回目（統合解釈）を実行し、検証済みの `SearchQueryPlan` を返す |
| Requirements | 1.1, 1.8, 6.2, 6.3, 6.4, 8.4 |

**Responsibilities & Constraints**

- `SearchInterpretationSession` の構造（`@MainActor` + `ObservableObject` + `AIResponsePhase` + `activeRunID` + `runTask`）をそのまま踏襲する。
- 自セッションのストリームのみを中断する。一括中断は `AIService.cancelAll()` の責務（steering `ai-integration.md`）。
- プロンプト文字列を持たない（要件 9.4）。

**Dependencies**

- Inbound: `SearchViewModel` (P0)
- Outbound: `AIStructuredTaskRunner` (P0), `AIPromptCatalog.searchPlan` (P0), `SearchPlanParser` (P0)

**Contracts**: Service [x] / State [x]

##### Service Interface

```swift
enum SearchPlanOutcome: Equatable {
    case planned(SearchQueryPlan)
    case fallback(reason: FallbackReason)   // FallbackReason は既存定義を SearchRunState.swift へ移設
    case cancelled
}

@MainActor
final class SearchPlanningSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase

    init(runner: AIStructuredTaskRunner)

    func plan(
        query: String,
        mode: SearchInputMode,
        referenceDate: Date
    ) async -> SearchPlanOutcome

    /// 自セッションの進行中リクエストのみを中断する。
    func cancel()
}
```

- **Preconditions**: `query` は trim 済みで非空（空クエリは VM 側で弾く＝要件 8.6）。
- **Postconditions**:
  - `.planned` は `queries` か `interpretation` の少なくとも一方が得られた場合に返す。
  - パース不能は `.fallback(reason: .invalidOutput)`、`.disabled` / `.notConfigured` は `.fallback(reason: .aiUnavailable)`、その他の `AIError` は `.fallback(reason: .failed(error))`、キャンセルは `.cancelled`。
  - 世代不一致（`activeRunID` が更新済み）の場合は `phase` を書き換えない。

##### State Management

- **State model**: `AIResponsePhase`（`idle` / `streaming` / `completed` / `failed`）。読み取りの `LoadState`・保存の `SaveState` と混ぜない。
- **Concurrency strategy**: `@MainActor` 隔離。`runTask` の差し替えで世代を切る。

#### SearchRerankingSession

| Field | Detail |
|-------|--------|
| Intent | AI 2 回目（リランキング）を実行し、検証済みの `[RankedIssue]` を返す |
| Requirements | 3.1, 3.5, 3.6, 8.5, 10.3 |

**Responsibilities & Constraints**

- `SearchPlanningSession` と同型。LLM 呼び出しは**1 回のみ**（チャンク分割しない）。
- 対象は上位 50 件（`searchRerankCandidateMaxCount`）。超過分はセッションへ渡さず、`SearchResultOrderer` が基準線順のまま末尾に残す（要件 3.3 の機構で吸収）。
- `Issue` から `SearchRerankCandidate` への変換（送信フィールドの限定）はセッションが行う（要件 9.1）。

**Dependencies**

- Inbound: `SearchViewModel` (P0)
- Outbound: `AIStructuredTaskRunner` (P0), `AIPromptCatalog.searchReranking` (P0), `RelevanceRankingParser`（既存・無改修） (P0)

**Contracts**: Service [x] / State [x]

##### Service Interface

```swift
enum SearchRerankOutcome: Equatable {
    case ranked([RankedIssue])
    case unavailable(reason: FallbackReason)
    case cancelled
}

@MainActor
final class SearchRerankingSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase

    init(runner: AIStructuredTaskRunner)

    /// - Parameter candidates: 票数順に選抜済みの上位候補（呼び出し側が 50 件以内へ絞る）。
    func rerank(intentText: String, candidates: [Issue]) async -> SearchRerankOutcome

    func cancel()
}
```

- **Preconditions**: `candidates` は非空。`intentText` は非空。
- **Postconditions**:
  - `RelevanceRankingParser.parse(_:allowedIds:)` に `Set(candidates.map(\.id))` を渡し、score 範囲外・対象外 ID を排除する（要件 3.5 / 10.3）。
  - パース失敗は `.unavailable(reason: .invalidOutput)`（要件 10.5 の契機。結果を空にしない）。
  - `.ranked` は空配列を返し得る（AI が 1 件も言及しなかった場合）。この場合 `SearchResultOrderer` は基準線順をそのまま返す。

**Implementation Notes**

- Integration: 既存 `RelatedIssuesSession` の `score >= 30` フィルタと `compactMap` は**持ち込まない**（要件 3.3 / 3.4 と衝突するため）。
- Validation: 「対象外 ID 混入」「score 範囲外」「空 ranked」「JSON 破損」「キャンセル」をセッションテストで固定する。
- Risks: `maxTokens = 4_096` を超えると出力が途中で切れてパース失敗する。要件 10.5 により基準線順へ縮退するため検索は壊れない。実装フェーズで実 Bedrock による実測を 1 度行う。

#### SearchViewModel

| Field | Detail |
|-------|--------|
| Intent | 2 系統の検索状態機械、世代管理、中断意味論の分離、検索意図の保持、ローカルページング、通知集約 |
| Requirements | 2.7, 4.1–4.6, 5.1–5.5, 6.1, 7.1–7.6, 8.1–8.7, 10.5 |

**Responsibilities & Constraints**

- **単一の世代 ID** `activeRunID` で検索全体（計画→取得→リランキング）を通貫管理する。リランキング専用の第 2 の ID は持たない。
- **巻き戻し用スナップショットは段階 1 の結果コミット時点で破棄する**。これが「リランキング中断では表示を変えない」（要件 4.5）の唯一の実装根拠となる不変条件。
- 検索意図は `queryText`（TextField と双方向バインド）と**別のフィールド**に保持する（要件 7）。
- AI 経路では `Page<Issue>` を VM が組み立てる。AI OFF 経路では従来どおり Service が返した `Page` をそのまま使う。
- View にビジネスロジックを漏らさない。

**Dependencies**

- Inbound: `SearchPanelView`, `SearchCriteriaEditorView`, `AppCoordinator` (P0)
- Outbound: `SearchPlanningSession` (P0), `SearchRerankingSession` (P0), `RedmineService` (P0), `SearchCriteriaResolver` (P0), `SearchResultOrderer` (P0), `AISettingsController` (P0)

**Contracts**: State [x]

##### State Management

```swift
enum SearchRunPhase: Equatable {
    case idle
    case planning      // AI 1 回目
    case fetching      // /search.json fan-out と /issues.json
    case reranking     // AI 2 回目（結果は表示済み）
}

struct SearchIntent: Equatable {
    enum Origin: Equatable { case naturalLanguage, keyword }
    let text: String
    let origin: Origin
}

struct SearchNotice: Identifiable, Equatable {
    enum Kind: Hashable {
        case interpretationUnavailable    // 8.4 相当（フィルタ抽出が効かなかった）
        case queryExpansionUnavailable    // 1.8 / 8.4（単一クエリへ縮退）
        case queryExpansionSkipped        // 7.6（キーワード調整のため展開を再利用できない）
        case partialQueryFailure(count: Int)  // 1.6
        case candidateTruncated(total: Int)   // 2.8 / 5.4
        case rerankingUnavailable         // 3.6 / 8.5 / 10.5
    }
    let kind: Kind
    var id: Kind { kind }
    let message: String
}

/// AI 経路で固定した候補集合。ローカルページングの基盤。
struct FixedResultSet: Equatable {
    /// /issues.json の返却順（基準線順）。リランク失敗・中断時に維持される順序。
    let baselineOrder: [Issue]
    /// 表示順序。初期値は baselineOrder、リランク完了時に 1 度だけ差し替える。
    var displayOrder: [Issue]
    let votesByID: [Int: Int]
    let executedQueries: [String]
    /// AI が返したスコアと理由（要件 3.7 の提示元）。
    var relevanceByID: [Int: RankedIssue]
}

@MainActor
final class SearchViewModel: ObservableObject {
    // 入力
    @Published var queryText: String
    @Published var inputMode: SearchInputMode          // 明示トグル（要件 6）

    // 表示状態
    @Published private(set) var criteria: IssueSearchCriteria?
    @Published private(set) var resultsState: LoadState<Page<Issue>>
    @Published private(set) var runPhase: SearchRunPhase
    @Published private(set) var notices: [SearchNotice]
    @Published private(set) var unresolvedHints: [String]
    @Published private(set) var executedQueries: [String]
    @Published private(set) var relevanceByID: [Int: RankedIssue]

    let planningSession: SearchPlanningSession
    let rerankingSession: SearchRerankingSession
    let displayNames: SearchCriteriaDisplayNames
    var onOpenIssue: ((Int) -> Void)?

    // 内部状態
    private var activeRunID: UUID?
    private var rollbackSnapshot: LoadState<Page<Issue>>?   // 段階 1 コミットで nil にする
    private var searchIntent: SearchIntent?                 // 要件 7 の保持先
    private var fixedResultSet: FixedResultSet?             // nil なら AI OFF 経路
    private var visibleCount: Int                           // ローカルページングのカーソル
    private var lastPlanQueries: [String]                   // チップ編集時の再利用元
    private var lastPlanKeywords: [String]                  // 展開クエリの由来キーワード

    // 操作
    func submit() async
    func updateCriteria(_ criteria: IssueSearchCriteria) async
    func loadNextPage() async
    func cancelSearch()        // planning / fetching 用（巻き戻す）
    func cancelReranking()     // reranking 用（表示を変えない）
    func selectResult(_ issueID: Int)
}
```

- **State model**: `resultsState`（表示）／`runPhase`（進行）／`fixedResultSet`（固定集合）／`searchIntent`（意図）を独立した関心事として保持する。既存の `isProcessing` 1 本での表現をやめる。
- **Persistence & consistency**: 永続化しない。シートを閉じると破棄される。
- **Concurrency strategy**: `@MainActor` 隔離。`activeRunID` の更新のみで世代を切り、`isCurrentRun(_:)` を全ての非同期継続点の直後に置く。

##### 実行アルゴリズム（契約）

**`beginRun(rollbackFrom:)`（run 単位の共通前処理）**

`submit()` と `updateCriteria()` の双方が**必ず**最初に呼ぶ。run 単位の派生状態のリセット責務をここ 1 箇所に集約し、前 run の残骸が新しい結果セットに混ざらないことを保証する（不変条件 I4）。

1. `activeRunID = UUID()`、`rollbackSnapshot = rollbackFrom`。
2. `notices = []`、`relevanceByID = [:]`、`executedQueries = []`、`unresolvedHints = []`、`visibleCount = pageLimit`。
3. `fixedResultSet = nil`、`runPhase = .idle`。

`searchIntent` と `lastPlanQueries` / `lastPlanKeywords` は**リセットしない**（run をまたいで生存する。要件 7.2 / 7.3 / 7.6）。

**`submit()`**

1. `cancelSearch()`（前 run を中断し巻き戻す）。`queryText` を trim し空なら何もしない（要件 8.6）。
2. `searchIntent = SearchIntent(text: query, origin: inputMode == .naturalLanguage ? .naturalLanguage : .keyword)`（要件 7.1 / 7.5）。
3. `beginRun(rollbackFrom: resultsState)`（下記の共通前処理）。
4. AI OFF → `criteria = keywordCriteria(query)`、`fixedResultSet = nil`、既存 `searchIssues` 経路へ（要件 5.5 / 8.1 / 8.2）。以降のリランキングは行わない。
5. AI ON → `runPhase = .planning`、`planningSession.plan(query:mode:referenceDate:)`。
   - `.planned(plan)`:
     - 自然文モードで `plan.interpretation != nil` → `SearchCriteriaResolver.resolve` で `criteria` を確定（要件 6.4）。解決結果が `isEmpty` なら `keywordCriteria(query)` へ縮退し `.interpretationUnavailable` を通知。
     - キーワードモード → `criteria = keywordCriteria(query)`（フィルタ抽出を行わない＝要件 6.3）。
     - `plan.queries` が空 → `fallbackQueries(for:)` へ縮退し `.queryExpansionUnavailable` を通知（要件 1.8 / 8.4）。
   - `.fallback` → `criteria = keywordCriteria(query)`、`fallbackQueries(for:)` へ縮退、`.queryExpansionUnavailable`（＋自然文モードなら `.interpretationUnavailable`）を通知（要件 8.4）。
   - `.cancelled` → 何もせず終了。
6. `lastPlanQueries` / `lastPlanKeywords` を保存し、`runQueries(_:criteria:runID:)` へ進む。

**`fallbackQueries(for criteria:)`（単一クエリ縮退の共通規則）**

`criteria.keywords` を trim・空要素除去のうえ空白連結する。**結果が空文字なら空配列を返す**（`[""]` を決して生成しない）。

- 非空 → `[連結文字列]` の単一クエリ。既存 `normalizedKeywords`（`RedmineService.swift:488-493`）と同じ正規化規則を用いる。
- 空 → `[]`。これは**キーワードを持たない「フィルタのみ検索」**であり、`searchExpandedIssues` のフィルタのみ経路へ入る。`SearchInterpretationParser` は空白除去後に `keywords` が空配列になり得るため（`SearchInterpretationParser.swift:47-49`）、「先月更新されたチケット」のように日付・担当者だけが抽出される自然文で実際に発生する。要件 7.6 のキーワード全削除操作も同じ経路に入る。

**`runQueries(_:criteria:runID:)`（段階 1）**

1. `runPhase = .fetching`、`resultsState = .loading`。
2. `redmineService.searchExpandedIssues(ctx, plan:, criteria:)`。
3. 世代確認（`isCurrentRun`）。
4. `.failure(.unsupported)` → 既存 `searchIssues(_:criteria:page:)` 経路へ透過的に縮退（要件 8.7）。`fixedResultSet = nil` として AI OFF 経路と同じ Redmine ページングになる。**この run ではリランキングを起動せず**（不変条件 I7）、`.rerankingUnavailable` を通知して `runPhase = .idle` で終了する。固定集合が無い状態で並べ替えると 1 ページ目だけが関連度順・2 ページ目以降が Redmine 順となり、本仕様が解決対象とするページング破綻（要件 5.1 / 5.3）が再発するため。
5. `.failure(other)` → `resultsState = .error(error)`（要件 1.7）。`runPhase = .idle`。
6. `.success(outcome)`:
   - `fixedResultSet` を構築（`baselineOrder = displayOrder = outcome.issues`）。
   - `visibleCount = pageLimit`、`resultsState = .loaded(page(from:))` で**即時表示**（要件 4.1）。
   - **`rollbackSnapshot = nil`**（ここから先は巻き戻さない）。
   - `executedQueries = outcome.executedQueries`（要件 1.9）。
   - `outcome.failedQueries` が非空 → `.partialQueryFailure` を通知（要件 1.6）。
   - `outcome.didTruncateCandidates` → `.candidateTruncated` を通知（要件 2.8 / 5.4）。
   - `outcome.issues` が空 → `runPhase = .idle` で終了。**リランキングを送信しない**（要件 2.7）。
   - `outcome.executedQueries` が空（フィルタのみ経路）→ `runPhase = .idle` で終了。**リランキングを送信しない**。検索意図が日付・担当者などの条件表現のみで、関連度判定の材料になるキーワードが存在しないため、候補 50 件の外部送信に見合う効果がない（要件 9.1 / 9.2 の最小化を優先）。通知は出さない（失敗ではなく適用対象外であり、`.rerankingUnavailable` を出すと誤解を招く）。
   - それ以外 → 段階 2 へ。

**`rerank(runID:)`（段階 2）**

0. **事前条件**: `fixedResultSet != nil` かつ `executedQueries` が非空。満たさない run では呼ばれない（不変条件 I7）。
1. `runPhase = .reranking`。
2. 対象選抜: `fixedResultSet.baselineOrder` を `votesByID` の降順（同票は `baselineOrder` の相対順）で並べ、先頭 `searchRerankCandidateMaxCount` 件を取る。
3. 意図テキスト: `searchIntent?.text` ?? `criteria.keywords.joined(separator: " ")`（要件 7.4）。
4. `rerankingSession.rerank(intentText:candidates:)`。
5. 世代確認。世代が変わっていれば結果を**破棄**する（要件 4.6）。
6. `.ranked(ranking)` → `displayOrder = SearchResultOrderer.apply(ranking:to: baselineOrder)`、`relevanceByID` を更新、`resultsState` を再構築（要件 3.1 / 4.3 / 3.7）。
7. `.unavailable` → `displayOrder` は据え置き、`.rerankingUnavailable` を通知（要件 3.6 / 8.5 / 10.5）。
8. `.cancelled` → 何もしない（要件 4.5）。
9. `runPhase = .idle`、`activeRunID = nil`。

**`updateCriteria(_:)`（チップ編集）**

1. `cancelSearch()`。`criteria` を差し替え、`beginRun(rollbackFrom: resultsState)` を呼ぶ。前 run の `notices` / `relevanceByID` / `executedQueries` はここで必ずクリアされる（不変条件 I4。クリアを怠ると前 run のスコア・理由が新しい結果セットに対して表示され続ける）。
2. **AI 計画リクエストを送信しない**（要件 7.3）。`searchIntent` を変更しない（要件 7.2 / 7.6）。
3. クエリ集合の決定:
   - `criteria.keywords` が `lastPlanKeywords` と等しい（順序無視・trim 後比較）→ `lastPlanQueries` を再利用する。
   - 異なる → `fallbackQueries(for: criteria)` へ縮退し、`.queryExpansionSkipped` を通知する。キーワードが全削除された場合は空配列となりフィルタのみ経路へ入る（要件 7.6）。
4. AI ON なら `runQueries` → `rerank`、AI OFF なら既存 `searchIssues` 経路。

**`loadNextPage()`**

- `fixedResultSet != nil` → `visibleCount = min(visibleCount + pageLimit, displayOrder.count)` とし、`Page(items: Array(displayOrder.prefix(visibleCount)), offset: 0, limit: visibleCount, totalCount: displayOrder.count)` を再構築する。**API 呼び出しも AI 呼び出しも行わない**（要件 5.2 / 5.3）。
- `fixedResultSet == nil` → 既存の `searchIssues(_:criteria:page:)` による追加取得と連結（要件 5.5）。

**`cancelSearch()` / `cancelReranking()`**

| メソッド | 対象フェーズ | 動作 |
|---|---|---|
| `cancelSearch()` | `planning`, `fetching`（`idle` でも安全） | `activeRunID = nil`、両セッションの `cancel()`、`rollbackSnapshot` があれば `resultsState` を巻き戻して `rollbackSnapshot = nil`、`runPhase = .idle` |
| `cancelReranking()` | `reranking` | `activeRunID = nil`、`rerankingSession.cancel()` のみ、`resultsState` と `fixedResultSet` は**不変**、`runPhase = .idle` |

`rollbackSnapshot` は段階 1 コミットで `nil` になっているため、仮に `reranking` 中に `cancelSearch()` が呼ばれても表示は巻き戻らない。中断意味論は**フェーズ分岐と不変条件の二重**で守られる。

**Implementation Notes**

- Integration: `AppCoordinator.presentSearch()` は 2 セッションを注入する。`dismissSearch()` は `cancelSearch()` を呼ぶ（シートを閉じる際は表示状態を保つ必要がない）。
- Validation: 「リランク中断後も結果が残る」「新検索が先行リランクを棄却する」「AI 経路のページ送りで Service が呼ばれない」を VM テストで固定する。
- Risks: 既存 `SearchViewModelTests` の巻き戻し前提ケースが壊れる。タスク側で既存テストの再定義を明示的に計上する。

#### SearchPanelView / SearchPanelState

| Field | Detail |
|-------|--------|
| Intent | 入力モードトグル、2 段階表示、実行クエリ・スコア・通知の提示 |
| Requirements | 1.9, 2.8, 3.7, 4.2, 4.4, 5.4, 6.5 |

**Contracts**: （新規境界なし。summary 行 + 実装メモのみ）

**Implementation Notes**

- `SearchPanelState` の分解:
  ```swift
  struct SearchPanelState: Equatable {
      let issues: [Issue]
      let isSearching: Bool     // planning / fetching / .loading（検索ボタンを無効化する条件）
      let isReranking: Bool     // 一覧は操作可能なまま（要件 4.4）
      let showsEmptyState: Bool
      let errorMessage: String?
      let canLoadMore: Bool

      init(resultsState: LoadState<Page<Issue>>, runPhase: SearchRunPhase)
  }
  ```
  検索ボタンの `disabled` は `isSearching` のみに依存させる（リランク中も再検索できる＝要件 4.4 の趣旨）。
- **入力モードトグル**: 検索バー内に `Picker(selection: $viewModel.inputMode)`（`.segmented`、accessibility id `searchInputModePicker`）を置く。AI OFF のときは `disabled(true)` とし、キーワード検索である旨をプレースホルダで示す（要件 8.1 と整合）。自動判定・AI ON/OFF への読み替えは行わない。
- **リランク中の表示**: 結果一覧の上に `LoadingRow("関連度で並べ替え中...")` と「並べ替えを中断」ボタン（`searchRerankCancelButton` → `cancelReranking()`）を非モーダルに配置する。一覧・選択・タブで開く操作は一切ブロックしない（要件 4.4）。
- **検索全体の中断**: `isSearching` のとき「中断」ボタン（`searchCancelButton` → `cancelSearch()`）を出す。ボタンは同時に 1 種類しか出ない。
- **実行クエリの提示**: `viewModel.executedQueries` を `ChipView` の横並びで表示（`searchExecutedQueries`）。要件 1.9。
- **スコア・理由の提示**: 結果カード内に `relevanceByID[issue.id]` があればスコア（`searchResultScore-<id>`）と理由（1 行省略表示）を副次行として置く。要件 3.7。
- **通知**: `viewModel.notices` を `MessageRow` の縦積みで描画する。`SearchNotice.Kind` が `id` なので同種通知は多重化しない。
- 色・余白・フォントは `DesignTokens` を参照し、リテラルを書かない（steering `tech.md`）。

### Test（テストターゲット）

#### SearchGoldenSet / SearchRelevanceMetrics / SearchGoldenHarness

| Field | Detail |
|-------|--------|
| Intent | クエリ展開・リランキングの精度改善を実 Bedrock／実 Redmine なしで再現可能に測定する |
| Requirements | 11.1, 11.2, 11.3, 11.4, 11.5 |

**Contracts**: Batch [x]

##### Batch / Job Contract

```swift
struct SearchGoldenCase: Equatable {
    let id: String
    let query: String
    let inputMode: SearchInputMode
    /// 期待ヒットチケット ID（要件 11.1）。
    let expectedIssueIDs: Set<Int>
    /// フェイク AI が返す展開クエリ。
    let plannedQueries: [String]
    /// フェイク /search.json の応答（クエリ文字列キー）。
    let candidatesByQuery: [String: [IssueSearchCandidate]]
    /// フェイク /issues.json が返すチケット実体（基準線順）。
    let issuePool: [Issue]
    /// フェイク AI が返すリランキング結果。
    let rankedIDs: [Int]
}

struct SearchGoldenConfiguration: Equatable {
    let usesQueryExpansion: Bool   // false なら展開クエリを 1 本に固定
    let usesReranking: Bool        // false ならリランクを .disabled で失敗させる
}

enum SearchRelevanceMetrics {
    static func recall(expected: Set<Int>, results: [Int]) -> Double
    static func precisionAtN(expected: Set<Int>, results: [Int], n: Int) -> Double
}
```

- **Trigger**: `SearchGoldenSetTests` から `SearchGoldenConfiguration` の 4 通り（展開 ON/OFF × リランク ON/OFF）で同一ケースを実行する。
- **Input / validation**: ゴールデンセットは Swift 定数（`project.yml` の `resources:` 配線を避ける＝決定 6）。
- **Output / destination**: 各構成の `Recall` と `Precision@5` を算出し、`展開 ON` が `展開 OFF` 以上の Recall、`リランク ON` が `リランク OFF` 以上の `Precision@5` になることを assert する。
- **Idempotency & recovery**: `usesQueryExpansion = false` / `usesReranking = false` は**プロダクション側のテスト専用フラグではなく**、フェイク応答の差し替え（単一クエリ計画 / `.failure(.disabled)`）で表現する。プロダクションコードにテスト分岐を持ち込まない（要件 11.2 / 11.4）。

**Implementation Notes**

- Integration:
  - `DiscoveryRedmineServiceSpy` に `candidateResultsByQuery: [String: Result<[IssueSearchCandidate], AppError>]` を追加し、キー引き当てを優先する（既存の配列引き当ては後方互換で残す）。並列 fan-out の完了順に依存しなくなる（要件 11.5）。
  - `SessionAIServiceMock` に `plansByKind: [AITaskKind: StreamPlan]` を追加し、`AITaskKind` キーで応答を引き当てる（既存の FIFO も後方互換で残す）。
  - `ServerManagementTestSupport.swift` の `extension RedmineService` に `searchExpandedIssues` の既定実装（空の `ExpandedSearchOutcome` を返す）を追加し、既存フェイク 9 個を無改修に保つ。
- Validation: 同一ケース・同一構成を 2 回実行して結果順序が一致することを assert する（要件 11.5）。
- Risks: ケース数が増えると Swift 定数の可読性が落ちる。8〜12 件を上限の目安とし、超える場合は JSON 化を再検討する。

## Data Models

### Domain Model

本機能は永続化を持たない。ドメインの追加はすべて**検索 1 回のライフサイクルに閉じた値型**である。

```mermaid
graph LR
    SearchIntent --> SearchQueryPlan
    SearchQueryPlan --> ExpandedSearchPlan
    ExpandedSearchPlan --> ExpandedSearchOutcome
    ExpandedSearchOutcome --> FixedResultSet
    RankedIssue --> FixedResultSet
    FixedResultSet --> PageOfIssue
```

**集約とライフサイクル**:

- **`SearchIntent`（意図）**: `submit()` でのみ生成・置換される。`updateCriteria()` は読み取り専用（要件 7.2 / 7.3 / 7.6）。検索セッション（シート）が閉じるまで生存する。
- **`SearchQueryPlan`（計画）**: AI 1 回目の検証済み出力。`ExpandedSearchPlan` へ変換された後は `lastPlanQueries` / `lastPlanKeywords` として保持され、チップ編集時の再利用元になる。
- **`FixedResultSet`（固定集合）**: 段階 1 で確定し、リランキング完了時に `displayOrder` と `relevanceByID` のみが更新される。`baselineOrder` は**生成後に不変**。
- **`Page<Issue>`**: AI 経路では `FixedResultSet.displayOrder` の prefix から VM が導出する派生値であり、状態として保持しない。

**不変条件（ビジネスルール）**:

| # | 不変条件 | 根拠要件 |
|---|---|---|
| I1 | `displayOrder` は常に `baselineOrder` の順列（件数・要素集合が一致） | 3.3, 3.4 |
| I2 | `baselineOrder` は生成後に変更されない | 3.6, 4.5, 8.5, 10.5 |
| I3 | `rollbackSnapshot != nil` ⟺ 段階 1 の結果が未コミット | 4.5 |
| I4 | `relevanceByID.keys ⊆ Set(baselineOrder.map(\.id))`（run 開始時の `beginRun` で必ず空にする） | 3.5, 10.3 |
| I5 | `votesByID.keys == Set(切り詰め後の候補 ID)` かつ値は 1 以上。ただし**フィルタのみ経路では `votesByID` は空**（票の概念が無い） | 2.2, 2.3 |
| I6 | 同一入力・同一 AI 応答・同一 Redmine 応答 ⟹ 同一 `displayOrder` | 11.5 |
| I7 | リランキングは `fixedResultSet != nil` かつ `executedQueries` が非空の run でのみ起動する（全文検索 API 非対応の縮退経路・フィルタのみ経路では起動しない） | 5.1, 5.3, 8.7 |

### Data Contracts & Integration

**外部送信ペイロード（AI 1 回目 / 統合解釈）**

| 項目 | 送信内容 | 上限 |
|---|---|---|
| 検索文 | ユーザー入力の自然文またはキーワード列 | `searchQueryMaxCharacters = 2_000` |
| 基準日 | `yyyy-MM-dd`（相対日付の解決用。自然文モードのみ） | — |

チケットデータは一切送信しない。

**外部送信ペイロード（AI 2 回目 / リランキング）**

| 項目 | 送信内容 | 上限 | 根拠要件 |
|---|---|---|---|
| 検索意図 | `SearchIntent.text`（未保持時は条件キーワード連結） | `searchQueryMaxCharacters` | 7.4, 9.1 |
| 候補 ID | チケット ID | 50 件 | 9.1, 9.2 |
| 件名 | `Issue.subject` | 200 字 | 9.1, 9.2 |
| 説明冒頭 | `Issue.description` の冒頭 | 200 字 | 9.1, 9.2 |
| ステータス | `Issue.status?.name` | — | 9.1 |
| 担当者 | `Issue.assignedTo?.displayName` | — | 9.1 |
| 更新日 | `Issue.updatedOn`（ISO8601） | — | 9.1 |

`priorityName` / `dueDate` / `journals` / 添付・カスタムフィールドは**送信しない**。省略が発生した場合はプロンプト内に注意書きを挿入する（要件 9.3）。

**Redmine 側のデータ契約**は既存 DTO（`SearchResultDTO` / `IssueDTO`）と `RedmineMapper` を無改修で用いる。新規 DTO はない。

## Error Handling

### Error Strategy

「精度改善のための追加処理が検索そのものの可用性を下げてはならない」（要件 8 の Objective）を設計原則とし、**AI 由来の失敗はすべて非致命**として扱う。致命的になり得るのは Redmine への到達失敗のみ。

### 縮退マトリクス

| 障害 | 検知点 | 縮退動作 | 通知 | 要件 |
|---|---|---|---|---|
| AI 無効／同意未取得 | `AIService` 送信前ガード（`.disabled` / `.notConfigured`） | 通常のキーワード検索（既存 `searchIssues`）。外部送信ゼロ | プレースホルダで表現 | 8.1, 8.2, 9.5 |
| AI ON→OFF 切替 | `AISettingsController` → `AIService.cancelAll()` | 進行中の計画・リランクを中断 | — | 8.3 |
| 統合解釈の AI 失敗 | `SearchPlanOutcome.fallback` | `keywordCriteria(query)` ＋ 単一クエリ検索 | `.interpretationUnavailable`, `.queryExpansionUnavailable` | 1.8, 8.4 |
| 統合解釈の出力検証失敗 | `SearchPlanParser` が `nil` | 同上（未検証の内容を一切使わない） | 同上 | 10.1, 10.4 |
| クエリ候補が 0 件 | `SearchQueryPlan.queries.isEmpty` | 解釈済みキーワード連結の単一クエリ | `.queryExpansionUnavailable` | 1.8 |
| クエリの一部が失敗 | `ExpandedSearchOutcome.failedQueries` | 成功分のみで継続 | `.partialQueryFailure(count:)` | 1.6 |
| 全クエリが失敗 | `searchExpandedIssues` の `.failure` | `resultsState = .error` ＋ 再検索導線 | エラー行 | 1.7 |
| 全文検索 API 非対応 | 全クエリが `.unsupported` | 既存 `searchIssues` 経路（内部で件名部分一致へ透過縮退）。**リランキングを起動しない**（I7） | `.rerankingUnavailable` | 8.7, 5.1, 5.3 |
| キーワードが存在しない | `fallbackQueries` が `[]` を返す | フィルタのみ経路（`/issues.json` を `issue_id` 無しで 1 回）。**リランキングを起動しない**（I7） | — | 1.8, 6.4, 7.6, 2.6 |
| 候補が上限で切り詰め | `didTruncateCandidates` | 上限内のみを対象 | `.candidateTruncated(total:)` | 2.8, 5.4 |
| 候補 0 件 | `outcome.issues.isEmpty` | リランキングを送信しない・空状態表示 | 空状態行 | 2.7 |
| リランクの AI 失敗 | `SearchRerankOutcome.unavailable` | 基準線順を維持 | `.rerankingUnavailable` | 3.6, 8.5 |
| リランクの出力検証失敗 | `RelevanceRankingParser` が `nil` | 基準線順を維持（結果を空にしない） | `.rerankingUnavailable` | 10.3, 10.5 |
| リランクのユーザー中断 | `cancelReranking()` | 表示を一切変更しない | — | 4.5 |
| 検索全体のユーザー中断 | `cancelSearch()` | 直前の結果へ巻き戻す | — | — |
| 空クエリでの実行 | `submit()` の guard | AI リクエストを送信しない | — | 8.6 |

**エラー分類の対応**:

- **User Errors**: 空クエリ（送信抑止）、解決できない条件ヒント（`unresolvedHints` を警告表示、既存挙動を維持）。
- **System Errors**: Redmine の 401/404/5xx・ネットワーク断は `AppError` として `resultsState = .error` に反映。文言は既存 `SearchPanelState.message(for:)` を再利用。
- **Business Logic Errors**: 構造化出力の検証失敗は「未検証の内容を使わない」＋「結果を空にしない」の 2 原則で処理する（要件 10.4 / 10.5）。

### Monitoring

- 既存 `Log.network` を踏襲し、(a) 展開クエリの本数と部分失敗、(b) 候補切り詰めの発生と切り詰め前件数、(c) リランキングのパース失敗、を `notice` レベルで記録する。
- **検索文・チケット本文・AI 応答本文はログに出さない**（業務データの流出防止）。記録するのは件数・種別・エラー種別のみ。

## Testing Strategy

### Unit Tests

1. `SearchCandidateMergerTests` — 票数集計、同票時のタイブレーク全順序、`limit` 切り詰めと `didTruncate`、同一クエリ内重複の 1 票丸め、入力順を入れ替えても結果が同一（要件 2.1–2.4, 11.5）。
2. `SearchResultOrdererTests` — 件数不変、未言及候補の末尾保持と相対順序維持、未知 ID・重複 ID の無視、同点の安定ソート、空 ranking（要件 3.1, 3.3–3.5, 11.5）。
3. `SearchPlanParserTests` — 空文字・重複・上限超過の除外、文字数切り詰め、`queries` とフィルタの独立劣化、キーワードモードで `interpretation == nil`、JSON 破損で `nil`（要件 1.3, 6.3, 10.1, 10.2, 10.4）。
4. `AIPromptCatalogSearchTests` — 送信フィールドが 6 項目に限定されること、省略時の注意書き挿入、`maxTokens` の値、mode によるシステムプロンプトの出し分け（要件 9.1–9.4, 6.3, 6.4）。
5. `SearchRelevanceMetricsTests` — `Recall` / `Precision@N` の境界（期待 0 件、結果 0 件、N > 件数）（要件 11.3）。

### Integration Tests

1. `SearchExpandedIssuesTests`（`MockURLProtocol`） — 5 本並列 → マージ → `/issues.json` 1 回、`issue_id` が 100 件を超えない、`q` が 200 文字を超えない、1 本 404 で継続、全本 404 で `.unsupported`（要件 1.4–1.7, 2.5, 2.6, 8.7）。
2. `SearchPlanningSessionTests` / `SearchRerankingSessionTests`（`SessionAIServiceMock`） — 成功・パース失敗・`AIError` 各種・キャンセル・世代切替時の `phase` 遷移（要件 1.1, 3.1, 3.5, 8.4, 8.5, 10.3）。
3. `SearchViewModelTests` — 段階 1 の即時表示、段階 2 の並べ替え反映、**リランク中断で表示が変わらない**、新検索が先行リランクを棄却、AI 経路のページ送りで Service が呼ばれない、AI OFF で従来ページング、チップ編集で計画 AI が呼ばれない、キーワード変更時の単一クエリ縮退（要件 4.1–4.6, 5.2–5.5, 7.2, 7.3, 7.6）。
4. `AIDiscoveryCrossCuttingTests`（既存を拡張） — AI OFF 時に検索経路から外部送信が発生しないこと、`cancelAll()` で計画・リランクが中断されること（要件 8.1–8.3, 9.5）。

### E2E / UI Tests

検索の XCUITest は現状存在せず、本仕様でも新設しない（UI 変更の破壊リスクは単体テストで捕捉する）。既存の AI 系 XCUITest（フェイク注入）には影響しない。

### Performance / Load

1. `/search.json` の並列本数は 5 本固定。同時実行数の上限をテストで固定する。
2. リランキング入力の実トークン量は実装フェーズで実 Bedrock により 1 度実測し、`maxTokens = 4_096` の妥当性を確認する（超過時は `searchRerankCandidateMaxCount` を 30 へ下げる）。
3. AI 経路のページ送りで Service 呼び出しが 0 回であることを assert する（レイテンシ要件の構造的保証）。

## Security Considerations

本機能に固有の判断のみを記す（オプトイン・同意ゲート・Keychain 分離などの基盤統制は steering `ai-integration.md` に従う）。

- **送信量の増加を型で抑える**: リランキングは候補チケットの本文を外部（AWS Bedrock）へ送るため、送信可能なフィールドを `SearchRerankCandidate` の 6 項目に**型として制限**する。`Issue` をそのまま渡す API は設けない（要件 9.1）。
- **件数と文字数の二重上限**: 候補 50 件・説明 200 字・件名 200 字を `AIInputBudget` の定数として一元管理し、プロンプト構築側で必ず適用する（要件 9.2）。
- **省略の明示**: 上限により省略が発生した場合、その事実をプロンプトに書き込む。AI に「全件を見た」と誤認させない（要件 9.3）。
- **スコープの限定**: 展開・リランキングの対象は現在アクティブな `RedmineServerContext` から取得した候補のみ。サーバー横断は行わない（要件 9.6）。
- **ログの非記録**: 検索文・チケット本文・AI 応答をログへ出さない。
- **AI OFF 時の完全遮断**: `AIService`（actor）の送信前ガードにより、有効化・同意・接続設定のいずれかが欠ければ外部送信は発生しない。検索側に独自のバイパス経路を作らない（要件 8.2 / 9.5）。

## Performance & Scalability

- **体感レイテンシ**: AI 呼び出しは直列 2 回だが、段階 1（計画 + 取得）完了時点で一覧を表示するため、ユーザーが結果を見始めるまでの時間は「AI 1 回 + Redmine 2 往復」に留まる。リランキングの待ち時間は一覧操作をブロックしない（要件 4.1 / 4.4）。
- **Redmine 往復回数**: AI 経路 1 検索あたり `/search.json` × クエリ本数（並列・最大 5）＋ `/issues.json` × 1。ページ送りは 0 往復（要件 5.2）。
- **上限値の根拠**: 展開クエリ 5 本（レート制限未検証のため保守的、research.md R2）、候補プール 100 件（Redmine `issue_id` 上限）、リランキング 50 件（出力トークン見積り 3,000〜3,800 に対し `maxTokens = 4_096`、research.md R1）。
- **スケール方針**: 候補プールを 100 件超へ拡張する（`/issues.json` のチャンク実行）、リランキングをチャンク分割する、のいずれも本仕様では採らない。必要になった場合は実測に基づく別仕様とする。

## Supporting References

- `.kiro/specs/ai-search-relevance/research.md` — `/search.json` の順序仕様（R3）、トークン量見積り（R1）、並列本数（R2）、指標定義（R4）、UI 部品（R5）、および採用/不採用の設計判断の詳細。
- `.kiro/specs/ai-search-relevance/gap-analysis.md` — ブラウンフィールド在庫、要件別ギャップ種別、改修対象ファイル一覧。
- `.kiro/steering/ai-integration.md` — AI セッションパターン、送信前ガード、プロンプトカタログ規約、テスト戦略。
- `.kiro/steering/structure.md` — フィーチャーファースト配置、ターゲット構成、xcodegen 運用。
- [Rest Search - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Search) — `/search.json` のパラメータと応答。
- [Rest Issues - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Issues) — `/issues.json` の `issue_id` / `sort` / `limit`。
