# 技術設計書: issue-editing

## 概要 (Overview)

**Purpose**: 本機能は、閲覧専用だった minedock の Redmine クライアントに編集系機能（チケット説明の編集・コメントの追加・コメントの編集・チケットの新規作成）を追加し、Redmine ユーザーがブラウザへ切り替えることなくチケットの更新・登録を完結できるようにする。

**Users**: Redmine を日常的に利用する開発者・PM が、チケット詳細画面からのインライン編集・コメント投稿、およびプロジェクトツリーからのチケット新規作成に利用する。

**Impact**: 既存の読み取り専用アーキテクチャ（redmine-client 仕様）を書き込み対応に拡張する。`RedmineAPIClient` に POST/PUT 経路、`RedmineService` に書き込みファサード、`CacheStore` にプレフィックス失効を追加し、UI 層には編集セッション（小さな ObservableObject）と新規作成フォーム（`Features/IssueComposer/`）を新設する。既存の GET 経路・キャッシュ方針・調停規約（`AppCoordinator`）は変更せずに延長する。

### ゴール (Goals)

- チケット説明の編集・コメント追加・コメント編集・チケット新規作成を Redmine REST API 経由で提供する（要件 1〜4）。
- 保存中の二重実行防止・失敗時の入力保持と再試行・破棄確認・キャッシュ整合・競合通知という一貫した編集操作の安全性を保証する（要件 5）。
- 既存の依存方向（Types → Service → ViewModel → View）とテスト容易性（プロトコル注入・`MockURLProtocol`）を維持したまま拡張する。

### 非ゴール (Non-Goals)

- チケット・コメントの削除、添付ファイルのアップロード、Wiki ページの編集。
- ステータス・担当者・優先度など説明以外の既存チケット属性の一括編集 UI。
- 複数チケットの一括操作、オフライン編集キュー、サーバー側にない真の楽観ロック機構の実現。

## 境界コミットメント (Boundary Commitments)

### 本仕様が所有するもの (This Spec Owns)

- Redmine への書き込み操作契約: `PUT /issues/{id}.json`（説明編集・コメント追加）、`PUT /journals/{id}.json`（コメント編集）、`POST /issues.json`（新規作成）と、そのリクエスト DTO（Encodable）・204/201 ハンドリング。
- 書き込み成功後のキャッシュ整合ポリシー（詳細キーの失効 + 再取得、一覧キャッシュのプレフィックス失効）。
- 編集 UI の状態機械: `SaveState`（idle / saving / failed）、編集セッション（説明・コメント追加・コメント編集）、新規作成フォームのドラフトとバリデーション。
- 競合検知（`updatedOn` スナップショット比較）と破棄確認（未保存変更ガード）のユーザー通知フロー。
- 作成フォーム用メタデータ取得契約（`/enumerations/issue_priorities.json`、`/projects/{id}.json?include=trackers`）。

### 境界外 (Out of Boundary)

- 読み取り系の既存契約（プロジェクトツリー・チケット閲覧・Wiki 閲覧・フィルタ）の仕様変更 — redmine-client 仕様が所有（本仕様は加法的拡張のみ）。
- サーバー管理（登録・接続テスト・Keychain 保存）— 既存のまま利用（要件 5.2 は既存の認証ヘッダー注入を再利用して満たす）。
- 本文レンダリング契約 `ContentRenderer` の変更 — 編集はプレーンテキストの `TextEditor` で行い（要件 1.6）、レンダリングは保存後の再取得結果に対して既存経路で行う。
- Redmine サーバー側の権限設定・バージョンアップ。

### 許可される依存 (Allowed Dependencies)

- 既存 Core 層: `RedmineAPIClient` / `RedmineService` / `RedmineMapper` / `CacheStore` / `AppError` / `RedmineServerContext`（拡張して利用）。
- 既存 App 層: `AppCoordinator` の調停規約（UI イベントは調停メソッド経由）。
- Redmine REST API（外部・読み書き）。新規 SPM 依存は追加しない。
- 依存方向の制約: `Types(Models/DTO) → Service(Redmine/Cache) → ViewModel/Session → View` を厳守。逆方向 import は禁止（レビューでエラー扱い）。

### 再検証トリガー (Revalidation Triggers)

- `RedmineService` プロトコルへの書き込みメソッド追加、`CacheStore` へのプレフィックス失効追加（redmine-client 仕様の消費者は加法的変更として再確認）。
- `Issue` / `IssueDTO` への `updatedOn` 追加（キャッシュ用 Codable ラッパーのスキーマ変化）。
- `AppError` への `unsupported` ケース追加（エラー表示分岐を持つ View の網羅性再確認）。
- `AppCoordinator` の調停メソッド（タブクローズ・サーバー切替）への破棄確認ゲート挿入。

## アーキテクチャ (Architecture)

### 既存アーキテクチャ分析

- **現行パターン**: MVVM + プロトコル抽象化 Service 層（redmine-client 設計書参照）。`RedmineAPIClient`（actor）が認証・デコード・`AppError` 正規化を集約し、`DefaultRedmineService`（actor）がリード/ライトスルーキャッシュのファサードを提供。UI イベントは `AppCoordinator` の調停メソッドを経由する。
- **維持すべき統合点**: `RedmineServerContext` の受け渡し、`CacheKey(serverId:identifier:)` のキー設計、`LoadState` による取得状態表現、`MockURLProtocol` テスト基盤。
- **本機能で解消するギャップ**: `makeRequest` の GET 固定（→ メソッド + Encodable ボディ対応）、`Issue`/`IssueDTO` の `updatedOn` 欠落（→ 競合検知の前提として追加）、一覧キャッシュの精密失効手段の欠落（→ プレフィックス失効）。

### アーキテクチャパターンと境界マップ

```mermaid
graph TB
    subgraph View_Layer
        IssueDetail[IssueDetailView 既存拡張]
        DescEditor[DescriptionEditorView 新規]
        CommentCompose[CommentComposeView 新規]
        CommentEdit[CommentEditView 新規]
        ComposerView[IssueComposerView 新規]
        TreeView[ProjectTreeView 既存拡張]
    end

    subgraph Session_ViewModel_Layer
        IssueVM[IssueViewModel と IssueTab 既存拡張]
        DescSession[DescriptionEditSession 新規]
        ComposeSession[CommentComposeSession 新規]
        EditSession[CommentEditSession 新規]
        ComposerVM[IssueComposerViewModel 新規]
        TreeVM[ProjectTreeViewModel 既存拡張]
    end

    subgraph App_Layer
        Coordinator[AppCoordinator 既存拡張 破棄確認と作成調停]
    end

    subgraph Service_Layer
        RedmineSvc[RedmineService 書き込みメソッド追加]
        Cache[CacheStore プレフィックス失効追加]
    end

    subgraph Infrastructure
        APIClient[RedmineAPIClient POST PUT 対応]
        RedmineAPI[Redmine REST API]
    end

    IssueDetail --> DescEditor
    IssueDetail --> CommentCompose
    IssueDetail --> CommentEdit
    DescEditor --> DescSession
    CommentCompose --> ComposeSession
    CommentEdit --> EditSession
    ComposerView --> ComposerVM
    TreeView --> Coordinator
    IssueDetail --> IssueVM

    IssueVM --> DescSession
    IssueVM --> ComposeSession
    IssueVM --> EditSession
    Coordinator --> ComposerVM
    Coordinator --> IssueVM
    Coordinator --> TreeVM

    DescSession --> RedmineSvc
    ComposeSession --> RedmineSvc
    EditSession --> RedmineSvc
    ComposerVM --> RedmineSvc
    TreeVM --> RedmineSvc

    RedmineSvc --> APIClient
    RedmineSvc --> Cache
    APIClient --> RedmineAPI
```

**アーキテクチャ統合**:

- **採用パターン**: Option C ハイブリッド（`research.md` 参照）。Core 層の書き込み対応拡張 + UI 層の編集セッション分離 + 作成フォームの新フィーチャー化。
- **ドメイン/機能境界**: 既存チケットに対する編集（要件 1〜3）は `Features/IssueViewer/Editing/` に、新規作成（要件 4）はチケットに紐づかないため独立フィーチャー `Features/IssueComposer/` に配置する。書き込み通信・キャッシュ整合は `Core/` の共有 Service が単独所有し、UI 層はドラフト状態のみを所有する（隠れた共有所有なし）。
- **既存パターンの保持**: DTO はインフラ層に留め `RedmineMapper` でドメイン変換。View は表示のみ、ロジックはセッション/VM/Service。外部依存はプロトコル注入。入れ子 ObservableObject は直接 `@ObservedObject` する小ビューに分離（steering 教訓）。
- **新規コンポーネントの根拠**: 編集セッション 3 種は「保存状態機械 + ドラフト保持」という新しい責務境界を導入する。`IssueComposerViewModel` はタブモデル外の作成フローを分離する。`SaveState` は 4 操作共通の二重実行防止・失敗時入力保持（1.4/1.5, 2.4/2.5, 3.4/3.6, 4.7/4.8）を単一型で保証する。
- **調停規約の遵守**: タブクローズ・サーバー切替・作成成功後の連鎖（詳細を開く + ツリー更新）は必ず `AppCoordinator` の調停メソッドを経由する。

### テクノロジースタック

| Layer | 選択 / バージョン | 機能における役割 | 備考 |
|-------|------------------|------------------|------|
| Frontend / UI | SwiftUI（`TextEditor`, `confirmationDialog`, `sheet`） | 編集入力・破棄確認・作成フォーム表示 | 新規 SPM 依存なし。編集はプレーンテキスト（要件 1.6） |
| Service / 連携 | URLSession + `RedmineAPIClient`（actor）拡張 | POST/PUT + JSON ボディ、201/204 ハンドリング | `X-Redmine-API-Key` ヘッダー再利用（要件 5.2） |
| Data / Storage | `InMemoryCacheStore` 拡張 | 書き込み後の詳細再取得キャッシュ + 一覧プレフィックス失効（要件 5.3） | 永続化なしの既存方針を維持 |
| 並行処理 | Swift Concurrency（`async/await`, `actor`, `@MainActor`） | 全書き込み通信の非同期実行（要件 5.5） | 既存標準を踏襲 |

## ファイル構成計画 (File Structure Plan)

### ディレクトリ構成（新規ファイル）

```
MinedockKit/
├── Core/
│   ├── Common/
│   │   └── SaveState.swift              # 保存状態機械（idle/saving/failed）共通型
│   └── Models/
│       ├── IssueDraft.swift             # 新規作成の入力値オブジェクト
│       └── IssueCreationMetadata.swift  # Tracker / IssuePriority / 作成フォーム選択肢
├── Features/
│   ├── IssueViewer/
│   │   └── Editing/
│   │       ├── DescriptionEditSession.swift  # 説明編集の状態機械（要件1）
│   │       ├── DescriptionEditorView.swift
│   │       ├── CommentComposeSession.swift   # コメント追加の状態機械（要件2）
│   │       ├── CommentComposeView.swift
│   │       ├── CommentEditSession.swift      # コメント編集の状態機械（要件3）
│   │       └── CommentEditView.swift
│   └── IssueComposer/
│       ├── IssueComposerViewModel.swift      # 新規作成フォームの状態管理（要件4）
│       └── IssueComposerView.swift           # シート表示の作成フォーム
```

> `Editing/` 配下は「Session（ObservableObject・View 非依存）+ View（Session を直接 `@ObservedObject`）」のペアで同一パターンに従う。

### 変更ファイル

- `MinedockKit/Core/Redmine/RedmineAPIClient.swift` — `makeRequest` に HTTP メソッド + Encodable ボディ対応を追加（既定値で既存 GET 互換維持）。`updateIssue` / `updateJournal` / `createIssue` / `issuePriorities` / `projectTrackers` を追加。204 送信経路と `updateJournal` の 404/405/406 → `unsupported` 再マップ。
- `MinedockKit/Core/Redmine/RedmineDTO.swift` — リクエスト DTO（`IssueUpdateRequestDTO` / `JournalUpdateRequestDTO` / `IssueCreateRequestDTO`、Encodable）、`IssuePriorityDTO` / `TrackerDTO`、`IssueDTO.updatedOn`（`updated_on`）を追加。
- `MinedockKit/Core/Redmine/RedmineMapper.swift` — `updatedOn` 変換、`Tracker` / `IssuePriority` / `IssueCreationMetadata` 変換を追加。
- `MinedockKit/Core/Redmine/RedmineService.swift` — プロトコルへ書き込み 5 メソッド + `refreshIssueDetail` を追加。`DefaultRedmineService` に「PUT/POST → 失効 → 再取得 → 返却」実装とキャッシュ用 `CodableIssue` への `updatedOn` 追加。
- `MinedockKit/Core/Persistence/CacheStore.swift` — `invalidate(serverId:identifierPrefix:)` をプロトコルと `InMemoryCacheStore` に追加。
- `MinedockKit/Core/Models/Issue.swift` — `updatedOn: Date?` を追加。
- `MinedockKit/Core/Common/AppError.swift` — `case unsupported(String)` を追加。
- `MinedockKit/App/AppCoordinator.swift` — 破棄確認ゲート（`pendingDiscard` / `requestCloseTab` / `selectServer` 拡張）、作成フォーム調停（`presentIssueComposer` / 作成成功時の詳細オープン + ツリー更新）を追加。
- `MinedockKit/Features/IssueViewer/IssueViewModel.swift` — `IssueTab` に編集セッションの生成・保持・`hasUnsavedChanges` 集約を追加。保存成功時の詳細差し替え + 再レンダリング。
- `MinedockKit/Features/IssueViewer/IssueDetailView.swift` — 説明の編集ボタン/エディタ切替、コメント行の編集ボタン、コメント入力欄の組み込み。
- `MinedockKit/Features/ProjectTree/ProjectTreeViewModel.swift` — `refreshIssues(projectId:)`（作成後の一覧再取得）を追加。
- `MinedockKit/Features/ProjectTree/ProjectTreeView.swift` — 「新しいチケット」コンテキストメニュー（`Button` + `.plain`、steering 教訓に従う）。
- `MinedockKit/App/AppShellView.swift` — 破棄確認 `confirmationDialog` と作成フォーム `sheet` のホスト。
- `project.yml` — 変更不要（ソース追加後に **`xcodegen generate` の再実行が必須**）。

## システムフロー (System Flows)

### 説明編集の保存（競合チェック付き）（要件 1.2, 1.4, 1.5, 5.3, 5.4）

```mermaid
sequenceDiagram
    participant U as User
    participant V as DescriptionEditorView
    participant S as DescriptionEditSession
    participant SVC as RedmineService
    participant API as RedmineAPIClient

    U->>V: 保存
    V->>S: save()
    S->>S: saveState = saving 二重実行防止
    S->>SVC: refreshIssueDetail(ctx, id) キャッシュバイパス
    SVC->>API: GET issues id json
    API-->>SVC: 最新 Issue updatedOn
    alt updatedOn がスナップショットと一致
        S->>SVC: updateIssueDescription(ctx, id, draft)
        SVC->>API: PUT issues id json description
        API-->>SVC: 204 No Content
        SVC->>SVC: issue キー失効 再取得 キャッシュ格納
        SVC-->>S: 更新後 Issue
        S-->>V: 編集終了 詳細表示を更新
    else updatedOn が進んでいる 競合
        S-->>V: ConflictPrompt 上書き or キャンセル
        U->>V: 上書き保存 を選択
        V->>S: confirmOverwrite()
        S->>SVC: updateIssueDescription(ctx, id, draft)
        Note over S,SVC: 以降は成功経路と同じ
    end
    alt リクエスト失敗
        SVC-->>S: AppError
        S->>S: saveState = failed draft は保持
        S-->>V: エラー表示 + 再試行ボタン
    end
```

> 競合チェックは説明編集・コメント編集のみに適用する（コメント追加は追記操作で破壊がないため省略。`research.md` の設計判断参照）。`updatedOn` が取得できないサーバーではチェックをスキップし従来動作（無警告上書き）へグレースフルデグレードする。

### チケット新規作成（要件 4.3, 4.5, 4.6, 5.3）

```mermaid
sequenceDiagram
    participant U as User
    participant T as ProjectTreeView
    participant C as AppCoordinator
    participant VM as IssueComposerViewModel
    participant SVC as RedmineService
    participant API as RedmineAPIClient

    U->>T: プロジェクトで 新しいチケット
    T->>C: presentIssueComposer(project)
    C->>VM: 生成 + シート表示
    VM->>SVC: loadIssueCreationMetadata(ctx, projectId)
    SVC->>API: GET enumerations issue_priorities json
    SVC->>API: GET projects id json include trackers
    API-->>VM: トラッカー 優先度 選択肢
    U->>VM: 題名 説明 トラッカー 優先度を入力し作成
    VM->>VM: 題名必須バリデーション saveState = saving
    VM->>SVC: createIssue(ctx, draft)
    SVC->>API: POST issues json
    API-->>SVC: 201 Created + issue JSON
    SVC->>SVC: 一覧キャッシュを issues プレフィックスで失効
    SVC-->>VM: 作成された Issue
    VM->>C: issueCreated(issue, projectId)
    C->>C: シートを閉じる
    C->>C: openIssue(issue.id) 詳細タブで開く
    C->>C: treeViewModel.refreshIssues(projectId) 一覧反映
```

### 破棄確認ゲート（要件 5.1）

```mermaid
flowchart TD
    A[破棄しうる操作 タブを閉じる サーバー切替 キャンセル シートを閉じる アプリ終了] --> B{未保存の編集があるか}
    B -- なし --> C[操作を即実行]
    B -- あり --> D[AppCoordinator.pendingDiscard に操作を保留]
    D --> E[confirmationDialog を表示]
    E -- 破棄する --> F[保留した操作を実行 ドラフト破棄]
    E -- 編集を続ける --> G[操作を中止 ドラフト保持]
```

> 対象操作: `requestCloseTab`（タブクローズ）、`selectServer`（サーバー切替、全タブの dirty を集約判定）、各編集セッションの `cancel`（dirty 時のみ確認）、作成シートの dismiss、**アプリ終了（Cmd+Q / ウィンドウクローズ）**。ツリーからの別チケット選択はタブ追加であり既存編集を破壊しないため対象外。
>
> アプリ終了は `NSApplicationDelegateAdaptor` の `applicationShouldTerminate(_:)` でフックし、全タブ + 作成フォームの dirty を集約判定して未保存変更があれば `.terminateCancel` を返しつつ確認ダイアログを表示、承諾時に `NSApp.terminate` を再実行する（要件 5.1 の「破棄する操作を含む」にアプリ終了を含める解釈）。

## 要件トレーサビリティ (Requirements Traceability)

| Requirement | 概要 | Components | Interfaces | Flows |
|-------------|------|------------|------------|-------|
| 1.1 | 説明を編集可能領域に表示 | DescriptionEditSession, DescriptionEditorView | IssueTab.beginDescriptionEdit | — |
| 1.2 | 保存→更新リクエスト→表示反映 | DescriptionEditSession, RedmineService | updateIssueDescription | 説明編集フロー |
| 1.3 | 取り消しで破棄・表示復帰 | DescriptionEditSession | cancel + 破棄確認 | 破棄確認フロー |
| 1.4 | 失敗時入力保持 + 再試行 | DescriptionEditSession | SaveState.failed | 説明編集フロー |
| 1.5 | 二重実行防止 + 処理中表示 | DescriptionEditSession | SaveState.saving | 説明編集フロー |
| 1.6 | 記法プレーンテキスト扱い | DescriptionEditorView | TextEditor（変換なし） | — |
| 2.1 | コメント入力・送信手段 | CommentComposeSession, CommentComposeView | IssueTab.commentCompose | — |
| 2.2 | 送信→コメント一覧反映 | CommentComposeSession, RedmineService | addComment | 説明編集フローと同型 |
| 2.3 | 空/空白のみは送信しない | CommentComposeSession | validate（トリム後非空） | — |
| 2.4 | 失敗時入力保持 + 再試行 | CommentComposeSession | SaveState.failed | — |
| 2.5 | 二重実行防止 + 処理中表示 | CommentComposeSession | SaveState.saving | — |
| 3.1 | コメントを編集可能領域に表示 | CommentEditSession, CommentEditView | IssueTab.beginCommentEdit | — |
| 3.2 | 保存→更新→一覧反映 | CommentEditSession, RedmineService | updateComment | 説明編集フローと同型 |
| 3.3 | 取り消しで破棄・表示復帰 | CommentEditSession | cancel + 破棄確認 | 破棄確認フロー |
| 3.4 | 拒否時（権限含む）入力保持 + エラー表示 | CommentEditSession, AppError | unauthorized 表示分岐 | — |
| 3.5 | 非対応サーバーのエラー通知 | RedmineAPIClient, AppError | unsupported への再マップ | — |
| 3.6 | 二重実行防止 + 処理中表示 | CommentEditSession | SaveState.saving | — |
| 4.1 | プロジェクト指定の作成手段 | ProjectTreeView, AppCoordinator | presentIssueComposer | 新規作成フロー |
| 4.2 | 題名/説明/トラッカー/優先度フォーム | IssueComposerView, IssueComposerViewModel | IssueDraft | 新規作成フロー |
| 4.3 | 選択肢をサーバーから取得 | RedmineService, RedmineAPIClient | loadIssueCreationMetadata | 新規作成フロー |
| 4.4 | 題名未入力は実行しない | IssueComposerViewModel | validate（題名必須） | — |
| 4.5 | 作成→詳細表示で開く | IssueComposerViewModel, AppCoordinator | createIssue + openIssue | 新規作成フロー |
| 4.6 | ツリー一覧へ反映 | AppCoordinator, ProjectTreeViewModel, CacheStore | refreshIssues + prefix 失効 | 新規作成フロー |
| 4.7 | 失敗時入力保持 + 再試行 | IssueComposerViewModel | SaveState.failed | 新規作成フロー |
| 4.8 | 二重実行防止 + 処理中表示 | IssueComposerViewModel | SaveState.saving | 新規作成フロー |
| 5.1 | 破棄操作の確認 | AppCoordinator, 各セッション | hasUnsavedChanges + pendingDiscard | 破棄確認フロー |
| 5.2 | API キー認証の付与 | RedmineAPIClient（既存） | makeRequest ヘッダー注入 | 全書き込みフロー |
| 5.3 | 成功時キャッシュ整合 | DefaultRedmineService, CacheStore | 失効 + 再取得 + prefix 失効 | 説明編集/新規作成フロー |
| 5.4 | 競合/上書きの通知 | DescriptionEditSession, CommentEditSession | updatedOn 比較 + ConflictPrompt | 説明編集フロー |
| 5.5 | 非同期通信で UI 応答維持 | 全 Service/Session | async/await + @MainActor | 全フロー |

## コンポーネントとインターフェース (Components and Interfaces)

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| RedmineAPIClient（拡張） | Core/Redmine | POST/PUT + 201/204 ハンドリングの追加 | 1.2, 2.2, 3.2, 3.5, 4.3, 4.5, 5.2, 5.5 | Redmine REST API (P0) | Service, API |
| RedmineService（拡張） | Core/Redmine | 書き込みファサード + キャッシュ整合の事後条件 | 1.2, 2.2, 3.2, 4.3, 4.5, 5.3 | RedmineAPIClient (P0), CacheStore (P0) | Service |
| CacheStore（拡張） | Core/Persistence | 一覧キャッシュのプレフィックス失効 | 4.6, 5.3 | — | Service |
| SaveState | Core/Common | 保存状態機械の共通型 | 1.4, 1.5, 2.4, 2.5, 3.4, 3.6, 4.7, 4.8 | — | State |
| DescriptionEditSession | Features/IssueViewer/Editing | 説明編集のドラフト・保存・競合検知 | 1.1-1.6, 5.4 | RedmineService (P0) | State |
| CommentComposeSession | Features/IssueViewer/Editing | コメント追加のドラフト・検証・送信 | 2.1-2.5 | RedmineService (P0) | State |
| CommentEditSession | Features/IssueViewer/Editing | コメント編集のドラフト・保存・競合検知 | 3.1-3.6, 5.4 | RedmineService (P0) | State |
| IssueComposerViewModel | Features/IssueComposer | 新規作成フォームの状態・検証・作成実行 | 4.1-4.8 | RedmineService (P0) | State |
| IssueTab / IssueViewModel（拡張） | Features/IssueViewer | 編集セッションの生成・保持・dirty 集約 | 1.1, 2.1, 3.1, 5.1 | 各 Session (P0) | State |
| ProjectTreeViewModel（拡張） | Features/ProjectTree | 作成後のチケット一覧再取得 | 4.6 | RedmineService (P0) | State |
| AppCoordinator（拡張） | App | 破棄確認ゲート + 作成フローの調停 | 4.1, 4.5, 4.6, 5.1 | 各 VM (P0) | State |

UI 専用コンポーネント（`DescriptionEditorView`, `CommentComposeView`, `CommentEditView`, `IssueComposerView`, `IssueDetailView` / `ProjectTreeView` / `AppShellView` の変更）は新境界を導入しないためサマリ行に集約する。実装メモ: すべての編集 View は対応するセッションを**直接 `@ObservedObject`** し（steering 教訓）、行内アクションは `Button`（`.buttonStyle(.plain)`）で実装する。

### Core / Common

#### SaveState

| Field | Detail |
|-------|--------|
| Intent | 4 操作共通の保存状態機械（二重実行防止・失敗時入力保持）を単一型で表現する |
| Requirements | 1.4, 1.5, 2.4, 2.5, 3.4, 3.6, 4.7, 4.8 |

**Contracts**: State [x]

##### State Management

```swift
/// 書き込み操作の進行状態。ドラフト本文は各セッションが別プロパティで保持し、
/// failed へ遷移してもドラフトは破棄されない（失敗時入力保持の不変条件）。
enum SaveState: Equatable {
    case idle
    case saving
    case failed(AppError)

    var isSaving: Bool { self == .saving }
}
```

- 状態遷移: `idle → saving →（成功時）idle + セッション終了 /（失敗時）failed → saving（再試行）`。
- 不変条件: `saving` 中は保存/送信操作を受け付けない（View はボタンを disable し `ProgressView` を表示）。`failed` はエラー内容と再試行手段を必ず伴う。

### Core / Redmine

#### RedmineAPIClient（拡張）

| Field | Detail |
|-------|--------|
| Intent | 既存 actor に書き込みエンドポイント（POST/PUT + JSON ボディ + 201/204）を追加する |
| Requirements | 1.2, 2.2, 3.2, 3.5, 4.3, 4.5, 5.2, 5.5 |

**責務と制約**
- `makeRequest` を `method: HTTPMethod = .get, body: Data? = nil` に拡張（既定値で既存 GET 呼び出しと完全互換）。ボディ付与時は `Content-Type: application/json` を設定。
- 認証は既存どおり `X-Redmine-API-Key` ヘッダーのみ（要件 5.2。クエリ露出禁止の不変条件を維持）。
- 204 レスポンス用の `sendNoContent`（デコードなし）を追加。201 は既存 `send`（デコードあり）を再利用。
- **`updateJournal` に限り** 404 / 405 / 406 を `AppError.unsupported` へ再マップする（Redmine < 5.0 非対応の判定。要件 3.5）。他エンドポイントの 404 は従来どおり `notFound`。

**依存関係**
- Inbound: DefaultRedmineService — 書き込み要求（P0）
- External: Redmine REST API — 書き込み先（P0）。`research.md` に API 検証結果を記録済み

**Contracts**: Service [x] / API [x]

##### Service Interface

```swift
extension RedmineAPIClient {
    /// 説明編集・コメント追加（PUT /issues/{id}.json → 204）。
    func updateIssue(id: Int, fields: IssueUpdateRequestDTO) async throws
    /// コメント編集（PUT /journals/{id}.json → 204）。非対応サーバーは AppError.unsupported。
    func updateJournal(id: Int, notes: String) async throws
    /// チケット新規作成（POST /issues.json → 201 + issue JSON）。
    func createIssue(_ draft: IssueCreateRequestDTO) async throws -> IssueDTO
    /// 優先度一覧（GET /enumerations/issue_priorities.json）。
    func issuePriorities() async throws -> [IssuePriorityDTO]
    /// プロジェクトのトラッカー一覧（GET /projects/{id}.json?include=trackers）。
    func projectTrackers(projectId: String) async throws -> [TrackerDTO]
}
```

- Preconditions: `updateJournal` の `notes` は呼び出し側でトリム済み・非空（空 notes はジャーナル削除を引き起こすため送信禁止の不変条件）。
- Postconditions: 失敗時は `AppError`（422 は既存 `bodyMessage` により `errors` 配列をメッセージ化した `validation`）を throw。
- Invariants: リクエストボディ（ドラフト本文）をログに出力しない。

##### API Contract

| Method | Endpoint | Request | Response | Errors |
|--------|----------|---------|----------|--------|
| PUT | /issues/:id.json | `{"issue":{"description":"..."}}` または `{"issue":{"notes":"..."}}` | 204 No Content | 401/403, 404, 422, 5xx |
| PUT | /journals/:id.json | `{"journal":{"notes":"..."}}` | 204 No Content | 401/403, 404/405/406→unsupported, 422, 5xx |
| POST | /issues.json | `{"issue":{"project_id","subject","description","tracker_id","priority_id"}}` | 201 + `{"issue":{...}}` | 401/403, 404, 422, 5xx |
| GET | /enumerations/issue_priorities.json | header(API key) | `{"issue_priorities":[{id,name,is_default}]}` | 401, 5xx |
| GET | /projects/:id.json?include=trackers | header(API key) | `{"project":{...,"trackers":[{id,name}]}}` | 401, 404, 5xx |

#### RedmineService（拡張）

| Field | Detail |
|-------|--------|
| Intent | 書き込み操作のファサード。成功時のキャッシュ整合（失効 + 再取得）を事後条件として保証する |
| Requirements | 1.2, 2.2, 3.2, 4.3, 4.5, 5.3 |

**責務と制約**
- PUT 成功（204）後に `issue/{id}` キーを失効し、詳細を再取得してキャッシュへ格納した最新 `Issue` を返す（表示反映と要件 5.3 を単一メソッドで保証）。
- `createIssue` 成功（201）後は当該サーバーの一覧キャッシュ（`issues?` プレフィックス）を失効する。
- `refreshIssueDetail` はキャッシュをバイパスして再取得し、キャッシュを最新化する（競合チェックと手動再読込に共用）。
- ドメインモデルのみを返し、DTO を上位層へ漏らさない（既存不変条件を維持）。

**依存関係**
- Inbound: 各編集セッション / IssueComposerViewModel / ProjectTreeViewModel（P0）
- Outbound: RedmineAPIClient（P0）, CacheStore（P0）, RedmineMapper（P1）

**Contracts**: Service [x]

##### Service Interface

```swift
protocol RedmineService {
    // --- 既存メソッド（変更なし）は省略 ---

    /// キャッシュをバイパスして詳細を再取得し、キャッシュを最新化する（競合チェック・再読込に共用）。
    func refreshIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError>
    /// 説明を更新し、更新後の詳細（キャッシュ整合済み）を返す。
    func updateIssueDescription(_ ctx: RedmineServerContext, issueId: Int, description: String) async -> Result<Issue, AppError>
    /// コメントを追加し、更新後の詳細（キャッシュ整合済み）を返す。
    func addComment(_ ctx: RedmineServerContext, issueId: Int, notes: String) async -> Result<Issue, AppError>
    /// コメントを更新し、更新後の詳細（キャッシュ整合済み）を返す。
    func updateComment(_ ctx: RedmineServerContext, issueId: Int, journalId: Int, notes: String) async -> Result<Issue, AppError>
    /// チケットを作成し、作成された Issue を返す。一覧キャッシュはプレフィックス失効する。
    func createIssue(_ ctx: RedmineServerContext, draft: IssueDraft) async -> Result<Issue, AppError>
    /// 作成フォーム用のトラッカー・優先度選択肢を取得する（キャッシュ対象）。
    func loadIssueCreationMetadata(_ ctx: RedmineServerContext, projectIdentifier: String) async -> Result<IssueCreationMetadata, AppError>
}
```

- Preconditions: `notes` / `description` は呼び出し側でバリデーション済み（コメントはトリム後非空）。`draft.subject` は非空。
- Postconditions: 書き込み成功時、`issue/{id}` キャッシュは更新後の内容と整合している（要件 5.3）。`createIssue` 成功時、`issues?` プレフィックスの一覧キャッシュは失効済み。
- Invariants: 書き込み失敗時はキャッシュを変更しない（表示中の旧データを破壊しない）。

**実装メモ**
- Integration: `loadIssueCreationMetadata` はキー `creation-meta/{projectId}` で既定 TTL キャッシュ（フィルタメタデータと同型）。
- Validation: PUT 後の再取得が失敗した場合は書き込み成功 + 表示更新失敗として扱い、`issue/{id}` を失効のみして `Result.failure` を返す（次回表示で再取得される）。
- Risks: 書き込み 1 回につき GET が 1 回増える（204 仕様上不可避。`research.md` 参照）。

### Core / Persistence

#### CacheStore（拡張）

| Field | Detail |
|-------|--------|
| Intent | 複合キーの一覧キャッシュをプレフィックスで精密失効する |
| Requirements | 4.6, 5.3 |

**Contracts**: Service [x]

##### Service Interface

```swift
protocol CacheStore {
    // --- 既存メソッド（変更なし）は省略 ---

    /// 指定サーバーの identifier が prefix で始まるエントリを全失効する。
    func invalidate(serverId: ServerID, identifierPrefix: String) async
}
```

- Postconditions: `identifier.hasPrefix(prefix)` に一致するエントリの `value` は `nil` を返す。他サーバー・他プレフィックスのエントリは影響を受けない。

**実装メモ**
- Integration: `DefaultRedmineService.createIssue` が prefix `"issues?"` で使用。`InMemoryCacheStore` は既存 `invalidateAll` と同型の辞書フィルタで実装。
- Risks: `CacheStore` プロトコル変更は redmine-client 仕様の再検証トリガー（加法的変更のため既存実装への影響はメソッド追加のみ）。

### Features / IssueViewer / Editing（編集セッション）

#### DescriptionEditSession / CommentComposeSession / CommentEditSession

| Field | Detail |
|-------|--------|
| Intent | 編集ドラフト・保存状態機械・競合検知を View 非依存に保持する（`@MainActor ObservableObject`） |
| Requirements | 1.1-1.6 / 2.1-2.5 / 3.1-3.6, 5.4, 5.5 |

**責務と制約（共通）**
- ドラフト本文・`SaveState`・`hasUnsavedChanges` を所有する。`RedmineService` はプロトコル注入。
- `saving` 中の再入を拒否（要件 1.5, 2.5, 3.6）。失敗時は `failed(AppError)` へ遷移しドラフトを保持（要件 1.4, 2.4, 3.4）。
- 本文はプレーンテキストとして扱い、記法変換を行わない（要件 1.6。プレビューは非ゴール）。
- 競合検知（Description / CommentEdit のみ）: セッション開始時に比較キーをスナップショットし、`save()` 冒頭で `refreshIssueDetail` により最新を取得して比較。進んでいれば `conflictPrompt` を発行して PUT を保留。`confirmOverwrite()` で続行、`cancelOverwrite()` でドラフト保持のまま中断（要件 5.4）。比較キーが nil の場合はチェックをスキップ。
  - **比較キーの粒度**: Description は `Issue.updatedOn`、CommentEdit は**対象ジャーナル自身の `Journal.updatedOn`** を用いる。`issue.updated_on` はステータス変更・別コメント追加でも進むため、コメント編集で Issue レベル比較を使うと偽陽性（対象コメント無変更なのに競合警告）が高頻度に発生する。ジャーナルの `updated_on` はコメント編集 API と同じ Redmine 5.0+ で利用可能なため追加の互換性コストはない。
- CommentCompose / CommentEdit: 送信前にトリムし、空なら `validationMessage` を提示して送信しない（要件 2.3、およびジャーナル削除事故の防止）。

**依存関係（共通）**
- Inbound: IssueTab — セッション生成・結果受領（P0）
- Outbound: RedmineService — 書き込み実行（P0）

**Contracts**: State [x]

##### State Management

```swift
/// 競合検知時の確認内容（上書き / キャンセルの二択）。
struct ConflictPrompt: Equatable {
    let remoteUpdatedOn: Date
}

@MainActor
final class DescriptionEditSession: ObservableObject {
    @Published var draft: String                       // 現在の説明で初期化（1.1）
    @Published private(set) var saveState: SaveState   // 二重実行防止・失敗保持（1.4, 1.5）
    @Published private(set) var conflictPrompt: ConflictPrompt?  // 競合確認（5.4）

    var hasUnsavedChanges: Bool                        // draft != 初期値（5.1 の判定材料）

    func save() async                                  // 競合チェック → PUT → 完了通知（1.2）
    func confirmOverwrite() async                      // 競合承知で上書き実行（5.4）
    func cancelOverwrite()                             // 上書き中断（ドラフト保持）

    /// 保存成功時に更新後 Issue を親（IssueTab）へ通知するコールバック。
    var onSaved: ((Issue) -> Void)?
}

@MainActor
final class CommentComposeSession: ObservableObject {
    @Published var draft: String
    @Published private(set) var saveState: SaveState
    @Published private(set) var validationMessage: String?  // 空入力の通知（2.3）
    var hasUnsavedChanges: Bool
    func submit() async                                     // 検証 → PUT notes（2.2）
    var onSaved: ((Issue) -> Void)?
}

@MainActor
final class CommentEditSession: ObservableObject {
    let journalId: Int
    @Published var draft: String                        // 対象コメントで初期化（3.1）
    @Published private(set) var saveState: SaveState
    @Published private(set) var conflictPrompt: ConflictPrompt?
    @Published private(set) var validationMessage: String?
    var hasUnsavedChanges: Bool
    func save() async                                   // 検証 → 競合チェック（Journal.updatedOn 比較）→ PUT journals（3.2）
    func confirmOverwrite() async
    func cancelOverwrite()
    var onSaved: ((Issue) -> Void)?
}
```

- 永続化/一貫性: セッションはメモリのみ。保存成功時に `onSaved` で最新 `Issue` を `IssueTab` へ渡し、タブが `detailState` 差し替えと再レンダリング（既存 `renderBodies` 経路）を行う（1.2, 2.2, 3.2 の表示反映）。
- 並行性: 全 I/O は `async`、状態更新は `@MainActor`（要件 5.5）。

**実装メモ**
- Integration: `IssueTab` に `descriptionEdit: DescriptionEditSession?` / `commentCompose: CommentComposeSession` / `commentEdit: CommentEditSession?`（同時編集は 1 コメントのみ）を追加。`beginDescriptionEdit()` / `beginCommentEdit(journalId:)` で生成、キャンセル/成功で破棄。
- Validation: `cancel` は dirty 時に破棄確認（`AppCoordinator` の共通ゲートを利用）を経由する（1.3, 3.3, 5.1）。
- Risks: `unsupported` エラー（3.5）と `unauthorized`（3.4）は View 側で文言を分岐（エラーカテゴリ表参照）。

### Features / IssueComposer

#### IssueComposerViewModel

| Field | Detail |
|-------|--------|
| Intent | 新規作成フォームの選択肢取得・ドラフト・検証・作成実行を管理する |
| Requirements | 4.1-4.8, 5.5 |

**責務と制約**
- 表示時に `loadIssueCreationMetadata` でトラッカー・優先度を取得（`LoadState` で進行表現、失敗時は再試行。要件 4.3）。既定優先度（`isDefault`）を初期選択にする。
- 題名の必須検証（トリム後非空。要件 4.4）。未充足時は作成を実行せず `validationMessage` を提示。
- `SaveState` による二重実行防止（4.8）と失敗時入力保持 + 再試行（4.7）。
- 作成成功時は `onCreated(Issue)` コールバックで `AppCoordinator` へ通知する（詳細オープン・ツリー更新はコーディネータの責務）。

**依存関係**
- Inbound: AppCoordinator — 生成・表示・成功通知の受領（P0）
- Outbound: RedmineService — メタデータ取得・作成実行（P0）

**Contracts**: State [x]

##### State Management

```swift
@MainActor
final class IssueComposerViewModel: ObservableObject {
    let project: Project                                        // 作成先（4.1）
    @Published var draft: IssueDraft                            // 題名/説明/トラッカー/優先度（4.2）
    @Published private(set) var metadataState: LoadState<IssueCreationMetadata>  // 選択肢（4.3）
    @Published private(set) var saveState: SaveState            // 4.7, 4.8
    @Published private(set) var validationMessage: String?      // 題名必須（4.4）

    var hasUnsavedChanges: Bool                                 // いずれかの入力あり（5.1）

    func loadMetadata() async
    func create() async                                         // 検証 → POST（4.5）
    var onCreated: ((Issue) -> Void)?
}
```

**実装メモ**
- Integration: `IssueComposerView` はシートとして `AppShellView` にホストされ、本 VM を直接 `@ObservedObject` する。
- Validation: トラッカー・優先度はメタデータ取得成功後のみ選択可能（取得失敗時は作成ボタンを無効化し再試行を提示）。
- Risks: プロジェクトにトラッカーが 1 件もない場合は作成不可としてメッセージ表示（サーバー設定起因）。

### App / AppCoordinator（拡張）

| Field | Detail |
|-------|--------|
| Intent | 破棄確認ゲートと作成フロー（シート表示 → 詳細オープン + ツリー更新）の調停 |
| Requirements | 4.1, 4.5, 4.6, 5.1 |

**責務と制約**
- **破棄確認ゲート（5.1）**: `requestCloseTab(_:)` を新設し、対象タブの `hasUnsavedChanges`（説明・コメント編集・コメント入力の集約）が真なら `pendingDiscard` に操作を保留して `confirmationDialog` を駆動。`selectServer` も全タブ + 作成フォームの dirty を集約判定してから実行する。`closeActiveTab`（ショートカット）は `requestCloseTab` へ委譲。アプリ終了（Cmd+Q / ウィンドウクローズ）は `NSApplicationDelegateAdaptor` の `applicationShouldTerminate(_:)` から `hasAnyUnsavedChanges`（全タブ + 作成フォームの集約）を判定し、dirty なら `.terminateCancel` + `pendingDiscard`（承諾時 `NSApp.terminate` 再実行）を経由する。
- **作成フロー調停（4.1, 4.5, 4.6）**: `presentIssueComposer(project:)` で VM を生成しシート表示。`onCreated` 受領時にシートを閉じ、`openIssue(issue.id)`（詳細タブ。取得は既存経路）→ `treeViewModel.refreshIssues(projectId:)`（一覧反映）を順に実行する。

**Contracts**: State [x]

##### State Management

```swift
/// 確認待ちの破棄操作（実行内容をクロージャで保留する）。
struct PendingDiscard: Identifiable {
    let id = UUID()
    let message: String
    let onConfirm: () -> Void
}

@MainActor
extension AppCoordinator {
    @Published var composer: IssueComposerViewModel?   // シート表示駆動（nil = 非表示）
    @Published var pendingDiscard: PendingDiscard?     // confirmationDialog 駆動

    func presentIssueComposer(project: Project)        // 4.1
    func requestCloseTab(_ id: IssueTab.ID)            // dirty なら確認、そうでなければ即クローズ（5.1）
    func requestDismissComposer()                      // 作成フォームの破棄確認（5.1）
}
```

**実装メモ**
- Integration: `selectServer` は既存シグネチャを維持し、内部冒頭に dirty ゲートを挿入する（確認承諾後に既存処理を継続）。
- Validation: `pendingDiscard` は同時に 1 件のみ（後勝ちで置き換え）。
- Risks: サーバー切替時はタブが維持される現行実装のため、切替でコンテキストが変わる編集セッションは破棄対象とする（コンテキスト混在の防止）。

### Features / ProjectTree（拡張）

`ProjectTreeViewModel.refreshIssues(projectId: Int)` を追加する。該当ノードの `issuesState` を先頭ページから再取得して差し替える（`activate` の部分再実行と同型。要件 4.6）。呼び出し前に Service 側で一覧キャッシュが失効済みのため、必ずサーバーから最新を取得する。新境界を導入しないためサマリのみとする。

## データモデル (Data Models)

### ドメインモデル (Domain Model)

```mermaid
erDiagram
    Project ||--o{ Issue : contains
    Issue ||--o{ Journal : has
    Project ||--o{ Tracker : offers
    IssueDraft }o--|| Project : targets
    IssueDraft }o--|| Tracker : selects
    IssueDraft }o--o| IssuePriority : selects

    Issue {
        int id
        string subject
        string description
        date updatedOn
    }
    IssueDraft {
        string subject
        string description
        int trackerId
        int priorityId
    }
    Tracker {
        int id
        string name
    }
    IssuePriority {
        int id
        string name
        bool isDefault
    }
```

- **変更**: `Issue` に `updatedOn: Date?` を追加（説明編集の競合検知キー。要件 5.4）。`Journal` にも `updatedOn: Date?` を追加（コメント編集の競合検知キー。Redmine 5.0 未満など欠落サーバーでは nil → チェックスキップ）。
- **新規値オブジェクト**: `IssueDraft`（作成フォーム入力。`projectId` + `subject` + `description` + `trackerId` + `priorityId`）、`Tracker` / `IssuePriority` / `IssueCreationMetadata { trackers: [Tracker], priorities: [IssuePriority] }`。
- 不変条件: `IssueDraft.subject` はトリム後非空でなければ `createIssue` に渡せない（4.4）。コメント系の `notes` はトリム後非空（2.3、ジャーナル削除事故防止）。

### 論理データモデル (Logical Data Model)

- **永続化対象**: 追加なし（編集ドラフトは永続化しない。アプリ終了時も破棄確認ゲート（`applicationShouldTerminate`）を経由するため、無警告での入力喪失は発生しない）。
- **キャッシュ（インメモリ、既存方針）**:
  - `issue/{id}` — 書き込み成功時に失効 + 再取得で最新化（5.3）。`CodableIssue` / `CodableJournal` に `updatedOn` を追加。
  - `issues?{filter+page}` — チケット作成時に `"issues?"` プレフィックスで一括失効（4.6）。
  - `creation-meta/{projectId}` — トラッカー・優先度選択肢（新規、既定 TTL）。
- **参照整合性**: 書き込み失敗時はキャッシュ無変更（旧表示を破壊しない）。

### データ契約と統合 (Data Contracts & Integration)

- **リクエスト DTO（Encodable、インフラ層に閉じる）**:
  - `IssueUpdateRequestDTO`: `{"issue": {"description"?: String, "notes"?: String}}`（nil フィールドはエンコードから除外）。
  - `JournalUpdateRequestDTO`: `{"journal": {"notes": String}}`。
  - `IssueCreateRequestDTO`: `{"issue": {"project_id": Int, "subject": String, "description": String, "tracker_id": Int, "priority_id": Int?}}`。
- **レスポンス DTO**: `IssueDTO` / `JournalDTO` に `updatedOn`（`updated_on`, ISO8601 文字列、オプショナル）を追加。`IssuePriorityDTO { id, name, is_default }` / `TrackerDTO { id, name }` を追加（Alpha リソース同様、欠落フィールドはオプショナル化）。
- **シリアライズ**: JSON（`Content-Type: application/json` はボディ付きリクエストのみ）。
- **互換性**: `updated_on` 欠落サーバーでは `updatedOn = nil` とし競合チェックをスキップ（前方互換）。

## エラーハンドリング (Error Handling)

### エラー戦略

既存戦略（全エラーを `AppError` へ正規化し View で種別分岐）を踏襲し、書き込み固有の 2 点を追加する。

1. `AppError` に `case unsupported(String)` を追加（サーバー機能非対応。要件 3.5）。
2. 書き込み失敗時はドラフトを保持したまま `SaveState.failed(AppError)` へ遷移し、エラーメッセージ + 再試行ボタンを編集 UI 内にインライン表示する（既存の `LoadState.error` と対をなす書き込み側の表現）。

### エラーカテゴリと対応

- **401/403（`unauthorized`）**: 「権限がないか API キーが無効です」+ 入力保持（要件 1.4, 3.4）。コメント編集では他ユーザーのコメント編集権限不足が典型。
- **404/405/406 on `PUT /journals`（`unsupported`）**: 「このサーバーはコメント編集に対応していない可能性があります（Redmine 5.0 以降が必要）」（要件 3.5）。
- **422（`validation`）**: サーバーの `errors` 配列を結合したメッセージを表示（例: トラッカー必須違反）。入力保持 + 修正して再試行（要件 1.4, 4.7）。
- **ネットワーク/5xx（`network` / `server`）**: 「保存できませんでした」+ 再試行ボタン。ドラフト保持（要件 1.4, 2.4, 4.7）。
- **クライアント側検証**: 空コメント（2.3）・題名未入力（4.4）は送信前に `validationMessage` で提示し、リクエストを発行しない（Fail Fast）。
- **競合（5.4）**: エラーではなく `ConflictPrompt` による確認フローで扱う（システムフロー参照）。

### モニタリング

既存の `os.Logger` カテゴリ（network）を踏襲。書き込みリクエストはメソッド・パス・ステータスのみ記録し、**ボディ（ドラフト本文・API キー）はログに出力しない**。

## テスト戦略 (Testing Strategy)

### ユニットテスト (Unit Tests)

- `RedmineAPIClient`: PUT/POST のリクエストボディ JSON 構造と `Content-Type` / `X-Redmine-API-Key` ヘッダー（`MockURLProtocol` でキャプチャ）、204/201 レスポンスのハンドリング、422 の `errors` 抽出、`updateJournal` の 404/405/406 → `unsupported` 再マップ（他エンドポイントは `notFound` のまま）。
- `DefaultRedmineService`: 書き込み成功 → `issue/{id}` 失効 + 再取得 + キャッシュ格納の事後条件、`createIssue` 成功 → `issues?` プレフィックス失効、書き込み失敗 → キャッシュ無変更。
- `InMemoryCacheStore.invalidate(serverId:identifierPrefix:)`: プレフィックス一致のみ失効・他サーバー非影響。
- 編集セッション: `saving` 中の再入拒否、失敗時のドラフト保持と再試行、空コメット検証（トリム）、競合検知（`updatedOn` 差異 → `conflictPrompt`、nil → スキップ、`confirmOverwrite` → PUT 続行）。
- `IssueComposerViewModel`: 題名必須検証、既定優先度の初期選択、成功時 `onCreated` 通知。
- `RedmineMapper`: `updated_on` / 優先度 / トラッカーの変換（欠落フィールド耐性）。

### 統合テスト (Integration Tests)

- コメント追加 E2E（`MockURLProtocol`）: 送信 → PUT → 204 → 再取得 → タブの `detailState` とレンダリング済みコメントが更新される（要件 2.2, 5.3）。
- 新規作成フロー: `AppCoordinator` 調停で POST 201 → シートクローズ → 詳細タブオープン → ツリー一覧再取得（要件 4.5, 4.6）。
- 破棄確認ゲート: dirty タブの `requestCloseTab` / `selectServer` が `pendingDiscard` を発行し、確認後にのみ実行される（要件 5.1）。
- 旧サーバー互換: `PUT /journals` の 404 応答が `unsupported` として UI 文言に到達する（要件 3.5）。

### UI テスト (UI Tests)

- 説明の編集開始 → 保存 → 更新後の本文がレンダリングされる（要件 1.1, 1.2）。
- 保存中の保存ボタン無効化とインジケータ表示（要件 1.5）。
- 未保存編集があるタブを閉じる操作で確認ダイアログが表示される（要件 5.1）。

## セキュリティ考慮事項 (Security Considerations)

- 認証は既存の `X-Redmine-API-Key` ヘッダー注入を再利用し、書き込みリクエストでもクエリ文字列への露出を禁止する（要件 5.2、既存不変条件の延長）。
- 権限判定はサーバーに委ねる（403 を `unauthorized` として表示）。クライアント側での権限キャッシュ・推測は行わない（誤許可の防止）。
- ドラフト本文（業務情報を含みうる）はメモリのみに保持し、ログ・ディスク・キャッシュへ書き出さない。

## パフォーマンスとスケーラビリティ (Performance & Scalability)

- 書き込みは 1 操作あたり最大 3 リクエスト（競合チェック GET + PUT + 再取得 GET）。いずれも `async/await` で非同期実行し UI をブロックしない（要件 5.5）。コメント追加は競合チェックを省くため最大 2 リクエスト。
- 作成フォームのメタデータは TTL キャッシュにより同一プロジェクトでの再表示時に即時表示する。
- 一覧キャッシュのプレフィックス失効により、作成後もツリー・Wiki・フィルタメタデータのキャッシュは温存される（全失効を回避）。
