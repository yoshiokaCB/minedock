# Technical Design Document — ai-search-discovery

## Overview

**Purpose**: 本機能は、minedock の利用者（複数 Redmine サーバーを日常参照する開発者・PM）に対し、AI を活用した検索・発見体験（フェーズ2）を提供する。自然文からの検索条件変換と検索実行、表示中チケットの関連チケット提示、起票前の重複チケット検出、選択中プロジェクトの現状サマリー生成の 4 機能により、目的チケットへの到達時間と状況把握コストを削減する。

**Users**: AI 機能をオプトインしたユーザーは自然文検索・関連チケット・重複警告・サマリーを利用する。AI 無効のユーザーは通常のキーワード検索のみが動作し、外部送信は一切発生しない。

**Impact**: ai-input-assist で確立した AI 基盤（`Core/AI`）と Redmine クライアント（`Core/Redmine`）を拡張する。新規に Redmine 検索 API（`/search.json`）統合・構造化出力パーサー群・検索/発見系の Feature モジュールを追加し、`AppCoordinator` に検索・サマリーの提示導線を追加する。埋め込み・ローカルインデックスは導入しない。

### Goals

- 自然文クエリを構造化検索条件（`IssueSearchCriteria`）へ AI 変換し、Redmine API のみで再検索可能な形で提示・手動調整できるようにする
- 関連チケット・重複検出・プロジェクトサマリーを「Redmine 検索/集約 + AI 解釈・ランク付け」の 2 段構成で実現する
- AI 無効時のグレースフルデグラデーション（キーワード検索フォールバック・発見系 UI の非表示）と外部送信ゼロを保証する
- AI の構造化出力（JSON）をパーサーで検証し、検証失敗時に誤検索・誤警告を起こさない

### Non-Goals

- 埋め込み（embeddings）・ベクトル検索・ローカル検索インデックスの導入
- サーバー横断検索（複数サーバーの同時検索）
- AI 設定 UI・オプトイン/同意ゲートそのものの変更（ai-input-assist で確立済み）
- フェーズ3 機能（次アクション提案・定例レポート・停滞チケット検出・一括操作）
- Redmine サーバー側検索機能の拡張

## Boundary Commitments

### This Spec Owns

- 自然言語検索の UI・検索条件変換・検索実行・結果表示・条件手動調整（`Features/Search/`）
- 関連チケット表示・重複チケット検出・プロジェクトサマリーのセッションと UI（`Features/AIDiscovery/`）
- 検索・発見系プロンプトとその構造化出力パーサー（`Core/AI` への追加分）
- Redmine 検索 API（`/search.json`）統合と検索条件クエリ・プロジェクト集約の取得（`Core/Redmine` への追加分）
- 検索・発見に関する `AppCoordinator` の提示導線（検索シート・サマリー提示・コンポーザ維持のままタブを開く調停）

### Out of Boundary

- `AIService` の送信前ガード・`BedrockStreamingClient`・`AIErrorText`・Keychain 認証情報管理の変更（既存を再利用。変更しない）
- `AISettingsController` / AI 設定 UI・同意フローの変更
- 既存のチケット一覧フィルタ UI（`IssueFilterView`）の置き換え（本機能の検索は独立した導線）
- チケット編集・起票の保存ロジック（`IssueComposerViewModel.create()` の作成処理自体は変更しない。前段に検出を挿すのみ）

### Allowed Dependencies

- `Core/AI`: `AIService`（送信前ガード込み）・`AIPromptCatalog`・`AIInputBudget`・`AIResponsePhase`・`AIError`/`AIErrorText`
- `Core/Redmine`: `RedmineService` / `RedmineAPIClient` / `RedmineMapper`（本 spec で拡張）
- `Core/Models`・`Core/DesignSystem`（DesignTokens / Chips / Card）・`Core/Common`（`LoadState`）
- `AppCoordinator` の調停パターン（`openIssue` / シート提示 / サーバー切替連鎖）
- 依存制約: Feature 層から aws-sdk-swift・DTO を直接参照しない（SDK 境界・Service ファサードを維持）

### Revalidation Triggers

- `AIService` / `BedrockStreamingClient` のプロトコル形状変更
- `IssueSearchCriteria` / 構造化出力 JSON スキーマの変更（パーサー・プロンプト・UI の三者整合が必要）
- `RedmineService` の検索系メソッドシグネチャ変更
- アクティブサーバー切替の連鎖（`AppCoordinator.selectServer`）への手順追加

## Architecture

### Existing Architecture Analysis

ディスカバリで確認した現状と、本設計が従う制約:

- **AI 基盤**: `AIService`（actor）が有効化・認証情報・設定完備を検証してから `AITextStream` を返す。プロンプトは `AIPromptCatalog` に集約、状態は `AIResponsePhase`、セッションは `@MainActor ObservableObject` の `*Session`（`IssueSummarySession` が参照実装）。`AISettingsController.setEnabled(false)` が `aiService.cancelAll()` を呼ぶため、要件 6.4（OFF 切替時の中断）は既存機構で成立する。
- **Redmine クライアント**: 検索 API（`/search.json`）は**未統合**。`IssueFilter` は statusId / assignedToId / priorityId / projectId のみで、キーワード・期間・ソートは未対応。`RedmineService` は TTL キャッシュ込みファサードで、キャッシュキーは serverId を含み、サーバー切替時に旧サーバーのキャッシュを全破棄する。
- **App 統合**: `AppCoordinator` がシート提示（`composer` パターン）・タブオープン（`openIssue`）・破棄確認ゲートを調停する。`IssueViewModel` はタブごとに `summarySession` を保持し、`IssueDetailView` がパネルを埋め込む。
- **UI ゲート**: `AIAssistControls` が `AISettingsController.isEnabled`（`@EnvironmentObject`）で AI UI の表示可否を決める。発見系 UI も同じゲート方式に従う。

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    subgraph App
        Coordinator[AppCoordinator]
        Shell[AppShellView]
    end
    subgraph FeatureSearch[Features Search]
        SearchVM[SearchViewModel]
        InterpSession[SearchInterpretationSession]
        Resolver[SearchCriteriaResolver]
    end
    subgraph FeatureDiscovery[Features AIDiscovery]
        RelatedSession[RelatedIssuesSession]
        DupSession[DuplicateDetectionSession]
        SummarySession[ProjectSummarySession]
    end
    subgraph CoreAI[Core AI]
        Service[AIService]
        Catalog[AIPromptCatalog 拡張]
        Parsers[構造化出力パーサー群]
        Runner[AIStructuredTaskRunner]
    end
    subgraph CoreRedmine[Core Redmine]
        RedmineSvc[RedmineService 拡張]
        APIClient[RedmineAPIClient 拡張]
    end
    Shell --> Coordinator
    Coordinator --> SearchVM
    Coordinator --> SummarySession
    SearchVM --> InterpSession
    SearchVM --> Resolver
    SearchVM --> RedmineSvc
    InterpSession --> Runner
    RelatedSession --> Runner
    DupSession --> Runner
    SummarySession --> Service
    RelatedSession --> RedmineSvc
    DupSession --> RedmineSvc
    SummarySession --> RedmineSvc
    Runner --> Service
    InterpSession --> Parsers
    RelatedSession --> Parsers
    DupSession --> Parsers
    Service --> Catalog
    RedmineSvc --> APIClient
```

**Architecture Integration**:

- 選択パターン: 既存の「セッションパターン + Service ファサード」の水平展開。AI 実行単位ごとに `*Session` を置き、Redmine アクセスは `RedmineService` 経由に限定する
- ドメイン境界: 検索（`Features/Search/`）と発見系 3 機能（`Features/AIDiscovery/`）を分離。検索は AI 無効でも成立する機能のため、AI 依存部分（解釈セッション）を分離した構成にする
- 既存パターンの維持: SDK 境界（`Core/AI` 内に閉じる）、`AIResponsePhase`、`AIPromptCatalog` 集約、DTO 非露出、DesignTokens
- 新規コンポーネントの根拠: `/search.json` 統合（キーワード全文検索は既存 API で不可能）、構造化出力パーサー（要件 8 の検証必須）、`AIStructuredTaskRunner`（3 セッションで共通の「蓄積 → パース」処理の重複排除）

**依存方向（レイヤ規約・違反はエラー扱い）**:

```
Core/Models → Core/Redmine, Core/AI → Features(Session/ViewModel) → App(Coordinator) → View 配線
```

- Feature 層は `Core/AI` のパーサー・プロンプト・`AIService` プロトコルと `RedmineService` プロトコルのみ参照する（DTO・SDK 型・`RedmineAPIClient` を直接参照しない）
- `Core/AI` と `Core/Redmine` は相互参照しない（オーケストレーションはセッションの責務）

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI + DesignTokens | 検索シート・発見系パネル・警告シート | 新規依存なし |
| AI | aws-sdk-swift（既存導入済み） / Bedrock ConverseStream | 検索条件変換・ランク付け・重複判定・サマリー生成 | `AIService` 経由のみ。SDK 境界変更なし |
| Redmine API | REST `/search.json`（新規統合）+ `/issues.json`（クエリ拡張） | キーワード全文検索・フィルタ検索・集約取得 | Search API は Redmine 3.3+ の Alpha API。404 時のフォールバックを用意 |
| 構造化出力 | プロンプト指示 JSON + `JSONDecoder` 検証 | 検索条件・関連度・重複判定の受け渡し | Bedrock の tool-use は使わず、既存のテキストストリーム機構に載せる |

**主要な技術判断**:

1. **キーワード検索は `/search.json`、フィルタ適用は `/issues.json` の 2 段ハイブリッド**。Redmine Search API は件名＋説明文の全文検索が可能だがステータス・担当者・期間フィルタを持たない。逆に `/issues.json` はフィルタ・ソートに強いが全文検索がない。よってキーワードがある場合は `/search.json?issues=1` で候補 ID を取得（最大 100 件）し、`/issues.json?issue_id=...` にフィルタを併用して絞り込み・ドメインモデル化する。
2. **構造化出力は「ストリーム蓄積 → 完了時 JSON パース」**。既存 `AIService` はテキストストリームのみを返すため、tool-use などの SDK 拡張はせず、応答全文を蓄積してからパーサーで検証する（要件 8.1）。
3. **AI へ送るのはクエリ・対象テキスト・候補の要約情報のみ**（要件 7.1）。プロジェクト名一覧やメンバー一覧は送らず、AI にはヒント文字列（プロジェクト名・担当者名・ステータス名）を出力させ、ローカルで `SearchCriteriaResolver` が ID へ解決する。解決できないヒントは条件に適用せず UI に明示する。

## File Structure Plan

### Directory Structure

```
MinedockKit/
├── Core/
│   ├── Models/
│   │   ├── IssueSearchCriteria.swift        # 検索条件ドメインモデル（新規）
│   │   ├── IssueSearchCandidate.swift       # search.json 候補の軽量モデル（新規）
│   │   └── ProjectIssueAggregate.swift      # サマリー用集約モデル（新規）
│   ├── Redmine/
│   │   └── （既存 4 ファイルを変更。下記 Modified Files 参照）
│   └── AI/
│       ├── AIDiscoveryInputs.swift          # フェーズ2 プロンプト入力型（新規）
│       ├── AIPromptCatalogDiscovery.swift   # AIPromptCatalog の extension（新規）
│       ├── AIStructuredTaskRunner.swift     # ストリーム蓄積実行ヘルパ（新規）
│       ├── AIJSONPayloadExtractor.swift     # 応答から JSON 部分を抽出（新規）
│       ├── SearchInterpretationParser.swift # 検索条件 JSON の検証（新規）
│       ├── RelevanceRankingParser.swift     # 関連度 JSON の検証（新規）
│       └── DuplicateVerdictParser.swift     # 重複判定 JSON の検証（新規）
├── Features/
│   ├── Search/
│   │   ├── SearchViewModel.swift            # 検索状態・実行オーケストレーション（新規）
│   │   ├── SearchInterpretationSession.swift# 自然文 → 検索条件の AI セッション（新規）
│   │   ├── SearchCriteriaResolver.swift     # ヒント文字列 → ID 解決（純関数・新規）
│   │   ├── SearchPanelView.swift            # 検索シート本体（新規）
│   │   └── SearchCriteriaEditorView.swift   # 解釈条件のチップ表示・手動調整（新規）
│   └── AIDiscovery/
│       ├── RelatedIssues/
│       │   ├── RelatedIssuesSession.swift   # 候補取得 + ランク付け（新規）
│       │   └── RelatedIssuesPanel.swift     # 詳細画面内パネル（新規）
│       ├── DuplicateDetection/
│       │   ├── DuplicateDetectionSession.swift # プリフライト重複検出（新規）
│       │   └── DuplicateWarningView.swift   # 起票前警告 UI（新規）
│       └── ProjectSummary/
│           ├── ProjectSummarySession.swift  # 集約取得 + ストリーミング生成（新規）
│           └── ProjectSummaryPanel.swift    # サマリー表示シート（新規）
```

### Modified Files

- `MinedockKit/Core/AI/AITask.swift` — `AITaskKind` に `searchInterpretation` / `relatedIssuesRanking` / `duplicateDetection` / `projectSummary` を追加
- `MinedockKit/Core/Redmine/RedmineAPIClient.swift` — `search(...)`（`/search.json`、プロジェクトスコープ変形対応）と `issues(criteria:page:)`（`issue_id` / `status_id` / `assigned_to_id` / `created_on` / `updated_on` / `subject=~` / `sort` クエリ）を追加
- `MinedockKit/Core/Redmine/RedmineDTO.swift` — `SearchResultDTO`（id / title / type / description / datetime）を追加
- `MinedockKit/Core/Redmine/RedmineMapper.swift` — `SearchResultDTO → IssueSearchCandidate` 変換、集約モデル構築ヘルパを追加
- `MinedockKit/Core/Redmine/RedmineService.swift` — `searchIssues` / `searchIssueCandidates` / `loadProjectIssueAggregate` を追加
- `MinedockKit/Features/IssueComposer/IssueComposerViewModel.swift` — `duplicateDetection` セッション保持・`requestCreate()` プリフライト・`onOpenExistingIssue` コールバックを追加
- `MinedockKit/Features/IssueComposer/IssueComposerView.swift` — 重複警告 UI の組み込み
- `MinedockKit/Features/IssueViewer/IssueViewModel.swift` — タブごとに `relatedIssuesSession` を保持（`summarySession` と同型の配線）
- `MinedockKit/Features/IssueViewer/IssueDetailView.swift` — `RelatedIssuesPanel` の埋め込みとタブオープンコールバック配線
- `MinedockKit/App/AppCoordinator.swift` — `searchViewModel` / `projectSummarySession` の提示、`openIssueKeepingComposer`、サーバー切替時の検索・発見状態の破棄
- `MinedockKit/App/AppShellView.swift` — 検索シート・サマリーシート・ツールバーボタンの配線
- `MinedockKit/App/ShellCommands.swift` — 検索ショートカット（Cmd+Shift+F）追加

> ソース追加後は `xcodegen generate` の再実行が必要（project.yml 自体の変更は不要）。

## System Flows

### 自然言語検索（要件 1, 2, 8.3）

```mermaid
sequenceDiagram
    participant U as User
    participant V as SearchPanelView
    participant VM as SearchViewModel
    participant S as SearchInterpretationSession
    participant AI as AIService
    participant R as RedmineService
    U->>V: 自然文を入力して検索実行
    V->>VM: submit
    alt クエリが空
        VM-->>V: 何もしない
    else AI 有効
        VM->>S: interpret query
        S->>AI: stream searchInterpretation
        AI-->>S: JSON 応答全文
        S->>S: SearchInterpretationParser で検証
        alt 検証成功
            S-->>VM: SearchInterpretation
            VM->>VM: SearchCriteriaResolver で ID 解決
        else 検証失敗または AIError
            S-->>VM: fallback
            VM->>VM: 自然文をキーワード条件化 + 通知フラグ
        end
    else AI 無効
        VM->>VM: 自然文をキーワード条件化
    end
    VM->>R: searchIssues criteria
    R-->>VM: Page of Issue
    VM-->>V: 結果一覧 + 解釈条件チップ
    U->>V: 条件チップを手動調整
    V->>VM: updateCriteria
    VM->>R: searchIssues criteria 再検索のみ
```

- 手動調整後の再検索は AI を経由しない（2.4）。フォールバック時は「AI の解釈は適用されていません」を結果上部に表示する（1.4）。
- `searchIssues` 内部のハイブリッド分岐: keywords あり → `/search.json?issues=1`（最大 100 候補）→ 候補 0 件なら空ページを即返却 → `/issues.json?issue_id=...` + フィルタ。keywords なし → `/issues.json` 直接。

### 重複チケット検出（要件 4）

```mermaid
flowchart TD
    Create[作成ボタン押下] --> AIOn{AI 有効かつ同意済み}
    AIOn -- No --> DoCreate[通常の create 実行]
    AIOn -- Yes --> Empty{タイトルと説明文が両方空}
    Empty -- Yes --> DoCreate
    Empty -- No --> Cand[searchIssueCandidates 実行]
    Cand -- 失敗 --> DoCreate
    Cand -- 0件 --> DoCreate
    Cand -- 候補あり --> Verdict[AI 重複判定 タイムアウト10秒]
    Verdict -- 失敗 検証失敗 タイムアウト --> DoCreate
    Verdict -- 重複なし --> DoCreate
    Verdict -- 重複疑いあり --> Warn[警告表示 候補一覧]
    Warn -- このまま起票 --> DoCreate
    Warn -- 既存チケットを開く --> Open[openIssueKeepingComposer 入力は維持]
    Warn -- 戻る --> Edit[入力継続]
```

- 検出は作成操作のプリフライトとして 1 回だけ実行し、いかなる失敗経路でも起票をブロックしない（4.5, 4.7）。「このまま起票」は再検出せずに `create()` を呼ぶ（4.3）。
- 関連チケット・プロジェクトサマリーのフローは「候補/集約取得 → 0 件なら AI を呼ばず終了 → AI 実行 → 検証/表示」という同型の 2 段構成のため、図は省略する（3.5, 5.5）。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1 | 自然文検索の手段提供 | SearchPanelView, AppCoordinator | `presentSearch()` | 自然言語検索 |
| 1.2 | クエリ → 検索条件変換 | SearchInterpretationSession, AIPromptCatalog 拡張 | `interpret(query:)` | 自然言語検索 |
| 1.3 | 変換条件で検索・結果表示 | SearchViewModel, RedmineService | `searchIssues(_:criteria:page:)` | 自然言語検索 |
| 1.4 | 抽出不能時のキーワードフォールバック + 明示 | SearchViewModel, SearchInterpretationParser | `SearchOutcome.fallback` | 自然言語検索 |
| 1.5 | 0 件表示と条件調整の維持 | SearchPanelView, SearchCriteriaEditorView | — | — |
| 1.6 | 結果選択でタブオープン | SearchViewModel, AppCoordinator | `onOpenIssue` → `openIssue(_:)` | — |
| 1.7 | 空クエリで AI 送信しない | SearchViewModel | `submit()` 前提条件 | 自然言語検索 |
| 2.1 | 解釈条件の提示 | SearchCriteriaEditorView | `IssueSearchCriteria` | — |
| 2.2 | 各フィルタの変更・削除 | SearchCriteriaEditorView | `updateCriteria(_:)` | — |
| 2.3 | 調整後の再検索・結果更新 | SearchViewModel | `updateCriteria(_:)` | 自然言語検索 |
| 2.4 | 再検索は AI を使わない | SearchViewModel | 再検索経路の分離 | 自然言語検索 |
| 3.1 | 関連チケット取得の手段 | RelatedIssuesPanel, IssueViewModel | タブごとの `relatedIssuesSession` | — |
| 3.2 | タイトル・説明文で候補取得 | RelatedIssuesSession, RedmineService | `searchIssueCandidates` | — |
| 3.3 | AI ランク付け・関連度順表示 | RelatedIssuesSession, RelevanceRankingParser | `RankedIssue` | — |
| 3.4 | 候補選択でタブオープン | RelatedIssuesPanel | `onOpenIssue` | — |
| 3.5 | 候補 0 件時は AI 送信せず表示 | RelatedIssuesSession | `RelatedIssuesPhase.empty` | — |
| 3.6 | 自身を除外 | RelatedIssuesSession | 候補フィルタ前提条件 | — |
| 4.1 | 起票前の類似検索 + AI 判定 | DuplicateDetectionSession, IssueComposerViewModel | `requestCreate()` | 重複検出 |
| 4.2 | 重複警告の表示 | DuplicateWarningView | `DuplicateVerdict` | 重複検出 |
| 4.3 | 続行選択でそのまま作成 | IssueComposerViewModel | `confirmCreateDespiteDuplicates()` | 重複検出 |
| 4.4 | 既存チケットを開いても入力維持 | AppCoordinator | `openIssueKeepingComposer(_:)` | 重複検出 |
| 4.5 | 失敗/タイムアウトで起票継続 | DuplicateDetectionSession | 10 秒タイムアウト → `skipped` | 重複検出 |
| 4.6 | 両方空なら検索・AI 実行なし | IssueComposerViewModel | `requestCreate()` 前提条件 | 重複検出 |
| 4.7 | 起票を強制的に妨げない | IssueComposerViewModel | 警告は選択肢提示のみ | 重複検出 |
| 5.1 | サマリー生成の手段 | AppCoordinator, AppShellView | `presentProjectSummaryForSelectedProject()` | — |
| 5.2 | 集約 + サマリー生成・表示 | ProjectSummarySession, RedmineService | `loadProjectIssueAggregate` | — |
| 5.3 | ストリーミング逐次表示 | ProjectSummaryPanel | `AIResponsePhase.streaming` | — |
| 5.4 | 生成中断の手段 | ProjectSummarySession | `cancel()` | — |
| 5.5 | 集約 0 件で AI 送信せず表示 | ProjectSummarySession | `validationMessage` | — |
| 5.6 | 表示専用（データ非変更） | ProjectSummarySession | 読み取り API のみ使用 | — |
| 5.7 | 対象チケット群の言語に追従 | AIPromptCatalog 拡張 | `projectSummary` プロンプト指示 | — |
| 6.1 | AI OFF 時は通常キーワード検索 | SearchViewModel | AI 経路スキップ | 自然言語検索 |
| 6.2 | AI OFF 時に発見系 UI 非表示/無効 | RelatedIssuesPanel, IssueComposerViewModel, AppShellView | `AISettingsController.isEnabled` ゲート | — |
| 6.3 | AI OFF 時の外部送信ゼロ | AIService（既存） | 送信前ガード（変更なし） | — |
| 6.4 | ON→OFF で進行中リクエスト中断 | AISettingsController（既存） | `cancelAll()`（変更なし） | — |
| 7.1 | 送信データの最小化 | AIDiscoveryInputs, 各セッション | 入力型で送信内容を固定 | — |
| 7.2 | AIInputBudget の適用 | AIPromptCatalog 拡張 | `AIDiscoveryBudget` | — |
| 7.3 | 省略の前提をプロンプトに反映 | AIPromptCatalog 拡張 | 省略注意書き挿入 | — |
| 7.4 | 同意ゲート順守 | AIService（既存） | 送信前ガード（変更なし） | — |
| 8.1 | 構造化出力の検証 | 3 パーサー + AIJSONPayloadExtractor | `parse` 系 | — |
| 8.2 | 未検証内容を利用しない | 各セッション | パース失敗 → nil | — |
| 8.3 | 検索の検証失敗はキーワードフォールバック | SearchViewModel | `SearchOutcome.fallback` | 自然言語検索 |
| 8.4 | 関連/サマリーの失敗はエラー + 再試行 | RelatedIssuesSession, ProjectSummarySession | `failed` phase + `run()` 再実行 | — |
| 8.5 | 重複検出の失敗は警告なしで継続 | DuplicateDetectionSession | `skipped` | 重複検出 |
| 9.1 | 処理中インジケータ + 中断手段 | 各パネル/シート | phase 準拠 UI | — |
| 9.2 | 中断時に表示・入力を変更しない | 各セッション | `cancel()` は状態復帰のみ | — |
| 9.3 | セッション間の独立中断 | 各セッション | 自ストリームのみ cancel（既存規約） | — |
| 9.4 | エラー原因表示 + 再試行 | AIErrorText（既存）, 各パネル | `AIErrorText.isRetryable` | — |
| 9.5 | 既存操作をブロックしない | 全セッション | 非モーダル実行（重複警告のみ選択 UI） | — |
| 10.1 | アクティブサーバーのみ対象 | 全セッション/VM | `RedmineServerContext` を実行時注入 | — |
| 10.2 | サーバー切替で結果を混在させない | AppCoordinator, SearchViewModel | 切替時の破棄・セッションキャンセル | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| RedmineAPIClient 拡張 | Core/Redmine | search.json + 条件付き issues.json | 1.3, 3.2, 4.1, 5.2, 10.1 | URLSession (P0) | API |
| RedmineService 拡張 | Core/Redmine | 検索・候補・集約のファサード | 1.3, 2.3, 3.2, 4.1, 5.2 | RedmineAPIClient (P0) | Service |
| AIPromptCatalog 拡張 | Core/AI | フェーズ2 プロンプト + Budget 適用 | 1.2, 3.3, 4.1, 5.2, 5.7, 7.1–7.3 | AIInputBudget (P0) | Service |
| 構造化出力パーサー群 | Core/AI | JSON 検証・ID 整合チェック | 8.1–8.5 | Foundation (P0) | Service |
| AIStructuredTaskRunner | Core/AI | ストリーム蓄積の共通実行 | 1.2, 3.3, 4.1 | AIService (P0) | Service |
| SearchViewModel | Features/Search | 検索オーケストレーション・状態 | 1.1–1.7, 2.1–2.4, 6.1, 8.3, 10.2 | RedmineService (P0), SearchInterpretationSession (P1) | State |
| SearchInterpretationSession | Features/Search | 自然文 → 解釈 JSON → 検証 | 1.2, 1.4, 8.3 | AIStructuredTaskRunner (P0) | State |
| SearchCriteriaResolver | Features/Search | ヒント文字列 → ID 解決 | 1.2, 2.1, 7.1 | Core/Models (P0) | Service |
| SearchPanelView / SearchCriteriaEditorView | Features/Search | 検索 UI・条件チップ編集 | 1.1, 1.5, 2.1, 2.2, 9.1 | SearchViewModel (P0) | — |
| RelatedIssuesSession | Features/AIDiscovery | 候補取得 + ランク付け | 3.1–3.6, 8.4, 9.1–9.3 | RedmineService (P0), AIStructuredTaskRunner (P0) | State |
| RelatedIssuesPanel | Features/AIDiscovery | 詳細画面の関連パネル | 3.1, 3.4, 6.2, 9.1, 9.4 | RelatedIssuesSession (P0) | — |
| DuplicateDetectionSession | Features/AIDiscovery | プリフライト重複検出 | 4.1, 4.5, 4.6, 8.5 | RedmineService (P0), AIStructuredTaskRunner (P0) | State |
| DuplicateWarningView | Features/AIDiscovery | 起票前警告 UI | 4.2–4.4, 4.7 | IssueComposerViewModel (P0) | — |
| ProjectSummarySession | Features/AIDiscovery | 集約取得 + ストリーミング生成 | 5.1–5.7, 8.4, 9.1–9.4 | RedmineService (P0), AIService (P0) | State |
| ProjectSummaryPanel | Features/AIDiscovery | サマリー表示シート | 5.3, 5.4, 9.1, 9.4 | ProjectSummarySession (P0) | — |
| IssueComposerViewModel 変更 | Features/IssueComposer | 作成プリフライトの組み込み | 4.1–4.7, 6.2 | DuplicateDetectionSession (P0) | State |
| AppCoordinator 変更 | App | 提示導線・切替時破棄・調停 | 1.1, 1.6, 4.4, 5.1, 10.2 | 各 VM/Session (P0) | Service |

### Core/Redmine

#### RedmineService 拡張

| Field | Detail |
|-------|--------|
| Intent | 検索・候補取得・プロジェクト集約を DTO 非露出のファサードとして提供する |
| Requirements | 1.3, 2.3, 3.2, 4.1, 5.2, 10.1 |

**Responsibilities & Constraints**

- ハイブリッド検索のオーケストレーション（`/search.json` → `/issues.json`）はこの層に閉じる。呼び出し側は 2 段構成を意識しない
- **検索結果・集約はキャッシュしない**（鮮度優先。既存 TTL キャッシュ規約からの明示的逸脱）。結果からタブで開く詳細は既存の `loadIssueDetail` キャッシュに乗る
- 全メソッドが `RedmineServerContext` を受け取り、対象は常にアクティブサーバーのみ（10.1）。既存の `switchContextIfNeeded` によるサーバー切替時キャッシュ破棄を踏襲する

**Dependencies**

- Inbound: SearchViewModel / RelatedIssuesSession / DuplicateDetectionSession / ProjectSummarySession — 検索・集約実行 (P0)
- Outbound: RedmineAPIClient — HTTP 実行 (P0)
- External: Redmine REST API `/search.json`（Redmine 3.3+ / Alpha）— 全文検索 (P1)

**Contracts**: Service [x] / API [x]

##### Service Interface

```swift
protocol RedmineService {
    // 既存メソッドは変更なし。以下を追加:

    /// 検索条件による検索。keywords があれば search.json → issues.json のハイブリッド、
    /// なければ issues.json 直接。AI には依存しない（手動再検索でも同一経路）。
    func searchIssues(
        _ ctx: RedmineServerContext,
        criteria: IssueSearchCriteria,
        page: PageRequest
    ) async -> Result<Page<Issue>, AppError>

    /// 関連・重複用の軽量候補取得（search.json のみ・issues 限定）。
    /// projectIdentifier 指定時はプロジェクトスコープで検索する。
    func searchIssueCandidates(
        _ ctx: RedmineServerContext,
        query: String,
        projectIdentifier: String?,
        limit: Int
    ) async -> Result<[IssueSearchCandidate], AppError>

    /// サマリー用のプロジェクト集約（読み取りのみ・データ変更なし）。
    func loadProjectIssueAggregate(
        _ ctx: RedmineServerContext,
        project: Project
    ) async -> Result<ProjectIssueAggregate, AppError>
}
```

- Preconditions: `searchIssueCandidates` の `query` はトリム後非空（空は呼び出し側でガード。1.7, 4.6）
- Postconditions: `searchIssues` はキーワード候補 0 件のとき 2 段目を呼ばず空ページを返す。`loadProjectIssueAggregate` は書き込み API を一切呼ばない（5.6）
- Invariants: 返却モデルに DTO を含めない。`AppError` 正規化は既存 `normalize(_:)` を踏襲

##### API Contract

| Method | Endpoint | Request | Response | Errors |
|--------|----------|---------|----------|--------|
| GET | `/search.json`（または `/projects/{id}/search.json`） | `q`, `issues=1`, `offset/limit`（最大 100） | `results[]`: id, title, type, description(抜粋), datetime + total_count | 401/403, 404(未対応サーバー), 5xx |
| GET | `/issues.json` | `issue_id`(CSV), `status_id`(`open`/`closed`/`*`/id), `assigned_to_id`(`me`/id), `created_on`/`updated_on`(`><date|date` 等), `subject=~`, `sort`, `offset/limit` | 既存 `IssueDTO` ページ | 既存正規化に準拠 |

**Implementation Notes**

- Integration: `/search.json` が 404（Alpha API 未対応サーバー）の場合、`searchIssues` は `subject=~<keywords>` による `/issues.json` 検索へ自動フォールバックする（結果は件名一致に縮退。ログのみで UI には透過）。`searchIssueCandidates` の 404 は `AppError.unsupported` として返し、呼び出し側が「候補取得不可」を扱う
- Validation: `issue_id` CSV は最大 100 件。日付は `yyyy-MM-dd` に正規化してからクエリ化する
- Risks: Search API の説明文抜粋はハイライト付き部分文字列であり全文ではない。AI ランク付け・重複判定は「抜粋ベースの判定」であることをプロンプトに明示する

### Core/AI

#### AIPromptCatalog 拡張 + AIDiscoveryInputs

| Field | Detail |
|-------|--------|
| Intent | フェーズ2 の 4 プロンプトと送信入力型・Budget 適用を集約する |
| Requirements | 1.2, 3.3, 4.1, 5.2, 5.7, 7.1–7.3 |

**Responsibilities & Constraints**

- 送信内容は入力型で静的に固定し、要件 7.1 の最小化をコンパイル時に担保する（Issue 全体や DTO を受け取らない）
- 構造化出力プロンプトは「JSON のみを出力・コードフェンス禁止・スキーマ明記」を共通指示にする。サマリーのみ自由文（既存 `languageInstruction` と同様に「対象チケット群の主たる言語に追従」を指示。5.7）
- Budget 超過時は入力を切り詰め、省略があった旨の注意書きをプロンプトへ挿入する（既存 `AIInputBudget` の方式を踏襲。7.2, 7.3）

**Contracts**: Service [x]

##### Service Interface

```swift
/// 送信入力型（要件 7.1 の許容データのみを保持する）
struct SearchInterpretationInput: Equatable {
    let query: String            // 上限 2,000 文字
    let referenceDate: Date      // 相対日付（先週 等）解決の基準
}

struct DiscoveryCandidate: Equatable {
    let id: Int
    let title: String
    let excerpt: String          // search.json の説明抜粋。上限 300 文字/件
}

struct RelatedRankingInput: Equatable {
    let targetSubject: String
    let targetDescription: String   // 上限 4,000 文字
    let candidates: [DiscoveryCandidate]  // 上限 20 件
}

struct DuplicateDetectionInput: Equatable {
    let draftSubject: String
    let draftDescription: String    // 上限 4,000 文字
    let candidates: [DiscoveryCandidate]  // 上限 20 件
}

struct ProjectSummaryInput: Equatable {
    let projectName: String
    let totalIssueCount: Int
    let statusDistribution: [StatusCount]           // (statusName, count)
    let recentIssues: [AggregateIssueDigest]        // id/subject/statusName/updatedOn 上限 20 件
    let highPriorityOpenIssues: [AggregateIssueDigest]  // 上限 15 件
}

extension AIPromptCatalog {
    static func searchInterpretation(_ input: SearchInterpretationInput) -> AITask
    static func relatedIssuesRanking(_ input: RelatedRankingInput) -> AITask
    static func duplicateDetection(_ input: DuplicateDetectionInput) -> AITask
    static func projectSummary(_ input: ProjectSummaryInput) -> AITask
}
```

- Invariants: プロンプト文字列は呼び出し側に書かない（既存規約）。`maxTokens` は構造化出力 1,024 / サマリー 2,048、`temperature` は構造化出力 0.0–0.1 / サマリー 0.2 を目安とする

#### 構造化出力パーサー群

| Field | Detail |
|-------|--------|
| Intent | AI 応答テキストから JSON を抽出し、スキーマ検証済みの型だけを返す |
| Requirements | 8.1–8.5 |

**Responsibilities & Constraints**

- `AIJSONPayloadExtractor` が応答からコードフェンス・前後の説明文を除去し、最初の JSON オブジェクトを抽出する（プロンプト指示違反への耐性）
- 各パーサーは検証失敗時に `nil` を返す（throw しない）。呼び出し側が要件別のフォールバック（8.3 / 8.4 / 8.5）を選択する
- ランク付け・重複判定は `allowedIds`（候補 ID 集合）に含まれない ID を黙って除去する。AI が捏造した ID を UI に出さない（8.2）

**Contracts**: Service [x]

##### Service Interface

```swift
/// 自然文の解釈結果（ID ではなくヒント文字列。ローカルで解決する）
struct SearchInterpretation: Equatable {
    let keywords: [String]
    let projectNameHint: String?
    let statusHint: StatusHint          // .any / .open / .closed / .named(String)
    let assigneeHint: AssigneeHint?     // .me / .named(String)
    let createdRange: InterpretedDateRange?   // ISO yyyy-MM-dd 検証済み
    let updatedRange: InterpretedDateRange?
}

enum SearchInterpretationParser {
    static func parse(_ responseText: String) -> SearchInterpretation?
}

struct RankedIssue: Equatable {
    let id: Int
    let score: Int        // 0–100 に正規化検証
    let reason: String
}

enum RelevanceRankingParser {
    static func parse(_ responseText: String, allowedIds: Set<Int>) -> [RankedIssue]?
}

struct DuplicateFinding: Equatable {
    let id: Int
    let confidence: DuplicateConfidence   // .high / .medium / .low
    let reason: String
}

struct DuplicateVerdict: Equatable {
    let findings: [DuplicateFinding]      // 空 = 重複なし
}

enum DuplicateVerdictParser {
    static func parse(_ responseText: String, allowedIds: Set<Int>) -> DuplicateVerdict?
}
```

- Postconditions: 返却値は常にスキーマ検証・値域検証（score 0–100、日付妥当性、ID 整合）を通過している。`parse` が `nil` を返した場合、未検証データはどこにも伝播しない

#### AIStructuredTaskRunner

| Field | Detail |
|-------|--------|
| Intent | 「stream を蓄積して全文を返す」共通処理を 3 セッションで共有する |
| Requirements | 1.2, 3.3, 4.1, 9.2, 9.3 |

**Contracts**: Service [x]

##### Service Interface

```swift
struct AIStructuredTaskRunner: Sendable {
    let service: AIService

    /// AITask を実行し、応答全文を蓄積して返す。
    /// 呼び出し元 Task のキャンセルでストリーム購読を停止し .cancelled を返す。
    func runAccumulating(_ task: AITask) async -> Result<String, AIError>
}
```

- Invariants: `AIService.stream` の送信前ガードを素通しする（追加のガードを持たない）。キャンセルは自リクエストのみ（9.3 は各セッションが自分の Task を cancel することで成立）

### Features/Search

#### SearchViewModel

| Field | Detail |
|-------|--------|
| Intent | 検索クエリ・解釈条件・結果一覧の状態管理と、AI 有無での経路分岐 |
| Requirements | 1.1–1.7, 2.1–2.4, 6.1, 8.3, 10.1, 10.2 |

**Responsibilities & Constraints**

- AI 有効判定は `AISettingsController.isEnabled` を参照し、無効時は解釈セッションを呼ばずキーワード条件（`IssueSearchCriteria(keywords: 空白区切りトークン)`）を組み立てる（6.1）。`AIService` のガードは防御の二重化として残る（6.3）
- 空クエリ（トリム後）では AI・Redmine のどちらにもリクエストしない（1.7）
- 解釈失敗・パース失敗・`AIError` はすべて「キーワードフォールバック + `interpretationNotice` 表示」へ収斂させる（1.4, 8.3）
- 手動調整（`updateCriteria`）は AI を経由せず `searchIssues` のみ再実行する（2.3, 2.4）
- 生成時の `RedmineServerContext` を保持し、コーディネータはサーバー切替時にインスタンスごと破棄する（10.2）

**Dependencies**

- Inbound: SearchPanelView — 表示・操作 (P0) / AppCoordinator — 生成・破棄 (P0)
- Outbound: SearchInterpretationSession (P1) / SearchCriteriaResolver (P0) / RedmineService (P0)

**Contracts**: State [x]

##### State Management

```swift
@MainActor
final class SearchViewModel: ObservableObject {
    @Published var queryText: String
    @Published private(set) var criteria: IssueSearchCriteria?     // 解釈/手動調整後の現条件
    @Published private(set) var resultsState: LoadState<Page<Issue>>
    @Published private(set) var interpretationNotice: String?      // AI 未適用/フォールバック通知（1.4）
    @Published private(set) var unresolvedHints: [String]          // ID 解決できなかったヒント表示
    let interpretationSession: SearchInterpretationSession

    var onOpenIssue: ((Int) -> Void)?

    func submit() async            // 解釈（AI ON のみ）→ 解決 → 検索
    func updateCriteria(_ criteria: IssueSearchCriteria) async  // 再検索のみ（AI なし）
    func loadNextPage() async
    func cancelInterpretation()
}
```

- State model: `resultsState` は既存 `LoadState`、解釈の進行は `interpretationSession.phase`（`AIResponsePhase`）で表現し、両者を混ぜない
- Concurrency: `submit` 再入時は進行中の解釈・検索をキャンセルしてから開始する

#### SearchInterpretationSession

| Field | Detail |
|-------|--------|
| Intent | 自然文 1 件の解釈タスク実行と検証（AI 実行単位のセッション） |
| Requirements | 1.2, 1.4, 8.3, 9.1, 9.2 |

**Contracts**: State [x]

##### State Management

```swift
enum SearchInterpretationOutcome: Equatable {
    case interpreted(SearchInterpretation)
    case fallback(reason: FallbackReason)   // .aiUnavailable / .invalidOutput / .failed(AIError)
    case cancelled
}

@MainActor
final class SearchInterpretationSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase
    func interpret(query: String, referenceDate: Date) async -> SearchInterpretationOutcome
    func cancel()
}
```

- Postconditions: `fallback` を返した場合でも例外を投げない（SearchViewModel が常に検索を続行できる）

#### SearchCriteriaResolver

**Summary-only**: `SearchInterpretation` + ローカルの `[Project]` / `IssueFilterMetadata` を入力に、`(IssueSearchCriteria, unresolvedHints: [String])` を返す純関数（`static func resolve`）。名称照合は大文字小文字無視の完全一致 → 部分一致の順。`assigneeHint == .me` は `assigned_to_id=me` に対応させ ID 解決不要。**プロジェクト・メンバー一覧を AI へ送らないための要**（7.1）であり、単体テストの主対象。

#### SearchPanelView / SearchCriteriaEditorView

**Summary-only**: `AppCoordinator` からシートとして提示（`composer` と同パターン）。検索フィールド・実行ボタン・解釈条件チップ（`Core/DesignSystem` の Chips 再利用、各チップに削除/編集）・結果一覧（選択で `onOpenIssue` → シートを閉じてタブを開く）・0 件表示（条件は保持。1.5）・処理中インジケータと中断ボタン（9.1）で構成。AI OFF のときはチップ編集は同様に機能し、AI 解釈だけが省かれる。プレースホルダ文言で AI ON/OFF の挙動差を示す。

### Features/AIDiscovery

#### RelatedIssuesSession

| Field | Detail |
|-------|--------|
| Intent | 表示中チケットの候補取得（Redmine）→ 関連度ランク付け（AI）の 2 段実行 |
| Requirements | 3.1–3.6, 8.4, 9.1–9.3, 10.1 |

**Responsibilities & Constraints**

- 明示実行（パネルの「関連チケットを探す」ボタン）。自動実行はしない（外部送信の最小化・7.1 と整合）
- クエリは対象チケットの件名 + 説明文冒頭から構築し、`searchIssueCandidates` で最大 30 件取得 → 自身の ID を除外（3.6）→ 上位 20 件を AI へ渡す
- 候補 0 件なら AI を呼ばず `empty` へ（3.5）。パース失敗・AIError は `failed`（再試行可能。8.4）
- タブ（`IssueTab`）ごとに 1 インスタンス。`summarySession` と同じ生成・破棄ライフサイクルに従う（サーバー切替でタブごと破棄され 10.2 を満たす）

**Dependencies**

- Inbound: RelatedIssuesPanel (P0) / IssueViewModel — タブ単位の生成 (P0)
- Outbound: RedmineService.searchIssueCandidates (P0) / AIStructuredTaskRunner + RelevanceRankingParser (P0)

**Contracts**: State [x]

##### State Management

```swift
enum RelatedIssuesPhase: Equatable {
    case idle
    case searchingCandidates
    case ranking
    case loaded([RelatedIssueItem])   // 関連度降順。candidate 情報 + score + reason
    case empty                        // 候補 0 件（3.5）
    case failed(message: String, isRetryable: Bool)
}

@MainActor
final class RelatedIssuesSession: ObservableObject {
    @Published private(set) var phase: RelatedIssuesPhase
    var onOpenIssue: ((Int) -> Void)?
    func run() async
    func cancel()   // 自セッションのみ。phase を idle へ戻す（9.2, 9.3）
}
```

#### RelatedIssuesPanel

**Summary-only**: `IssueDetailView` 内に `AISummaryPanel` と並置する折りたたみパネル。`AISettingsController.isEnabled == false` のとき非表示（6.2）。行は Card/Chips で候補タイトル・スコア・理由を表示し、`Button(.plain)` で `onOpenIssue`（3.4。`List` 内タップ規約に従う）。`failed` 時は `AIErrorText` 由来のメッセージと再試行ボタン（9.4）。

#### DuplicateDetectionSession

| Field | Detail |
|-------|--------|
| Intent | 起票プリフライトとして類似候補検索 + AI 重複判定を 1 回実行する |
| Requirements | 4.1, 4.5, 4.6, 8.5, 9.1, 9.2 |

**Responsibilities & Constraints**

- **起票を絶対にブロックしない**: 候補取得失敗・候補 0 件・AI 失敗・パース失敗・タイムアウト（全体で 10 秒）はすべて `skipped` に収斂し、呼び出し側は通常の作成処理へ進む（4.5, 4.7, 8.5）
- クエリはドラフトの件名 + 説明文冒頭。両方空のときは呼び出し側（Composer）が実行自体をスキップする（4.6）
- 判定結果は `DuplicateVerdict`。`findings` が空なら警告を出さない

**Contracts**: State [x]

##### State Management

```swift
enum DuplicateCheckResult: Equatable {
    case noDuplicates
    case duplicatesFound(DuplicateVerdict, candidates: [IssueSearchCandidate])
    case skipped(reason: SkipReason)   // .aiDisabled / .noCandidates / .failed / .timedOut / .cancelled
}

@MainActor
final class DuplicateDetectionSession: ObservableObject {
    @Published private(set) var isChecking: Bool
    func check(subject: String, description: String) async -> DuplicateCheckResult
    func cancel()
}
```

#### IssueComposerViewModel 変更（統合ポイント）

| Field | Detail |
|-------|--------|
| Intent | 作成操作に重複検出プリフライトを挿入する |
| Requirements | 4.1–4.7, 6.2, 9.5 |

**Responsibilities & Constraints**

- 既存 `create()` は変更しない。新設 `requestCreate()` が「AI 有効・件名/説明どちらか非空・未検出」のときのみ検出を実行し、それ以外は `create()` へ直行する
- 検出中はインジケータと中断ボタンを表示（中断 → そのまま起票続行。9.1, 9.2）。フォーム入力は検出中もロックしない（9.5）
- `duplicateWarning`（`@Published`）が非 nil の間、警告 UI（`DuplicateWarningView`）を表示。「このまま起票」→ `confirmCreateDespiteDuplicates()`（再検出なしで `create()`。4.3）、「既存チケットを開く」→ `onOpenExistingIssue?(id)`（4.4）、「戻る」→ 警告解除のみ
- 検出結果は入力内容のハッシュに紐付け、同一入力での再作成操作では再検出しない

##### State Management

```swift
// IssueComposerViewModel への追加分
@Published private(set) var duplicateWarning: DuplicateWarningState?  // verdict + 候補
@Published private(set) var isCheckingDuplicates: Bool
let duplicateDetection: DuplicateDetectionSession
var onOpenExistingIssue: ((Int) -> Void)?

func requestCreate() async                    // プリフライト込みの作成入口（View はこれを呼ぶ）
func confirmCreateDespiteDuplicates() async   // 4.3
func dismissDuplicateWarning()
```

**Implementation Notes**

- Integration: `AppCoordinator.presentIssueComposer` で `onOpenExistingIssue = { [weak self] id in Task { await self?.openIssueKeepingComposer(id) } }` を配線する
- Risks: シート表示中に背後でタブを開くため、ユーザーがタブに気づかない可能性がある。「既存チケットを開く」選択時に警告内へ「タブで開きました。コンポーザを閉じると表示されます」の補足を出す

#### ProjectSummarySession

| Field | Detail |
|-------|--------|
| Intent | プロジェクト集約の取得と AI サマリーのストリーミング生成 |
| Requirements | 5.1–5.7, 8.4, 9.1–9.4, 10.1 |

**Responsibilities & Constraints**

- 2 段実行: `loadProjectIssueAggregate`（読み取りのみ。5.6）→ 集約が空（対象チケット 0 件）なら AI を呼ばず `validationMessage`（5.5）→ `AIPromptCatalog.projectSummary` を `AIService.stream` で実行し `AIResponsePhase.streaming` を逐次発行（5.3）
- `cancel()` は自ストリームのみ停止し、表示済みの部分テキストを破棄して `idle` に戻す（5.4, 9.2, 9.3）
- サマリーは自由文（構造化検証なし）。ストリーム失敗は `failed(AIError)` として `AIErrorText` で表示し再試行を提供（8.4, 9.4）
- `IssueSummarySession` と同じ実装骨格（runID 管理・consume ループ・個別 cancel）を踏襲する

**Contracts**: State [x]

##### State Management

```swift
@MainActor
final class ProjectSummarySession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase          // ストリーミング表示
    @Published private(set) var aggregateState: LoadState<ProjectIssueAggregate>
    @Published private(set) var validationMessage: String?     // 5.5

    func run() async
    func cancel()
}
```

#### ProjectSummaryPanel

**Summary-only**: `AppCoordinator.projectSummarySession` によるシート提示（`AISummaryPanel` の表示骨格を踏襲: 生成中インジケータ + 中断ボタン、完了テキストの Markdown 表示、失敗時の再試行）。ツールバーの「プロジェクトサマリー」ボタンは `selectedProject != nil && AISettingsController.isEnabled` のときのみ表示（5.1, 6.2）。

### App

#### AppCoordinator 変更

| Field | Detail |
|-------|--------|
| Intent | 検索・サマリーの提示導線とサーバー切替時の一貫した破棄 |
| Requirements | 1.1, 1.6, 4.4, 5.1, 10.2 |

**Responsibilities & Constraints**

- 提示は `composer` と同型の `@Published` オプショナルで駆動する。検索結果選択時は検索シートを閉じてから `openIssue` を呼ぶ（1.6。連続閲覧より導線の単純さを優先する設計判断）
- `selectServerNow` の連鎖に「検索シート・サマリーシートの破棄」を追加する（切替前サーバーの結果を残さない。10.2。タブと Composer は既存の破棄確認ゲートが管理するため対象外）
- `openIssueKeepingComposer(_:)` は Composer を dismiss せずに `issueViewModel.openIssue` を呼ぶ（4.4）

##### Service Interface

```swift
// AppCoordinator への追加分
@Published var searchViewModel: SearchViewModel?            // 検索シート駆動
@Published var projectSummarySession: ProjectSummarySession? // サマリーシート駆動

func presentSearch()                              // ツールバー / Cmd+Shift+F
func presentProjectSummaryForSelectedProject()    // selectedProject 必須
func openIssueKeepingComposer(_ id: Int) async    // 4.4
```

**Implementation Notes**

- Integration: `AppShellView` にシート 2 種とツールバーボタン（検索・サマリー）を追加。`ShellCommands` に Cmd+Shift+F を追加。`AISettingsController` は既存どおり `AIEnvironment.shared.settings` を `environmentObject` で注入する
- Validation: `presentSearch` は `serverViewModel.activeContext` が nil のとき無効（サーバー未選択では検索不可）
- Risks: シート多重提示（composer と search の同時要求）は SwiftUI の単一シート制約に抵触するため、提示メソッドは相互排他（先勝ち）とする

## Data Models

### Domain Model

本機能は永続化を追加しない（すべて揮発性の実行時状態）。新設する値オブジェクト:

```swift
/// 検索条件（AI 解釈の解決後・手動調整の対象。Redmine API のみで再実行可能）
struct IssueSearchCriteria: Equatable {
    var keywords: [String]
    var projectId: Int?
    var statusScope: StatusScope          // .any / .open / .closed / .specific(id: Int)
    var assignee: AssigneeScope?          // .me / .user(id: Int)
    var createdRange: SearchDateRange?    // from/to どちらか片方でも可
    var updatedRange: SearchDateRange?

    var isEmpty: Bool                     // 全条件未指定（検索実行のガードに使用）
}

/// search.json 由来の軽量候補（関連・重複の AI 入力と結果表示に使う）
struct IssueSearchCandidate: Equatable, Identifiable {
    let id: Int
    let title: String
    let excerpt: String        // 説明文のハイライト抜粋（全文ではない）
    let isClosed: Bool         // type "issue closed" 由来
    let updatedOn: Date?
}

/// サマリー用のローカル集約（AI へは Digest 化して送る）
struct ProjectIssueAggregate: Equatable {
    let projectName: String
    let totalIssueCount: Int
    let statusDistribution: [StatusCount]            // (statusName, count)
    let recentIssues: [AggregateIssueDigest]         // 直近更新順
    let highPriorityOpenIssues: [AggregateIssueDigest]
    var isEmpty: Bool { totalIssueCount == 0 }
}
```

- 集約の構築: `/issues.json?project_id=&status_id=*&sort=updated_on:desc&limit=100`（分布・最近の活動の母集団）と `/issues.json?project_id=&status_id=open&sort=priority:desc,updated_on:desc&limit=15`（優先度上位の未解決）の 2 クエリから `RedmineMapper` がローカル集計する。ステータス分布は取得母集団（最新 100 件）ベースであることをサマリープロンプトと UI 注記に明示する

### Data Contracts & Integration

**AI 構造化出力スキーマ（プロンプトで厳守を指示し、パーサーが検証する）**:

```json
// searchInterpretation の出力
{
  "keywords": ["認証", "ログイン"],
  "project": "backend" ,          // 省略可・名称ヒント
  "status": "open",               // "open" | "closed" | "any" | 任意のステータス名
  "assignee": "me",               // 省略可・"me" | 氏名ヒント
  "created_from": "2026-07-06",   // 省略可・ISO 日付
  "created_to": "2026-07-12",
  "updated_from": null,
  "updated_to": null
}

// relatedIssuesRanking の出力
{ "ranked": [ { "id": 123, "score": 85, "reason": "同一の認証エラーを扱っている" } ] }

// duplicateDetection の出力
{ "duplicates": [ { "id": 456, "confidence": "high", "reason": "同一事象の報告" } ] }
```

- スキーマ変更時はプロンプト・パーサー・単体テストを同時更新する（Revalidation Trigger）

## Error Handling

### Error Strategy

既存の二系統を踏襲する: Redmine 系は `AppError`（既存正規化）、AI 系は `AIError` + `AIErrorText`（文言と再試行可否）。本機能で新設するのは「検証失敗」の第 3 系統で、要件ごとに異なる縮退先へマップする。

### Error Categories and Responses

| 障害 | 検出箇所 | 応答（要件） |
|------|---------|-------------|
| AI 無効・未同意・設定不備 | `AIService` ガード（既存） | 検索: キーワード検索に縮退（6.1）。発見系: UI 非表示のため到達しない（6.2）。防御的到達時は `skipped` / 非表示 |
| 解釈 JSON 検証失敗 | `SearchInterpretationParser` | キーワードフォールバック + 「AI の解釈は適用されていません」（1.4, 8.3） |
| ランク付け JSON 検証失敗 | `RelevanceRankingParser` | `failed`（再試行ボタン。8.4） |
| 重複判定 JSON 検証失敗 | `DuplicateVerdictParser` | 警告なしで起票続行（8.5） |
| AI 認証失敗/レート制限/タイムアウト/ネットワーク | `BedrockErrorMapper`（既存） | `AIErrorText` の文言 + `isRetryable` に応じた再試行提示（9.4） |
| 重複検出の全体タイムアウト（10 秒） | `DuplicateDetectionSession` | `skipped(.timedOut)` → 起票続行（4.5） |
| `/search.json` 404（未対応サーバー） | `RedmineService` | `searchIssues`: `subject=~` 検索へ自動縮退。候補系: `unsupported` → 関連は `failed`（再試行不可文言）、重複は `skipped` |
| Redmine 検索 0 件 | 各セッション/VM | 検索: 0 件表示 + 条件保持（1.5）。関連: AI 非実行 + 見つからない旨（3.5）。集約空: AI 非実行 + 対象なし（5.5） |
| ユーザー中断 | 各セッション `cancel()` | 表示中データ・入力を変更せず idle へ（9.2）。他セッションへ波及しない（9.3） |

### Monitoring

既存方針に従い、追加のテレメトリは導入しない。`/search.json` フォールバック発生と構造化出力の検証失敗は開発ビルドでログ出力し、テストでの検出可能性を確保する。

## Testing Strategy

### Unit Tests（MinedockKitTests）

1. **パーサー検証**: 3 パーサー × { 正常 JSON / コードフェンス付き / 前置き文付き / 型不正 / 値域逸脱（score 101・不正日付）/ 捏造 ID 除去 / 空 findings }
2. **SearchCriteriaResolver**: 名称完全一致・部分一致・未解決ヒントの分離、`me` 解決、大文字小文字
3. **クエリ構築**: `IssueSearchCriteria` → `/issues.json` クエリ項目（`issue_id` CSV 上限、日付演算子 `><`、`status_id=open`、`sort`）の写像
4. **AIInputBudget 適用**: 候補 20 件超・説明 4,000 字超の切り詰めと省略注意書きの挿入（7.2, 7.3）
5. **AIStructuredTaskRunner**: 蓄積・キャンセル・`AIError` 伝播

### Integration Tests（MockURLProtocol + フェイク AIService）

1. **ハイブリッド検索**: search.json 候補あり → issues.json 絞り込み / 候補 0 件で 2 段目を呼ばない / search.json 404 → `subject=~` フォールバック
2. **SearchViewModel**: AI ON 解釈成功 / 解釈失敗フォールバック + 通知 / AI OFF 直行 / 空クエリ無送信 / 手動調整で AI 呼び出しゼロ（スパイで検証）
3. **DuplicateDetectionSession + ComposerVM**: 重複あり → 警告 → 続行で作成 / タイムアウト → 作成続行 / 両方空でリクエストゼロ
4. **RelatedIssuesSession / ProjectSummarySession**: 2 段実行・自身除外・候補 0 件/集約空で AI 非実行・cancel の独立性（他セッション継続）
5. **サーバー切替**: 切替後に旧サーバー結果が破棄されること（AppCoordinator 経由）

### E2E/UI Tests（minedockUITests: Docker Redmine + `MINEDOCK_UITEST_FAKE_AI_STREAM`）

1. 自然言語検索: フェイク解釈 JSON → 条件チップ表示 → 結果選択でタブが開く
2. 条件チップの手動削除 → 再検索で結果更新
3. 重複警告 → 「このまま起票」で作成成功 / 「既存チケットを開く」で入力保持
4. プロジェクトサマリーのストリーミング表示と中断
5. AI OFF 状態: 検索はキーワード動作・発見系 UI が非表示

> フェイク AI は固定応答 1 種のためテストごとに `MINEDOCK_UITEST_FAKE_AI_STREAM` へ該当 JSON/テキストを設定して起動する（既存機構のまま拡張不要）。

## Security Considerations

- **外部送信の最小化**（7.1）: AI へ渡すデータは入力型（`SearchInterpretationInput` 等）に列挙されたフィールドのみ。プロジェクト一覧・メンバー一覧・API キー・URL は送信しない。候補は search.json の抜粋（既にサーバーが返した部分文字列）に限定する
- **同意ゲート**（7.4, 6.3）: 送信経路は必ず `AIService.stream` を通り、既存の送信前ガード（有効化・同意・設定完備）が適用される。本機能はガードを迂回する経路を作らない
- **Redmine 認証**: 既存規約どおり API キーはヘッダーのみ（`/search.json` も同様）
- **AI 出力の信頼境界**: 構造化出力はパーサー検証後のみ利用し、ID は候補集合との整合を強制する。AI 出力テキストを URL・クエリへ直接埋め込まない

## Performance & Scalability

- 検索は 2 段で最大 2 HTTP リクエスト + AI 1 回。AI 解釈は 1,024 トークン上限・temperature 0 で応答遅延を最小化する
- 候補・集約の取得上限（候補 30/AI 入力 20・集約 100+15）により、大規模プロジェクトでも入力サイズと転送量を一定に抑える（`AIInputBudget` 既定 40,000 字の内側で運用）
- 重複検出はプリフライト全体 10 秒のハードリミットで起票 UX を保護する
- 検索結果は非キャッシュだが、結果から開く詳細は既存 TTL キャッシュに乗るため、閲覧遷移の体感は既存と同等
