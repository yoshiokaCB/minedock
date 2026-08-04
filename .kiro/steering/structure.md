# Project Structure

## Organization Philosophy

機能ドメインごとにグループ化するフィーチャーファースト構成を基本とする。Xcode プロジェクト内では、役割（Model / View / ViewModel など）よりもドメイン単位でファイルをまとめることで、機能ごとの変更が局所化されるようにする。

## Target Topology

テスト容易性のため **2 ターゲット構成**を採用する。アプリ本体を起動・署名せずに大半のロジック・View を単体テストできるよう、コードは原則フレームワーク側に置く。

- **`MinedockKit`（framework）**: ドメインモデル・Service・ViewModel・SwiftUI View など実装の大半を保持。`@testable import MinedockKit` で単体テスト対象になる。型は原則 `internal`、アプリが直接呼ぶ最上位のみ `public`（例: `RootView`、`ShellCommands`）。
- **`minedock`（application）**: 薄い `@main` アプリシェル。`MinedockKit` を import し `RootView()` を表示するのみ。エントリーポイントと entitlements（App Sandbox / network.client / user-selected files）を持つ。
- **`MinedockKitTests`（unit-test）**: `MinedockKit` にリンクしアプリをホストしない高速な単体・統合テスト。
- **`minedockUITests`（ui-testing）**: `minedock` アプリを起動する XCUITest（実行には GUI セッションが必要）。

### プロジェクト生成（xcodegen）
**Location**: `project.yml`（git 管理） → `*.xcodeproj` は **生成物**（gitignore 済み）。  
**Purpose**: `.xcodeproj` は `xcodegen generate` で生成する。**ソースファイルを追加・削除したら必ず `xcodegen generate` を再実行**してからビルド/テストする。  
**SPM 依存**: `project.yml` の `packages:` に定義（例: swift-markdown-ui）。

## Directory Patterns

### アプリケーションシェル
**Location**: `/minedock/`  
**Purpose**: アプリターゲット。`@main` エントリーポイントと entitlements を含む。  
**Example**: `minedockApp.swift`, `minedock.entitlements`

### フレームワークルート / 共有コンポーネント
**Location**: `/MinedockKit/`（`App/`, `Core/` 配下に `Models/` `Common/` `Redmine/` `Security/` `Persistence/` `Rendering/` `DesignSystem/` `Editing/` `AI/` など）  
**Purpose**: 複数機能にまたがる共通ロジック・Service・横断的 UI、アプリ統合（`App/`）。  
**Example**: `MinedockKit/Core/Redmine/RedmineService.swift`, `MinedockKit/App/AppShellView.swift`

### デザインシステム
**Location**: `/MinedockKit/Core/DesignSystem/`  
**Purpose**: デザイントークン（色・タイポグラフィ・余白・角丸）と共有 UI プリミティブ（チップ・カード・共有スタイル）。機能側の View はここを参照し、スタイル値をハードコードしない。  
**Example**: `DesignTokens.swift`, `Chips.swift`, `Card.swift`, `SharedStyles.swift`

### 共有エディタ部品
**Location**: `/MinedockKit/Core/Editing/`  
**Purpose**: 全編集欄に共通のエディタ UI（編集/プレビュータブコンテナ、拡大エディタシート）。機能側の編集欄はここを再利用し、編集 UX を個別実装しない。  
**Example**: `EditorPreviewContainer.swift`, `ExpandedEditorSheet.swift`

### AI 基盤
**Location**: `/MinedockKit/Core/AI/`（基盤）, `/MinedockKit/Features/AIAssist/`・`/MinedockKit/Features/AISettings/`（UI）  
**Purpose**: AI 入力支援。基盤は UI を持たず、セッション・View は Features 側に置く。アーキテクチャと統合パターンの詳細は `ai-integration.md` を参照。

### 副作用のないアルゴリズム
**Location**: `/MinedockKit/Core/<領域>/`（例: `Core/Search/`）  
**Purpose**: ネットワーク・時刻・乱数・グローバル状態を参照しない純関数と、その入出力契約型。**決定性や順序保証が要件になっているロジックはここへ切り出す**。ViewModel の private メソッドに埋めると単体で固定できず、検証コストが跳ね上がる。  
**Example**: `Core/Search/SearchCandidateMerger.swift`（候補マージと決定的な切り詰め）, `Core/Search/SearchResultOrderer.swift`（順序統合・件数不変）

### 機能モジュール
**Location**: `/MinedockKit/Features/<FeatureName>/`  
**Purpose**: 各機能に関連する View / ViewModel をまとめる（フィーチャーファースト）。機能内でまとまりが大きくなる場合はサブドメインごとにサブディレクトリを切る（例: `IssueViewer/Editing/` に編集セッション＋エディタ View を集約）。  
**Example**: `/MinedockKit/Features/IssueViewer/IssueViewModel.swift`, `IssueDetailView.swift`, `/MinedockKit/Features/IssueViewer/Editing/DescriptionEditSession.swift`

### テスト
**Location**: `/MinedockKitTests/`（単体・統合）, `/minedockUITests/`（UI）  
**Purpose**: XCTest による単体・統合・UI テスト。プロダクションターゲットとは分離。

## Naming Conventions

- **ファイル名**: 型名と一致させる（UpperCamelCase）。例: `DashboardView.swift`
- **型（struct / class / enum / protocol）**: UpperCamelCase
- **変数・関数**: lowerCamelCase
- **テストファイル**: 対象ファイル名に `Tests` を付与。例: `DashboardViewModelTests.swift`

## Code Organization Principles

- View は表示ロジックのみを持ち、ビジネスロジックは ViewModel / Service に委譲する
- ViewModel は View に依存しない（テスト可能であること）
- 外部依存（ネットワーク、永続化など）はプロトコル経由で抽象化し、差し替え可能にする
- SwiftUI を優先し、AppKit は macOS 固有の API が必要な場合のみ使用する

### 統合（App 層）の配線規約 ※実装で得た教訓

- **UI イベントは `AppCoordinator` の調停メソッドを経由**して複数 VM へ波及させる。単一 VM の単機能だけを直接呼ぶと連鎖処理（例: サーバー選択→ツリー取得、ツリー選択→中央ペイン表示）が漏れる。コーディネータに `selectServer` / `openIssue` / `openWiki` / `applyTheme` など調停の単一入口を設け、View はそこへ繋ぐ。
- **SwiftUI は入れ子 ObservableObject を自動監視しない**。親が `AppCoordinator` だけを `@ObservedObject` しても、その中の `IssueViewModel`/`WikiViewModel` の `@Published` 変更では再描画されない。表示の切替が入れ子 VM の状態に依存するビューは、その VM を**直接 `@ObservedObject`** する小さなビューへ分離する。
- **`List`/`DisclosureGroup` 内の行アクションは `onTapGesture` が吸われる**ことがある。行のタップ操作は `Button`（`.buttonStyle(.plain)`）で実装する。
- 状態の初期値 `.idle` を `.loading` と同じスピナーで描画しない。`.idle` は**プレースホルダ**、`.loading` のみスピナーにする。

### 編集 UI のパターン（issue-editing で確立）

- **編集セッションパターン**: 編集単位ごとに `ObservableObject` の `*Session`（例: `DescriptionEditSession`, `CommentEditSession`, `CommentComposeSession`）を作り、`draft` / `SaveState` / `conflictPrompt` / `hasUnsavedChanges` を保持する。View はセッションを `@ObservedObject` し、保存ロジックはセッションが Service を呼ぶ。
- **保存状態は `SaveState`（`Core/Common`）** で表現する（`idle` / `saving` / `failed`）。読み取りの `LoadState` と混ぜない。
- **未保存変更の破棄確認は `AppCoordinator` に集約**する。各セッション/VM は `hasUnsavedChanges` を公開し、タブ切替・クローズ等の遷移時に `PendingDiscard` を立てて確認ダイアログを出す。ウィンドウクローズ／アプリ終了は `WindowDiscardGate`（`NSWindowDelegate` を割り込ませる）でゲートする。
- 破棄確認のような**遷移ゲートは呼び出し側で分岐させず、調停メソッド 1 箇所で判定**する（ゲート漏れ防止）。
- 拡大エディタシート（`ExpandedEditorSheet`）は**ワーキングコピー方式**: 元の draft を直接編集せず、確定時のみ反映する。シート内の dirty も `hasUnsavedChanges` に集約する。

### AI 支援のパターン（ai-input-assist で確立）

編集セッションと同型の AI セッションパターン（`*Session` + `AIResponsePhase`）、合成ルート `AIEnvironment`、SDK 境界、`Settings` シーンなどの詳細は **`ai-integration.md`** を参照。

### ページング責務の置き場所（ai-search-relevance で確立）

- 通常の一覧は **Service が返した `Page` をそのまま使う**（サーバーページング）。
- **並び順を後からクライアント側で変える場合のみ、`Page` の組み立てを ViewModel が持つ**。集合を確定させてから並べ替え、表示件数カーソルで切り出す。サーバーページングのままページごとに並べ替えると、2 ページ目以降で順序が破綻する。
- 2 系統が共存する場合は「固定集合を保持しているか」を分岐条件にし、保持していない経路は従来どおり Service へ委ねる。

---
_Document patterns, not file trees. New files following patterns shouldn't require updates_
_Last updated: 2026-07-26 — Core の純関数配置とページング責務の指針を追記（前回: 2026-07-13）_
