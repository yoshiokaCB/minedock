# Technical Design Document — ai-input-assist

## Overview

**Purpose**: 本機能は minedock に AWS Bedrock（Converse API）を利用した AI 入力支援（フェーズ1）を提供する。チケットの起票・コメント記入・内容把握にかかる時間を、(1) テキスト校正/書き換え、(2) チケット要約、(3) 更新差分要約、(4) チケット作成支援の 4 機能で短縮する。

**Users**: 複数の Redmine サーバーを日常的に参照する開発者・PM が、チケット編集・閲覧のワークフローの中で AI 支援をオンデマンドに利用する。

**Impact**: 既存の編集セッションパターン・破棄確認ゲート・Keychain 資格情報管理・DesignTokens UI を維持したまま、`MinedockKit` に再利用可能な AI 基盤レイヤ（`Core/AI`）と 2 つのフィーチャーモジュール（`AIAssist` / `AISettings`）を追加する。AI 機能は既定 OFF（オプトイン）で、OFF の間は外部送信経路が存在しない。

### Goals
- Bedrock Converse API によるストリーミングテキスト生成の再利用可能な基盤（クライアント層・プロンプト管理・設定管理）を確立し、フェーズ2-3 が `AITaskKind` の追加のみで拡張できるようにする
- AI 提案は必ずユーザー確認を経て適用し、既存の未保存変更破棄ゲートと完全に整合させる
- AI 設定（ON/OFF・認証情報・モデル ID・リージョン）をアプリ全体共通で安全に管理する（秘密情報は Keychain のみ）
- 成功基準: 要件 1〜9 の全受け入れ基準が設計要素にマップされ、AI OFF 時に AWS への送信コードパスが到達不能であること

### Non-Goals
- フェーズ2/3 の機能（自然言語検索・関連/重複チケット・プロジェクトサマリー・次アクション提案・レポート・停滞検出・一括操作）
- 接続サーバーごとの AI 設定切り替え（設定は常にアプリ全体共通）
- AWS プロファイル（`~/.aws`）による認証（App Sandbox 制約のため。静的アクセスキー方式のみ）
- トラッカー・優先度などの属性推薦（要件 7.6 は任意要件。`AITaskKind` 拡張で将来対応可能な構造のみ確保）
- AI リクエストの自動リトライ・会話（マルチターン）対応・応答キャッシュ

## Boundary Commitments

### This Spec Owns
- `MinedockKit/Core/AI/` 一式: Bedrock クライアント抽象・AI 設定モデル/Store・認証情報 Store・プロンプトカタログ・`AIService`・`AIError`
- AI 設定 UI（`Features/AISettings/`）と AI 支援 UI（`Features/AIAssist/`：提案レビュー・要約パネル・下書き支援）
- チケットの「前回閲覧時点」データ（`IssueViewHistoryStore`）の所有と永続化
- 外部送信の透明性に関する UI 契約（初回同意・送信表示・明示コンテンツのみ送信）

### Out of Boundary
- Redmine API 通信・キャッシュ・編集保存ロジック（既存 `RedmineService` / `CacheStore` の変更は行わない。AI はチケットデータを一切書き換えない）
- 既存の破棄確認ゲート機構そのもの（`AppCoordinator` / `WindowDiscardGate` の仕組みは変更せず、既存の集約フラグ規約に乗るのみ）
- AWS 側のモデルアクセス許可・IAM 設定（ユーザーの AWS 環境の責務。疎通確認で検知して案内するに留める)

### Allowed Dependencies
- 依存方向: `Core/AI（Types → Store → Client → Service）` → `Features/AIAssist・AISettings（Session/ViewModel → View）` → `App（配線）`。逆方向・層飛ばしの import は禁止
- `Core/AI` は `AWSBedrockRuntime` / `AWSSDKIdentity`（SPM）、`Core/Common`（`Log` 等）、`Core/Models`（`ServerID` 等の値型）にのみ依存してよい。**`RedmineService` に依存してはならない**（送信コンテンツは呼び出し側が明示的に渡す — 要件 8.3 の構造的担保）
- Feature 層は既存の `Core/DesignSystem` を使用する（スタイル値のハードコード禁止）

### Revalidation Triggers
- `AITask` / `AIService.stream` の契約形状変更（フェーズ2-3 の前提）
- `AIConfiguration` のスキーマ変更（設定 JSON の後方互換）
- `AICredentialStore` の Keychain キー設計変更（既存ユーザーの認証情報移行が必要になる）
- ホスト編集セッションの dirty 集約規約（`*HasPendingChanges` フラグ）の変更

## Architecture

### Existing Architecture Analysis
- **Service パターン**: `RedmineService` は protocol + actor 実装で `Result<Domain, AppError>` を返す。AI 層も protocol + actor + `Result`/`AsyncThrowingStream` で同型に揃える
- **編集セッションパターン**: 編集単位ごとの `ObservableObject`（`draft` / `SaveState` / `hasUnsavedChanges`）。外部コンポーネントの未確定変更は `expandedEditorHasUnappliedChanges: Bool` で集約する規約が確立済み。AI 提案の未確定状態も同型フラグ（`aiProposalHasPendingChanges`）で集約する
- **破棄ゲート**: `AppCoordinator.hasAnyUnsavedChanges` → `PendingDiscard` → `WindowDiscardGate`。セッションのフラグに乗れば追加変更は不要（ゲート判定は既存の調停メソッド 1 箇所のまま）
- **永続化**: 非秘密メタデータは app-support 配下 JSON（`FileServerStore` 型）、秘密情報は Keychain（`SystemKeychainService` 型）に分離
- **制約**: `AppCoordinator` はウィンドウごとに生成されるため、アプリ全体共通の AI 設定はコーディネータ外のプロセス共有オブジェクトが必要（`AIEnvironment`）

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    subgraph App
        SettingsScene[Settings scene]
        RootV[RootView と AppShellView]
        Coordinator[AppCoordinator]
    end
    subgraph Features
        AISettingsUI[AISettingsView と ViewModel]
        ProposalUI[AIProposalReviewSheet]
        SummaryUI[AISummaryPanel]
        DraftUI[IssueComposer AI 支援欄]
        Sessions[AIProposalSession ほか各 Session]
        HostViews[既存 編集View と IssueDetailView]
    end
    subgraph CoreAI[Core AI]
        Env[AIEnvironment]
        Controller[AISettingsController]
        Service[DefaultAIService actor]
        Prompt[AIPromptCatalog]
        Client[BedrockStreamingClient]
        ConfStore[AIConfigurationStore]
        CredStore[AICredentialStore]
    end
    subgraph External
        Bedrock[AWS Bedrock Converse API]
        Keychain[macOS Keychain]
        AppSupport[app-support JSON]
    end
    HistStore[IssueViewHistoryStore]

    SettingsScene --> AISettingsUI
    RootV --> Coordinator
    HostViews --> Sessions
    ProposalUI --> Sessions
    SummaryUI --> Sessions
    DraftUI --> Sessions
    AISettingsUI --> Controller
    Sessions --> Service
    Sessions --> Prompt
    Controller --> ConfStore
    Controller --> CredStore
    Controller --> Service
    Service --> ConfStore
    Service --> CredStore
    Service --> Client
    Client --> Bedrock
    CredStore --> Keychain
    ConfStore --> AppSupport
    Coordinator --> HistStore
    Env --> Controller
    Env --> Service
```

**Architecture Integration**:
- 選定パターン: 既存と同型のレイヤードアーキテクチャ（Types → Store → Client → Service → Session/VM → View）。Bedrock アクセスは `BedrockStreamingClient` プロトコルの背後に隔離（ports & adapters）
- ドメイン境界: `Core/AI` は「テキスト生成の実行」のみを所有し、送信コンテンツの選択と適用判断は Feature 層（各 Session）が所有する
- 新規コンポーネントの根拠: AI 設定はサーバー設定と寿命・スコープが異なるため独立した Store/Controller が必要。プロンプトは純関数カタログに分離してテスト可能にする
- Steering 準拠: SPM 優先・async/await・protocol による外部依存抽象化・DesignTokens 使用・フィーチャーファースト配置

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| AI クライアント | aws-sdk-swift `AWSBedrockRuntime`（1.x 系、現行 1.7 系） | Converse / ConverseStream 呼び出し、SigV4 署名、イベントストリームデコード | 新規 SPM 依存。`project.yml` の `packages:` に追加 |
| 認証注入 | aws-sdk-swift `AWSSDKIdentity`（同上） | `StaticAWSCredentialIdentityResolver` による静的認証情報注入 | Keychain 復元値をそのまま渡す |
| 秘密情報保存 | macOS Keychain（Security.framework） | `BedrockCredential` の保存 | 既存 `SystemKeychainService` と同方式・別 service キー |
| 設定永続化 | app-support 配下 JSON | `AIConfiguration`（非秘密）と閲覧履歴の保存 | `FileServerStore` と同型 |
| UI | SwiftUI + `Core/DesignSystem` | 設定画面・提案レビュー・要約パネル | 新規 `Settings` scene を `minedock` に追加 |
| 並行処理 | Swift Concurrency（actor / AsyncThrowingStream / Task cancellation） | ストリーミング配送と中断 | 既存標準に準拠 |

選定の背景・比較は `research.md` を参照（結論は本書に記載済み）。

## File Structure Plan

### Directory Structure
```
MinedockKit/
├── Core/AI/                              # 再利用可能な AI 基盤（フェーズ2-3 共通）
│   ├── AIConfiguration.swift             # 設定モデル（isEnabled/modelId/region/同意フラグ）
│   ├── AIConfigurationStore.swift        # protocol + File/InMemory 実装（非秘密 JSON）
│   ├── BedrockCredential.swift           # 認証情報値型（ログマスク付き）
│   ├── AICredentialStore.swift           # protocol + Keychain/InMemory 実装
│   ├── AIError.swift                     # AI 専用エラー列挙 + AIErrorText
│   ├── AITask.swift                      # AITaskKind / AITask / AIResponsePhase
│   ├── AIPromptCatalog.swift             # タスク別プロンプト構築（純関数）+ AIInputBudget
│   ├── BedrockStreamingClient.swift      # protocol + BedrockConnection
│   ├── DefaultBedrockStreamingClient.swift  # AWSBedrockRuntime ラッパー（SDK 型を隔離）
│   ├── AIService.swift                   # protocol + DefaultAIService（actor、ガード/中断管理）
│   ├── AISettingsController.swift        # @MainActor 設定状態の単一情報源
│   ├── AIEnvironment.swift               # プロセス共有コンポジションルート
│   └── IssueDraftProposalParser.swift    # 下書き出力のパース（純関数）
├── Core/Persistence/
│   └── IssueViewHistoryStore.swift       # 前回閲覧時点の永続化（protocol + File/InMemory）
├── Features/AIAssist/
│   ├── AIProposalSession.swift           # 校正/書換の提案ライフサイクル
│   ├── AIProposalReviewSheet.swift       # 原文/提案の見比べ + 適用/破棄 UI
│   ├── IssueSummarySession.swift         # チケット要約/差分要約の実行状態
│   ├── AISummaryPanel.swift              # 要約表示カード（範囲指定 UI 含む）
│   ├── IssueDraftAssistSession.swift     # 下書き生成の実行状態 + パース
│   └── AIAssistControls.swift            # AI アクションボタン/メニュー共通部品（送信表示付き）
└── Features/AISettings/
    ├── AISettingsViewModel.swift         # 設定フォーム状態・疎通確認・同意フロー
    └── AISettingsView.swift              # 設定画面（Settings scene のコンテンツ）
```

### Modified Files
- `project.yml` — `packages:` に aws-sdk-swift を追加し、`MinedockKit` の依存に `AWSBedrockRuntime` / `AWSSDKIdentity` プロダクトを追加
- `minedock/minedockApp.swift` — `Settings { AppSettingsView() }` scene を追加（`AppSettingsView` は `MinedockKit` が public 公開）
- `MinedockKit/RootView.swift` — `AIEnvironment.shared` の `AISettingsController` を `environmentObject` で配布
- `MinedockKit/App/AppCoordinator.swift` — `aiService` / `issueViewHistoryStore` を保持し `IssueViewModel` / `IssueComposerViewModel` 生成時に注入
- `MinedockKit/Features/IssueViewer/IssueViewModel.swift` — タブごとの `IssueSummarySession` 保持、詳細ロード成功時の閲覧履歴記録（直前値をタブへ退避してから更新）
- `MinedockKit/Features/IssueViewer/IssueDetailView.swift` — `AISummaryPanel` と要約アクションの追加（AI ON 時のみ表示）
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditorView.swift` / `CommentEditView.swift` / `CommentComposeView.swift` — AI アクションと `AIProposalReviewSheet` の取り付け
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditSession.swift` / `CommentEditSession.swift` / `CommentComposeSession.swift` — `aiProposalHasPendingChanges: Bool` を追加し `hasUnsavedChanges` に集約
- `MinedockKit/Features/IssueComposer/IssueComposerView.swift` / `IssueComposerViewModel.swift` — AI 下書き支援欄の追加、`aiDraftHasPendingChanges` の集約

## System Flows

### 校正/書き換え: 提案の生成と適用（要件 3, 4, 9）

```mermaid
sequenceDiagram
    participant U as User
    participant V as 編集View
    participant P as AIProposalSession
    participant S as DefaultAIService
    participant B as BedrockStreamingClient
    participant AWS as Bedrock

    U->>V: AI アクション選択（校正 / 文体 / 言い換え）
    V->>P: start()
    P->>P: 空テキストガード（3.6）
    P->>S: stream(AITask)
    S->>S: isEnabled と認証情報ガード（1.6）
    S->>B: streamText(task, connection)
    B->>AWS: ConverseStream
    loop 逐次イベント
        AWS-->>B: contentBlockDelta
        B-->>P: テキスト断片
        P-->>V: phase streaming 更新（9.1）
    end
    B-->>P: 完了
    P-->>V: phase ready（原文と提案の見比べ表示 4.2）
    alt 適用
        U->>P: apply()
        P->>V: onApply で draft 置換（未保存変更化 4.3）
    else 破棄
        U->>P: discard()（draft 不変 4.4）
    else 中断
        U->>P: cancel()（draft 不変 9.3）
    end
```

- ストリーミング中・提案未確定の間は `aiProposalHasPendingChanges = true` がホストセッションへ集約され、既存破棄ゲートが自動的に作動する（4.5, 4.6）
- 失敗時は `phase = failed(AIError)` を保持するのみで、`draft` とチケットデータには一切触れない（9.7）

### AI 有効化: 同意と資格情報ゲート（要件 1, 2, 8）

```mermaid
flowchart TD
    Toggle[ユーザーがトグルを ON] --> HasCred{認証情報あり?}
    HasCred -- No --> Reject[ON を拒否し設定を案内 1.4]
    HasCred -- Yes --> Consented{初回同意済み?}
    Consented -- No --> Dialog[外部送信の説明と同意 8.1]
    Dialog -- 同意 --> Enable[isEnabled true 保存]
    Dialog -- 拒否 --> Stay[OFF のまま]
    Consented -- Yes --> Enable
    TurnOff[ユーザーがトグルを OFF] --> Cancel[AIService.cancelAll 1.7]
    Cancel --> Disable[isEnabled false 保存]
    DeleteCred[認証情報を削除 2.7] --> Cancel
```

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1, 1.2, 1.3 | 全体共通トグル・既定 OFF | AISettingsController, AIConfigurationStore, AISettingsView | `setEnabled(_:)`, `AIConfiguration.default` | 有効化フロー |
| 1.4 | 認証情報なしで ON 拒否 | AISettingsController | `setEnabled` → `.credentialRequired` | 有効化フロー |
| 1.5 | OFF 時の AI UI 非表示 | AIAssistControls, 各ホスト View | `AISettingsController.isEnabled` 監視 | — |
| 1.6, 8.4 | OFF 時は送信ゼロ | DefaultAIService | `stream` 冒頭ガード → `.disabled` | 校正シーケンス |
| 1.7 | OFF 切替で進行中を中断 | AISettingsController → DefaultAIService | `cancelAll()` | 有効化フロー |
| 2.1, 2.2, 2.3 | 認証情報の登録/Keychain/非表示 | AICredentialStore, AISettingsViewModel/View | `store/credential/delete`, SecureField + 設定済み表示 | — |
| 2.4, 2.5 | モデル/リージョンの全体共通設定 | AISettingsController, AIConfigurationStore | `update(modelId:region:)` | — |
| 2.6 | 疎通確認と結果表示 | DefaultAIService, BedrockStreamingClient | `verifyConnection(_:)`（最小 Converse） | — |
| 2.7 | 認証情報削除で自動 OFF | AISettingsController | `deleteCredential()` | 有効化フロー |
| 3.1–3.5 | 校正/文体調整/言い換え・原文言語追従 | AIProposalSession, AIPromptCatalog, 編集 View 群 | `proofread/rewrite(style:)/paraphrase` タスク構築 + `stream` | 校正シーケンス |
| 3.6 | 空テキストで送信しない | AIProposalSession | `start()` の入力ガード | 校正シーケンス |
| 4.1–4.4 | 提案の確認・見比べ・適用/破棄 | AIProposalSession, AIProposalReviewSheet | `apply()/discard()/onApply` | 校正シーケンス |
| 4.5, 4.6 | 破棄ゲートとの整合 | ホスト編集 Session, AppCoordinator（既存） | `aiProposalHasPendingChanges` 集約 | 校正シーケンス |
| 5.1–5.4 | チケット要約（別領域表示・非破壊・言語追従） | IssueSummarySession, AISummaryPanel, AIPromptCatalog | `run(.fullSummary)` | 校正シーケンス（同型） |
| 5.5 | 要約対象なしで送信しない | IssueSummarySession | `run` の入力ガード | — |
| 6.1–6.3 | 差分要約と範囲指定 | IssueSummarySession, AISummaryPanel | `run(.updates(range:))`, `UpdateRange` | — |
| 6.4 | 対象更新なしで送信しない | IssueSummarySession | `run` の範囲ガード | — |
| 6.5 | 前回閲覧時点の記録と既定起点 | IssueViewHistoryStore, IssueViewModel | `markViewed/lastViewedAt` | — |
| 7.1–7.5 | 下書き生成・確認後適用・空入力ガード | IssueDraftAssistSession, IssueDraftProposalParser, IssueComposerView/VM | `generate()/onApply(IssueDraftProposal)` | 校正シーケンス（同型） |
| 7.6 | 属性推薦（任意） | 本フェーズ実装外（`AITaskKind` 拡張で将来対応） | — | — |
| 8.1 | 初回 ON 時の同意 | AISettingsController, AISettingsView | `recordConsent()` | 有効化フロー |
| 8.2 | 送信認知表示 | AIAssistControls, AIProposalReviewSheet, AISummaryPanel | 送信対象の注記表示 | — |
| 8.3 | 明示対象のみ送信 | AIPromptCatalog, 各 Session | `AITask` は呼び出し側の明示入力のみで構築（`Core/AI` は Redmine 層非依存） | — |
| 9.1 | ストリーミング逐次表示 | BedrockStreamingClient, 各 Session | `AsyncThrowingStream<String, Error>` | 校正シーケンス |
| 9.2, 9.3 | 進行表示と中断（テキスト不変） | 各 Session, 各 AI UI | `AIResponsePhase.streaming` + `cancel()` | 校正シーケンス |
| 9.4–9.6 | 認証失敗/レート制限/タイムアウトの区別表示・再試行 | AIError, AIErrorText, 各 AI UI | エラーマッピング表 + 再試行ボタン | — |
| 9.7 | 失敗時にデータ不変 | 各 Session | `failed` 保持のみ・書込 API 非依存 | 校正シーケンス |
| 9.8 | 既存操作を非ブロック | 各 Session（非同期 Task）, DefaultAIService（actor） | 非同期実行・MainActor 非占有 | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| AIConfiguration / BedrockCredential | Core/AI Types | 設定・認証情報の値型 | 1.3, 2.5 | なし | State |
| AIConfigurationStore | Core/AI Store | 非秘密設定の永続化 | 1.2, 2.4, 2.5 | app-support JSON (P1) | Service |
| AICredentialStore | Core/AI Store | 認証情報の Keychain 保存 | 2.1–2.3, 2.5 | Keychain (P0) | Service |
| BedrockStreamingClient | Core/AI Client | Converse ストリーミングの抽象 | 2.6, 9.1 | AWSBedrockRuntime (P0) | Service |
| AIPromptCatalog | Core/AI | タスク別プロンプト構築（純関数） | 3.2–3.5, 5.2, 5.4, 6.2, 7.2, 8.3 | なし | Service |
| DefaultAIService | Core/AI Service | ガード・実行・中断管理の唯一の実行口 | 1.6, 1.7, 2.6, 8.4, 9.1, 9.8 | 各 Store (P0), Client (P0) | Service |
| AISettingsController | Core/AI | 設定状態の単一情報源（MainActor） | 1.1–1.4, 1.7, 2.4–2.7, 8.1 | Store 群 (P0), AIService (P1) | Service, State |
| AIEnvironment | Core/AI | プロセス共有コンポジションルート | 1.2 | 上記全て (P0) | State |
| AIProposalSession | Features/AIAssist | 校正/書換提案のライフサイクル | 3.1–3.6, 4.1–4.5, 9.2, 9.3, 9.7 | AIService (P0) | Service, State |
| AIProposalReviewSheet | Features/AIAssist UI | 原文/提案の見比べ・適用/破棄 | 4.2, 8.2, 9.1, 9.2 | AIProposalSession (P0) | — |
| IssueSummarySession + AISummaryPanel | Features/AIAssist | 要約/差分要約の実行と表示 | 5.1–5.5, 6.1–6.4, 9.1–9.3 | AIService (P0), IssueViewHistoryStore (P1) | Service, State |
| IssueDraftAssistSession | Features/AIAssist | 下書き生成と適用 | 7.1–7.5 | AIService (P0), Parser (P1) | Service, State |
| AISettingsViewModel / AISettingsView | Features/AISettings | 設定フォーム・疎通確認・同意 | 1.1, 1.4, 2.1–2.6, 8.1 | AISettingsController (P0) | State |
| IssueViewHistoryStore | Core/Persistence | 前回閲覧時点の記録 | 6.5 | app-support JSON (P1) | Service |

### Core/AI — 基盤レイヤ

#### AIConfiguration / BedrockCredential（Types）

| Field | Detail |
|-------|--------|
| Intent | AI 設定と AWS 認証情報の値型。秘密/非秘密の分離境界を型で表す |
| Requirements | 1.3, 2.1, 2.5 |

**Responsibilities & Constraints**
- `AIConfiguration` は非秘密のみ（Codable、JSON 永続化対象）。`BedrockCredential` は秘密のみ（Keychain 永続化対象、設定 JSON へ書いてはならない）
- `BedrockCredential` はログへの平文出力を防ぐためマスク済み `description` を実装する

**Contracts**: State [x]

```swift
/// AI 機能のアプリ全体共通設定（非秘密）。既定は OFF（要件 1.3）。
struct AIConfiguration: Codable, Equatable {
    var isEnabled: Bool
    var modelId: String
    var region: String
    /// 初回 ON 時の外部送信同意（要件 8.1）。
    var hasConsentedToExternalTransfer: Bool

    static let `default` = AIConfiguration(
        isEnabled: false, modelId: "", region: "ap-northeast-1",
        hasConsentedToExternalTransfer: false
    )
}

/// AWS Bedrock 静的認証情報（秘密）。Keychain のみに保存する。
struct BedrockCredential: Equatable, Codable, CustomStringConvertible {
    var accessKeyId: String
    var secretAccessKey: String
    var sessionToken: String?
    var description: String { "BedrockCredential(accessKeyId: ***)" }
}

/// 1 リクエスト分の接続情報（Service が Store から組み立てる）。
struct BedrockConnection: Equatable {
    let credential: BedrockCredential
    let region: String
    let modelId: String
}
```

#### AIConfigurationStore / AICredentialStore（Store）

| Field | Detail |
|-------|--------|
| Intent | 非秘密設定の JSON 永続化と、認証情報の Keychain 永続化 |
| Requirements | 1.2, 2.2, 2.3, 2.5 |

**Responsibilities & Constraints**
- `FileAIConfigurationStore`: app-support 配下 `ai-settings.json`（`FileServerStore` と同型: シリアルキュー + atomic write）。読み込み失敗時は `.default` へフォールバックし起動を妨げない
- `KeychainAICredentialStore`: `kSecClassGenericPassword`、`service = bundleId + ".ai"`、`account = "aws-bedrock"` の単一レコードに JSON で upsert。既存 `SystemKeychainService` と同じアクセシビリティ（AfterFirstUnlock）
- 両者とも `InMemory*` 実装をテスト・UITest 用に提供する

**Dependencies**
- External: Security.framework — Keychain（P0）/ FileManager — app-support（P1）

**Contracts**: Service [x]

```swift
protocol AIConfigurationStore {
    func load() -> AIConfiguration
    func save(_ configuration: AIConfiguration) throws
}

protocol AICredentialStore {
    /// upsert（既存があれば更新）。
    func store(_ credential: BedrockCredential) throws
    /// 未保存なら nil。
    func credential() throws -> BedrockCredential?
    /// 未保存でもエラーにしない（冪等）。
    func delete() throws
}
```
- Preconditions: なし（起動時から利用可能）
- Postconditions: `save`/`store` 成功後の `load`/`credential` は保存値を返す
- Invariants: 設定 JSON に秘密情報を含まない

#### AIError（Types）

| Field | Detail |
|-------|--------|
| Intent | AI 経路専用の正規化エラー。既存 `AppError` + `EditingErrorText` 方針の相似形 |
| Requirements | 9.4, 9.5, 9.6 |

**Contracts**: State [x]

```swift
/// AI リクエストの正規化エラー（discriminated union）。
enum AIError: Error, Equatable {
    /// AI 機能が OFF（送信前ガード）。
    case disabled
    /// 認証情報またはモデル ID が未設定。
    case notConfigured
    /// AWS 認証失敗（AccessDenied / UnrecognizedClient 等）。
    case authenticationFailed
    /// スロットリング（ThrottlingException）。
    case rateLimited
    /// タイムアウト（ModelTimeout / URLError.timedOut）。
    case timeout
    /// 接続不可などのネットワーク失敗。
    case network(String)
    /// モデル ID・リージョン不整合などのリクエスト不正（Validation / ResourceNotFound）。
    case invalidRequest(String)
    /// Bedrock 側の一時障害（ServiceUnavailable / InternalServer）。
    case server(String)
    /// ユーザー中断。
    case cancelled
    case unknown(String)
}

/// ユーザー向けメッセージ変換（EditingErrorText と同型）。
enum AIErrorText {
    static func message(for error: AIError) -> String
    /// 再試行が有効なエラーか（timeout / rateLimited / network / server）。
    static func isRetryable(_ error: AIError) -> Bool
}
```

#### AITask / AIResponsePhase（Types）

| Field | Detail |
|-------|--------|
| Intent | フェーズ1〜3 共通の「1 回のテキスト生成タスク」契約。一般化の中心 |
| Requirements | 3.2–3.4, 5.2, 6.2, 7.2, 8.3 |

**Responsibilities & Constraints**
- `AITask` は呼び出し側が明示的に渡したコンテンツのみから構築される（要件 8.3 の構造的担保）。フェーズ2-3 は `AITaskKind` の case 追加で拡張する
- `AIResponsePhase` は全セッション共通のストリーミング状態機械

**Contracts**: State [x]

```swift
enum RewriteStyle: String, CaseIterable, Equatable {
    case polite    // 丁寧
    case concise   // 簡潔
}

/// AI タスク種別。フェーズ2-3 で case を追加して拡張する。
enum AITaskKind: Equatable {
    case proofread                     // 誤字脱字修正（3.2）
    case rewrite(style: RewriteStyle)  // 文体調整（3.3）
    case paraphrase                    // 言い換え（3.4）
    case issueSummary                  // チケット要約（5.2）
    case updateSummary                 // 更新差分要約（6.2）
    case issueDraft                    // 作成支援（7.2）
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
```

#### AIPromptCatalog

| Field | Detail |
|-------|--------|
| Intent | タスク別プロンプトテンプレートの一元管理（純関数・バージョン管理可能） |
| Requirements | 3.2–3.5, 5.2, 5.4, 6.2, 7.2, 8.3 |

**Responsibilities & Constraints**
- 全テンプレートに「原文の主たる言語に追従して出力する」指示を含める（3.5, 5.4）
- `issueDraft` は「1 行目 `件名: ...` / 区切り `---` / 以降説明文（背景・やること・完了条件の構成）」の出力フォーマットを指示する
- `AIInputBudget` が入力文字数上限（既定 40,000 文字）を管理し、要約系入力は古いジャーナルから切り詰めて省略をプロンプトに明示する

**Contracts**: Service [x]

```swift
enum AIPromptCatalog {
    static func proofread(text: String) -> AITask
    static func rewrite(text: String, style: RewriteStyle) -> AITask
    static func paraphrase(text: String) -> AITask
    static func issueSummary(_ input: IssueSummaryInput) -> AITask
    static func updateSummary(_ input: UpdateSummaryInput) -> AITask
    static func issueDraft(brief: String) -> AITask
}

/// 要約入力（呼び出し側が Issue から明示的に抽出して渡す）。
struct IssueSummaryInput: Equatable {
    let subject: String
    let description: String
    let journals: [JournalExcerpt]   // 発言者名・日時・本文のみ
}

struct UpdateSummaryInput: Equatable {
    let subject: String
    let journals: [JournalExcerpt]   // 対象範囲に絞り済み
}

struct JournalExcerpt: Equatable {
    let authorName: String?
    let createdOn: Date?
    let notes: String
}
```
- Invariants: 入力は引数のみ（グローバル状態・Redmine 層へのアクセス禁止）。同一入力に対し決定的な `AITask` を返す

#### BedrockStreamingClient / DefaultBedrockStreamingClient

| Field | Detail |
|-------|--------|
| Intent | Bedrock Converse API アクセスの抽象化。SDK 型を本コンポーネント内に隔離 |
| Requirements | 2.6, 9.1 |

**Responsibilities & Constraints**
- `DefaultBedrockStreamingClient` はリクエストごとに `BedrockRuntimeClientConfiguration(region:)` + `StaticAWSCredentialIdentityResolver` で SDK クライアントを組み立てる（設定変更が即時反映され、状態を持たない）
- `ConverseStream` の `.contentblockdelta(.text)` イベントをテキスト断片として転送し、SDK のエラーを `AIError` へマッピングして throw する
- `verify(connection:)` は `maxTokens: 1` の最小 Converse リクエストで認証・リージョン・モデル・実行権限を同時検証する

**Dependencies**
- External: `AWSBedrockRuntime` / `AWSSDKIdentity`（P0）— SigV4・イベントストリームデコードを委譲（詳細は research.md）

**Contracts**: Service [x]

```swift
protocol BedrockStreamingClient: Sendable {
    /// タスクをストリーミング実行する。テキスト断片を逐次 yield し、
    /// 失敗は AIError を throw、Task キャンセルで受信を停止する。
    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AsyncThrowingStream<String, Error>

    /// 疎通確認（最小 Converse）。成功なら return、失敗は AIError を throw。
    func verify(connection: BedrockConnection) async throws
}
```
- Preconditions: `connection` の全フィールドが非空
- Postconditions: ストリーム終了は「正常完了」「AIError で終了」「キャンセルで終了」のいずれか
- Invariants: SDK 型（`BedrockRuntimeClientTypes` 等）をシグネチャに露出しない

#### DefaultAIService

| Field | Detail |
|-------|--------|
| Intent | AI 実行の唯一の入口。有効化ガード・接続組み立て・進行中リクエストの中断管理 |
| Requirements | 1.6, 1.7, 2.6, 8.4, 9.1, 9.8 |

**Responsibilities & Constraints**
- 実行前に必ず「`isEnabled` → 認証情報あり → モデル/リージョン非空」の順でガードし、不成立なら **ネットワークに触れず** `.disabled` / `.notConfigured` を返す（1.6, 8.4 の構造的担保）
- 進行中ストリームの駆動 Task をレジストリで管理し、`cancelAll()` で一括キャンセルする（1.7）。個別中断は消費側 Task のキャンセルで伝播する（9.3）
- actor 実装のため MainActor をブロックしない（9.8）

**Dependencies**
- Outbound: `AIConfigurationStore` / `AICredentialStore`（P0）— リクエスト時点の設定読取
- Outbound: `BedrockStreamingClient`（P0）

**Contracts**: Service [x]

```swift
/// ストリーミングテキスト（断片列）。
typealias AITextStream = AsyncThrowingStream<String, Error>

protocol AIService: Sendable {
    /// タスクを実行しストリームを返す。ガード不成立時は failure（送信なし）。
    func stream(_ task: AITask) async -> Result<AITextStream, AIError>
    /// 疎通確認。設定保存前の値も検証できるよう接続情報を明示的に受け取る（2.6）。
    func verifyConnection(_ connection: BedrockConnection) async -> Result<Void, AIError>
    /// 進行中の全リクエストを中断する（OFF 切替・認証情報削除時に呼ぶ）。
    func cancelAll() async
}

actor DefaultAIService: AIService {
    init(
        configurationStore: AIConfigurationStore,
        credentialStore: AICredentialStore,
        client: BedrockStreamingClient
    )
}
```
- Preconditions: なし（ガードは内部で実施）
- Postconditions: failure を返した場合、外部送信は発生していない
- Invariants: `cancelAll()` 後、既存ストリームは `AIError.cancelled` で終端する

#### AISettingsController

| Field | Detail |
|-------|--------|
| Intent | AI 設定状態の単一情報源（@MainActor ObservableObject）。全ウィンドウ・Settings scene が共有 |
| Requirements | 1.1–1.4, 1.7, 2.4–2.7, 8.1 |

**Responsibilities & Constraints**
- `@Published configuration` / `@Published hasCredential` を公開し、AI UI の表示ゲート（1.5）の観測点となる
- 有効化は「認証情報あり」かつ「同意済み」が前提。同意未取得なら `.consentRequired` を返し、View が同意ダイアログを提示してから `recordConsentAndEnable()` を呼ぶ（8.1）
- OFF 切替・認証情報削除時に `aiService.cancelAll()` を必ず呼ぶ（1.7, 2.7）

**Dependencies**
- Outbound: `AIConfigurationStore` / `AICredentialStore`（P0）、`AIService`（P1: cancelAll のみ）

**Contracts**: Service [x] / State [x]

```swift
enum AISettingsError: Error, Equatable {
    case credentialRequired   // 1.4
    case consentRequired      // 8.1
    case persistence(String)
}

@MainActor
final class AISettingsController: ObservableObject {
    @Published private(set) var configuration: AIConfiguration
    @Published private(set) var hasCredential: Bool

    var isEnabled: Bool { configuration.isEnabled }

    /// ON: credentialRequired / consentRequired を返し得る。OFF: cancelAll 後に保存。
    func setEnabled(_ enabled: Bool) -> Result<Void, AISettingsError>
    /// 同意を記録して有効化する（初回同意ダイアログの承諾時）。
    func recordConsentAndEnable() -> Result<Void, AISettingsError>
    func saveCredential(_ credential: BedrockCredential) -> Result<Void, AISettingsError>
    /// 削除成功時、有効なら自動 OFF + cancelAll（2.7）。
    func deleteCredential() -> Result<Void, AISettingsError>
    func update(modelId: String, region: String) -> Result<Void, AISettingsError>
}
```
- Invariants: `configuration.isEnabled == true` ⇒ `hasCredential == true`

#### AIEnvironment

| Field | Detail |
|-------|--------|
| Intent | AI 関連オブジェクトのプロセス共有コンポジションルート |
| Requirements | 1.2, 2.5 |

**Responsibilities & Constraints**
- `AISettingsController` / `AIService` / `IssueViewHistoryStore` を 1 度だけ組み立てて保持。複数ウィンドウ（`RootView` ごとの `AppCoordinator`）と `Settings` scene が同一インスタンスを参照する
- `MINEDOCK_UITEST_STORE_DIR` 環境変数検出時は既存 `AppCoordinator.makeDefault` と同様に InMemory/指定ディレクトリ実装へ差し替える
- `static let shared` は既定組み立て専用。テストはイニシャライザで独自構築する

**Contracts**: State [x]

```swift
@MainActor
final class AIEnvironment {
    static let shared: AIEnvironment
    let settings: AISettingsController
    let service: AIService
    let issueViewHistory: IssueViewHistoryStore

    init(
        settings: AISettingsController,
        service: AIService,
        issueViewHistory: IssueViewHistoryStore
    )
}
```

### Features/AIAssist — フィーチャー統合レイヤ

#### AIProposalSession

| Field | Detail |
|-------|--------|
| Intent | 校正/書き換え提案 1 回分のライフサイクル（生成 → 確認 → 適用/破棄/中断） |
| Requirements | 3.1–3.6, 4.1–4.5, 9.2, 9.3, 9.7 |

**Responsibilities & Constraints**
- 編集セッションパターンの相似形（@MainActor ObservableObject）。ホスト編集 View が対象テキストと `onApply` を渡して生成する
- 提案は自動確定しない（4.1）。`apply()` が `onApply(proposal)` を呼びホストの `draft` を置換 → 既存の未保存変更判定に乗る（4.3）。`discard()` / `cancel()` はホストのテキストに触れない（4.4, 9.3, 9.7）
- `hasPendingProposal`（streaming / completed 中 true）をホストセッションの `aiProposalHasPendingChanges` へ橋渡しし、破棄ゲートへ集約する（4.5）。橋渡しは `EditorPreviewContainer` の `onExpandedDirtyChanged` と同じコールバック方式
- 空テキスト（trim 後）なら送信せず `validationMessage` を提示（3.6）

**Dependencies**
- Outbound: `AIService`（P0）、`AIPromptCatalog`（P1）

**Contracts**: Service [x] / State [x]

```swift
/// 校正/書き換えのアクション種別（UI メニューと 1:1）。
enum ProposalAction: Equatable {
    case proofread
    case rewrite(RewriteStyle)
    case paraphrase
}

@MainActor
final class AIProposalSession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle
    @Published private(set) var validationMessage: String?

    let originalText: String
    let action: ProposalAction
    /// 提案が未確定の間 true（4.5 の集約対象）。
    var hasPendingProposal: Bool { /* streaming or completed */ }

    /// 適用時にホストの draft を置換するコールバック（4.3）。
    var onApply: ((String) -> Void)?
    /// hasPendingProposal の変化通知（ホストの aiProposalHasPendingChanges へ反映）。
    var onPendingChanged: ((Bool) -> Void)?

    init(originalText: String, action: ProposalAction, service: AIService)

    func start() async     // 空入力ガード → stream 消費（9.1）
    func cancel()          // 受信停止・テキスト不変（9.3）
    func apply()           // completed のみ有効（4.1, 4.3）
    func discard()         // 提案破棄・テキスト不変（4.4）
    func retry() async     // failed からの再試行（9.6）
}
```

#### AIProposalReviewSheet（UI・summary-only）

原文と提案テキストを左右（または上下）に並べて見比べ表示するシート（4.2）。ストリーミング中は提案側へ逐次追記表示し、`ProgressView` + 中断ボタンを表示（9.1, 9.2）。フッターに「この内容は AWS Bedrock に送信されます」の注記（8.2）と適用/破棄ボタン。`AIError` は `MessageRow` + `AIErrorText` で表示し、再試行可能なら再試行ボタンを出す（9.4–9.6）。DesignTokens のみ使用。

**Implementation Notes**
- Integration: `DescriptionEditorView` / `CommentEditView` / `CommentComposeView` / `IssueComposerView`（説明欄）に AI アクションメニュー（`AIAssistControls`）を追加し、選択時に `.sheet` で本シートを提示。シートはモーダルのため編集継続をブロックしない要件（9.8）はシート外のタブ閲覧等に適用（シート表示は任意時点で中断・クローズ可能）
- Validation: シートを閉じる操作は `discard()` 経由に限定し、ストリーミング中のクローズは中断として扱う
- Risks: 長文の diff 表示は行わない（見比べは全文並置。差分ハイライトは将来拡張）

#### IssueSummarySession / AISummaryPanel

| Field | Detail |
|-------|--------|
| Intent | チケット要約・更新差分要約の実行状態と表示（タブごとに 1 つ） |
| Requirements | 5.1–5.5, 6.1–6.4, 9.1–9.3 |

**Responsibilities & Constraints**
- 入力は表示中 `Issue` から明示的に抽出（説明文 + ジャーナル）。チケットデータは読み取りのみで変更しない（5.3）
- `run(.fullSummary)`: 説明文もコメントも空なら送信せず案内表示（5.5）
- `run(.updates(range:))`: 範囲内ジャーナルが 0 件なら送信せず案内表示（6.4）。既定範囲は `sinceLastViewed`（タブが保持する「前回閲覧時点」= 今回オープン直前の値）で、UI から `直近5件 / 直近10件 / すべて` に変更できる（6.3）
- 要約結果はセッション内状態のみに保持（キャッシュ・永続化しない）

**Dependencies**
- Outbound: `AIService`（P0）、`AIPromptCatalog`（P1）
- Inbound: `IssueViewModel`（タブ状態として保持・`previousViewedAt` を供給）

**Contracts**: Service [x] / State [x]

```swift
enum UpdateRange: Equatable {
    case sinceLastViewed(Date?)   // nil は履歴なし＝全件扱い
    case lastJournals(Int)
    case all
}

enum SummaryMode: Equatable {
    case fullSummary              // 5.2
    case updates(UpdateRange)     // 6.2
}

@MainActor
final class IssueSummarySession: ObservableObject {
    @Published private(set) var phase: AIResponsePhase = .idle
    @Published private(set) var validationMessage: String?
    @Published var selectedRange: UpdateRange

    init(issue: Issue, previousViewedAt: Date?, service: AIService)

    func run(_ mode: SummaryMode) async
    func cancel()
    func clear()   // パネルを閉じて結果を破棄
}
```

`AISummaryPanel`（summary-only）: `IssueDetailView` の説明文カード上部に配置する専用カード。チケット本文と視覚的に区別（アイコン + 「AI 要約」ヘッダ + 送信注記 8.2）。要約/差分要約の実行メニュー・範囲ピッカー・ストリーミング表示・中断・エラー/再試行を内包する。AI OFF 時は非表示（1.5）。

#### IssueDraftAssistSession

| Field | Detail |
|-------|--------|
| Intent | IssueComposer での下書き生成（短い記述 → 件名 + 構成された説明文） |
| Requirements | 7.1–7.5 |

**Responsibilities & Constraints**
- `brief`（短い記述）が空（trim 後）なら送信せず案内（7.5）
- ストリーミング中は生テキストをプレビュー表示し、完了時に `IssueDraftProposalParser.parse(_:)` で `IssueDraftProposal(subject:description:)` へ分解（パース失敗時は全文を説明文・件名空のフェイルソフト）
- 適用はユーザー操作でのみ実行（7.4）。`onApply` が `IssueComposerViewModel.draft` の件名・説明文を置換し、以降もユーザー編集可能（7.3）
- `hasPendingProposal` を `IssueComposerViewModel.aiDraftHasPendingChanges` へ橋渡しし、コンポーザの破棄確認（既存 `requestDismissComposer`）に集約する

**Dependencies**
- Outbound: `AIService`（P0）、`IssueDraftProposalParser`（P1）

**Contracts**: Service [x] / State [x]

```swift
struct IssueDraftProposal: Equatable {
    let subject: String
    let description: String
}

enum IssueDraftProposalParser {
    /// 「件名: … / --- / 本文」形式をパースする。逸脱時はフェイルソフト。
    static func parse(_ text: String) -> IssueDraftProposal
}

@MainActor
final class IssueDraftAssistSession: ObservableObject {
    @Published var brief: String = ""
    @Published private(set) var phase: AIResponsePhase = .idle
    @Published private(set) var validationMessage: String?

    var proposal: IssueDraftProposal? { /* completed 時に parse */ }
    var onApply: ((IssueDraftProposal) -> Void)?
    var onPendingChanged: ((Bool) -> Void)?

    init(service: AIService)
    func generate() async
    func cancel()
    func apply()
    func discard()
}
```

#### AIAssistControls（UI・summary-only）

AI アクションの共通部品: AI ON のときのみ表示される「AI 支援」メニューボタン（sparkles アイコン + 「AWS に送信」キャプション、8.2）と処理中インジケータ。各編集 View・詳細 View・コンポーザで共用し、表示ゲート（1.5）のロジックを 1 箇所に集約する。`AISettingsController` を `@EnvironmentObject` で観測。

### Features/AISettings — 設定レイヤ

#### AISettingsViewModel / AISettingsView

| Field | Detail |
|-------|--------|
| Intent | AI 設定画面（Settings scene）。トグル・認証情報・モデル/リージョン・疎通確認・同意フロー |
| Requirements | 1.1, 1.4, 2.1–2.6, 8.1 |

**Responsibilities & Constraints**
- トグル ON 操作 → `controller.setEnabled(true)` の結果分岐: `.credentialRequired` は案内メッセージ（1.4）、`.consentRequired` は同意ダイアログ（外部送信の説明 → 承諾で `recordConsentAndEnable()`、8.1）
- 認証情報フォーム: `SecureField` 入力。保存済みシークレットは再表示せず「設定済み（●●●●）」プレースホルダ + 更新/削除ボタンのみ提示（2.3）。削除時は確認ダイアログ → `deleteCredential()`（有効中なら自動 OFF の旨を表示、2.7）
- 疎通確認ボタン: フォーム上の未保存値から `BedrockConnection` を組み立て `service.verifyConnection(_:)` を実行。成功/失敗（`AIErrorText` による理由つき）を表示（2.6）
- モデル ID は自由入力、リージョンは主要 Bedrock リージョンの候補つき入力（2.4）

**Dependencies**
- Outbound: `AISettingsController`（P0）、`AIService.verifyConnection`（P1）

**Contracts**: State [x]

```swift
@MainActor
final class AISettingsViewModel: ObservableObject {
    @Published var modelIdInput: String
    @Published var regionInput: String
    @Published var accessKeyIdInput: String
    @Published var secretAccessKeyInput: String
    @Published var sessionTokenInput: String
    @Published private(set) var verifyState: LoadState<Void>   // 疎通確認の進行/結果
    @Published private(set) var feedbackMessage: String?
    @Published var isConsentDialogPresented: Bool

    init(controller: AISettingsController, service: AIService)

    func toggleEnabled(_ enabled: Bool)
    func confirmConsent()
    func saveCredential()
    func deleteCredential()
    func saveModelAndRegion()
    func verifyConnection() async
}
```

**Implementation Notes**
- Integration: `minedockApp` に `Settings { AppSettingsView() }` を追加。`AppSettingsView`（public）は `AIEnvironment.shared` から構築した `AISettingsView` を表示する（将来の設定タブ追加に備えた薄いコンテナ）
- Validation: 保存ボタンは必須項目（accessKeyId / secretAccessKey）非空時のみ活性
- Risks: `LoadState<Void>` が既存ジェネリクスで表現できない場合は専用の `VerifyState` 列挙を定義する（実装時判断）

### Core/Persistence — 閲覧履歴

#### IssueViewHistoryStore

| Field | Detail |
|-------|--------|
| Intent | チケットごとの前回閲覧時点の記録（差分要約の既定起点） |
| Requirements | 6.5 |

**Responsibilities & Constraints**
- キーは `serverId + issueId`。`FileServerStore` と同型のファイル永続化（app-support 配下 `issue-view-history.json` + シリアルキュー）
- 記録タイミング: `IssueViewModel` がチケット詳細のロードに成功した時点。**更新前に既存値をタブ状態（`previousViewedAt`）へ退避**し、同一表示中の差分要約起点が失われないようにする
- 読み込み失敗時は空として扱い、機能全体を阻害しない

**Contracts**: Service [x]

```swift
protocol IssueViewHistoryStore {
    func lastViewedAt(serverId: ServerID, issueId: Int) -> Date?
    func markViewed(serverId: ServerID, issueId: Int, at date: Date)
}
```
- Invariants: 書き込み失敗は握りつぶしてログのみ（閲覧動線を止めない）

### App 統合（Modified・summary-only）

- `AppCoordinator`: `aiService: AIService` / `issueViewHistory: IssueViewHistoryStore` を init で受け取り（`makeDefault` は `AIEnvironment.shared` から取得）、`IssueViewModel` / `IssueComposerViewModel` 生成時に注入する。破棄ゲートは既存の `hasAnyUnsavedChanges` 集約のままで変更しない（各セッションのフラグ集約で 4.5/4.6 を満たす）
- `RootView` / `AppShellView`: `AISettingsController` を `environmentObject` で View ツリーへ配布（表示ゲートの観測点）
- ホスト編集セッション（`DescriptionEditSession` / `CommentEditSession` / `CommentComposeSession` / `IssueComposerViewModel`）: `@Published var aiProposalHasPendingChanges: Bool = false` を追加し、`hasUnsavedChanges` の論理和に含める（`expandedEditorHasUnappliedChanges` と同型）

## Data Models

### Domain Model
- **AI 設定集約**（`AISettingsController` がルート）: `AIConfiguration`（非秘密）と `BedrockCredential`（秘密）を別ストレージで所有。不変条件: `isEnabled ⇒ 認証情報あり`、`isEnabled ⇒ 同意済み`
- **AI タスク**（値オブジェクト）: `AITask` は自己完結（プロンプト + パラメータ）。実行結果は永続化されない一時状態（`AIResponsePhase`）
- **閲覧履歴**: `(ServerID, issueId) → lastViewedAt` の単純マップ。チケットデータとは独立に本 spec が所有

### Physical Data Model

**app-support/MinedockKit/ai-settings.json**（`FileAIConfigurationStore`）:
```json
{
  "isEnabled": false,
  "modelId": "anthropic.claude-3-5-sonnet-20240620-v1:0",
  "region": "ap-northeast-1",
  "hasConsentedToExternalTransfer": true
}
```
- 後方互換: 未知キーは無視、欠損キーは `default` 値で補完（`decodeIfPresent`）

**Keychain**（`KeychainAICredentialStore`）: `kSecClassGenericPassword`, `service = <bundleId>.ai`, `account = "aws-bedrock"`, value = `BedrockCredential` の JSON（UTF-8）

**app-support/MinedockKit/issue-view-history.json**（`FileIssueViewHistoryStore`）:
```json
{ "entries": [ { "serverId": "…", "issueId": 123, "lastViewedAt": "2026-07-12T00:00:00Z" } ] }
```

### Data Contracts & Integration
- **Bedrock 送信ペイロード**（SDK 経由の Converse 契約）: system プロンプト + user メッセージ（明示コンテンツのみ）+ `InferenceConfiguration(maxTokens:temperature:)`。チケットの添付・メタデータ（担当者 ID 等の内部 ID）は送信しない — 送るのは件名・説明文・ジャーナル本文・発言者名・日時のみ（8.3）
- **応答**: テキスト断片のストリーム。構造化が必要な `issueDraft` のみ出力フォーマット規約（`件名:` / `---`）+ パーサで受ける

## Error Handling

### Error Strategy
AI 経路のエラーは `AIError` に正規化し、`AIErrorText` でユーザー向けメッセージへ変換して既存の `MessageRow` で表示する（既存 `AppError`/`EditingErrorText` 方針の相似形）。失敗時にユーザーの編集テキスト・チケットデータへ影響を与えないこと（9.7）は「セッションは `phase` の更新以外の副作用を持たない」構造で担保する。

### Error Categories and Responses

| 発生源（SDK 例外 / 状況） | AIError | ユーザー表示・対処 | 要件 |
|---|---|---|---|
| AI OFF 中の実行（防御的ガード） | `.disabled` | 「AI 機能が無効です」（通常 UI 非表示のため到達しない） | 1.6 |
| 認証情報/モデル未設定 | `.notConfigured` | 設定画面への案内 | 1.4 |
| AccessDenied / UnrecognizedClient / 署名不正 | `.authenticationFailed` | 「認証に失敗しました。AI 設定の認証情報を確認してください」 | 9.4 |
| ThrottlingException | `.rateLimited` | 「レート制限中です。しばらく待って再試行してください」+ 再試行 | 9.5 |
| ModelTimeout / URLError.timedOut | `.timeout` | 「タイムアウトしました」+ 再試行ボタン | 9.6 |
| ValidationException / ResourceNotFound（モデル/リージョン不整合） | `.invalidRequest` | 「モデル ID・リージョンの設定を確認してください」 | 2.6 |
| ServiceUnavailable / InternalServer | `.server` | 「Bedrock 側で一時的な障害が発生しています」+ 再試行 | 9.6 |
| 接続不可・DNS 失敗 | `.network` | ネットワーク確認の案内 + 再試行 | 9.6 |
| Task キャンセル | `.cancelled` | 表示なし（`idle` へ戻す） | 9.3 |

- ストリーミング途中の失敗: 受信済み部分テキストは破棄し `failed` を表示（部分適用は行わない — 適用は completed の提案全文のみ）
- 疎通確認（2.6）は上記分類をそのまま成功/失敗理由として表示する

### Monitoring
- 既存 `Log`（`Core/Common`）に AI カテゴリを追加し、タスク種別・所要時間・エラー分類を記録する。**プロンプト本文・認証情報はログに出力しない**

## Testing Strategy

### Unit Tests（MinedockKitTests）
1. `AIPromptCatalog`: 各タスクのプロンプト構築（言語追従指示・下書きフォーマット指示・`AIInputBudget` による切り詰めと省略明示）
2. `IssueDraftProposalParser`: 正常フォーマット / 件名欠落 / 区切りなし等のフェイルソフト分解
3. `AISettingsController`: 認証情報なし ON 拒否（1.4）、同意フロー（8.1）、削除時自動 OFF + cancelAll 呼び出し（2.7, 1.7）、`isEnabled ⇒ hasCredential` 不変条件
4. `DefaultAIService`: OFF/未設定ガードで client を呼ばないこと（1.6, 8.4）、エラーマッピング、`cancelAll()` による進行中ストリームの `.cancelled` 終端
5. `AIProposalSession` / `IssueSummarySession` / `IssueDraftAssistSession`: 空入力ガード（3.6, 5.5, 6.4, 7.5）、phase 遷移、apply/discard/cancel でのテキスト不変性（4.3, 4.4, 9.3, 9.7）、pending フラグ橋渡し（4.5）

### Integration Tests（MinedockKitTests・モック `BedrockStreamingClient`）
1. ストリーム断片の逐次配送 → `streaming(partial:)` の累積 → `completed`（9.1）
2. ストリーミング途中のキャンセル・OFF 切替による中断伝播（1.7, 9.3）
3. `FileAIConfigurationStore` / `FileIssueViewHistoryStore` の永続化ラウンドトリップと破損 JSON フォールバック
4. `InMemoryAICredentialStore` を用いた設定〜サービス実行のエンドツーエンド（保存 → ON → stream → 削除 → 自動 OFF）
5. `IssueViewModel` の閲覧履歴記録順序（退避 → 更新）と差分要約既定起点（6.5）

### UI Tests（minedockUITests・実 Bedrock には接続しない）
1. AI OFF 時に AI アクション・要約パネルが表示されないこと（1.5）
2. 設定画面: 認証情報未設定でのトグル ON 拒否メッセージ（1.4）、シークレット非表示（2.3）
3. （フェイク `BedrockStreamingClient` 注入下で）校正提案の表示 → 適用 → 未保存変更ゲート発動の一連フロー

## Security Considerations
- 秘密情報は Keychain のみに保存し、設定 JSON・ログ・UI 再表示に露出させない（2.2, 2.3）。`BedrockCredential.description` はマスク実装
- 送信コンテンツは呼び出し側が明示的に渡した対象のみ（8.3）。`Core/AI` が Redmine 層へ依存しない構造で「暗黙送信」を型レベルで防止
- 通信は AWS SDK による HTTPS + SigV4。App Sandbox（network.client）内で完結し、追加 entitlement は不要
- 初回有効化時に外部送信の同意を取得し、同意状態を永続化（8.1）。AI 実行 UI には送信先の注記を常設（8.2）

## Performance & Scalability
- **ストリーミング**: 最初のトークン表示までを体感指標とし、全タスクで `ConverseStream` を使用（9.1）。UI 更新は MainActor 上でテキスト断片単位に行い、長文でも `TextEditor`/`Text` の再描画負荷を許容範囲に保つ（必要なら断片のバッファリングを実装時に調整）
- **入力上限**: `AIInputBudget`（既定 40,000 文字）で要約系入力を制御し、コンテキスト超過エラーと過大コストを予防。切り詰め時は要約の冒頭に省略がある旨を明示
- **maxTokens 目安**: 校正/書換 = 原文長に応じ最大 4,096、要約 = 2,048、下書き = 2,048（`AIPromptCatalog` が決定。実装時にモデル特性で調整）
- **非ブロッキング**: AI 実行は actor + Task で完全非同期。編集・閲覧・保存の既存操作をブロックしない（9.8）
- SDK クライアントはリクエストごとに生成する（数リクエスト/分の利用頻度では生成コストは無視可能。設定変更の即時反映を優先）
