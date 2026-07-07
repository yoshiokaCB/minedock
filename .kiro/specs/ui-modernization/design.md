# Technical Design Document — ui-modernization

## Overview

**Purpose**: 本機能は minedock の全画面を Things / Craft 系のモダン macOS ネイティブスタイルへ視覚的に刷新し、ユーザーへ OS と調和した一貫性のある操作体験を提供する。あわせて開発者へデザイントークンと再利用コンポーネントによる単一定義のスタイル基盤を提供する。

**Users**: minedock 利用者は刷新されたウィンドウクローム・サイドバー・チケット閲覧/編集画面を従来と同一の操作で利用する。開発者は `MinedockKit/Core/DesignSystem/` のトークン・コンポーネントを介して以降の UI 実装を行う。

**Impact**: 既存の 2 ペインシェル（`NavigationSplitView`）と全フィーチャー View の視覚層のみを変更する。ViewModel / Service / Redmine API 連携のビジネスロジック、accessibilityIdentifier、XCUITest が依存するラベル文字列・要素型は変更しない。唯一の機能例外として「選択中プロジェクト」の追跡を `AppCoordinator` へ追加する（要件 1.5-1.7、承認済み）。

### Goals
- タイトルバー透過 + フルハイトサイドバー + 統合ツールバー（更新・新規チケット作成）のウィンドウクロームを実現する
- 色・タイポグラフィ・スペーシング・角丸のデザイントークンと、ステータス/優先度チップ・カードの再利用コンポーネントを `MinedockKit` に整備する
- 全対象画面（シェル、サイドバー、タブバー、チケット詳細、編集 UI、コンポーザー、Wiki、サーバー管理）をトークン経由のスタイルへ移行し、ハードコード値（現状 11 ファイル・約 49 箇所）を排除する
- 既存 XCUITest スイートを無変更でパスさせる（成功基準）

### Non-Goals
- 機能追加・振る舞い変更（選択中プロジェクト追跡を除く）、新規画面、ナビゲーション構造の変更
- ユーザー定義テーマ・アクセントカラー設定などのテーマエンジン化
- MarkdownUI のカスタムテーマ注入（既定テーマが外観追従するため現状維持）
- 未使用 `IssueFilterView` のリデザイン
- macOS 15+ 専用 API の利用（deployment target は macOS 14.0）

## Boundary Commitments

### This Spec Owns
- `MinedockKit/Core/DesignSystem/` 配下の全ファイル（トークン・チップ・カード・共有スタイル）とその契約
- 対象画面の View 層のスタイル定義（レイアウト修飾子・配色・フォント・角丸・アイコン）
- ウィンドウクローム構成（`minedockApp.swift` のシーン修飾子、`AppShellView` のツールバー）
- `AppCoordinator` の「選択中プロジェクト」状態とツールバー起点のコンポーザー表示入口
- `TextileRenderer` のテーマ CSS 生成（トークンパレット化）と `TextileWebView` の背景透過設定

### Out of Boundary
- ViewModel / Service / API クライアント / 永続化のロジック（`IssueViewModel`、`ServerViewModel` 等の `@Published` 状態機械には触れない）
- `ContentRenderer` プロトコル契約（`render(_:format:theme:)` シグネチャと `RenderedContent` の分岐）
- `WindowDiscardGate` / `MinedockApplicationDelegate` の破棄確認・終了確認ロジック
- `ShellCommands` のメニューコマンド定義（ツールバーは同一コーディネータメソッドを併用するのみ）
- XCUITest / MinedockKitTests の修正（テストは無変更でパスすることが成功条件）

### Allowed Dependencies
- DesignSystem → SwiftUI / AppKit（`NSColor(name:dynamicProvider:)`）のみ。フィーチャー・App 層へ依存してはならない
- フィーチャー View → DesignSystem、既存 ViewModel、MarkdownUI、`TextileWebView`
- App 層（`AppShellView` / `AppCoordinator`）→ フィーチャー、DesignSystem
- 新規外部依存の追加は禁止（SPM パッケージ追加なし）

### Revalidation Triggers
- `DesignTokens` の公開シンボル名・構造の変更（全画面が参照するため）
- `AppCoordinator` の公開 API 追加/変更（`selectedProject` / `selectProject` / `presentIssueComposerForSelectedProject`）
- `TextileRenderer.css(for:)` の出力構造変更（レンダラ単体テストに影響）
- accessibilityIdentifier またはテスト依存ラベル文字列の変更（禁止事項。発生した場合は設計違反として差し戻す）

## Architecture

### Existing Architecture Analysis
- **2 ターゲット構成**: 実装の大半は `MinedockKit`（framework, internal 中心）。アプリは薄い `@main`。ソース追加時は `xcodegen generate` 必須
- **配線規約**: UI イベントは `AppCoordinator` の調停メソッド経由。入れ子 ObservableObject は直接 `@ObservedObject` する小ビューへ分離。行アクションは `Button(.plain)`
- **テーマ経路**: `AppShellView.onChange(of: colorScheme)` → `coordinator.applyTheme(AppTheme)` → Issue/Wiki VM が本文を再レンダリング（Textile CSS 切替を含む）。この経路は変更せずそのまま利用する
- **ウィンドウ制御**: `WindowDiscardGate`（NSWindowDelegate プロキシ）+ `MinedockApplicationDelegate` がクローズ/終了確認を担う。ウィンドウスタイル変更はこの機構と独立であることを維持する
- **技術的負債（本スペックで解消）**: 11 ファイル・約 49 箇所のスタイルハードコード、`TextileRenderer` の CSS 色ハードコード、編集系 4 View で重複する枠線/フォント定義

### Architecture Pattern & Boundary Map

採用パターン: **静的デザイントークン + 再利用コンポーネント層（Core/DesignSystem）を最下流の共有基盤とし、シェル → 画面の順で適用する Option C ハイブリッド**（research.md 参照、ユーザー承認済み）。

```mermaid
graph TB
    subgraph AppTarget[minedock app]
        MinedockApp[minedockApp Scene]
    end
    subgraph AppLayer[MinedockKit App]
        AppShell[AppShellView plus Toolbar]
        Coordinator[AppCoordinator selectedProject]
    end
    subgraph Features[MinedockKit Features]
        Tree[ProjectTree Views]
        ServerSide[ServerSidebarView ServerEditView]
        TabBar[IssueTabBarView]
        Detail[IssueDetailView]
        Editing[Editing Views Composer]
        Wiki[WikiPageView]
    end
    subgraph Core[MinedockKit Core]
        DS[DesignSystem Tokens Chips Card Styles]
        Renderer[TextileRenderer CSS]
        WebView[TextileWebView]
    end
    MinedockApp --> AppShell
    AppShell --> Coordinator
    AppShell --> Tree
    AppShell --> TabBar
    AppShell --> Detail
    AppShell --> Wiki
    Tree --> DS
    ServerSide --> DS
    TabBar --> DS
    Detail --> DS
    Editing --> DS
    Wiki --> DS
    AppShell --> DS
    Renderer --> DS
    Detail --> WebView
    Wiki --> WebView
```

**依存方向（違反はレビューエラーとする）**:
`DesignSystem → （なし）` / `Rendering → DesignSystem` / `Features → DesignSystem, Core` / `App → Features, Core` / `minedock → MinedockKit`。DesignSystem は SwiftUI/AppKit 以外へ依存しない純粋な定義層とする。

**Steering compliance**: フィーチャーファースト構成・internal アクセスレベル・調停は AppCoordinator 経由・View は表示ロジックのみ、をすべて維持する。

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI（macOS 14.0 target） | 全画面のスタイル定義、`.windowStyle(.hiddenTitleBar)`、`.toolbar` | macOS 15+ API（`toolbarVisibility` 等）は使用禁止 |
| UI ブリッジ | AppKit `NSColor(name:dynamicProvider:)` | ライト/ダーク動的カラートークン | アセットカタログ不使用（新規リソース追加なし） |
| 描画 | swift-markdown-ui 2.x（既存） | Markdown 本文描画 | 既定テーマのまま（外観追従済み）。変更なし |
| 描画 | WKWebView（既存 `TextileWebView`） | Textile 本文描画 | KVC `drawsBackground=false` で透過（research.md 参照） |
| ビルド | xcodegen + xcodebuild（既存） | 新規ファイル追加後の `xcodegen generate` | `project.yml` 変更は不要（`MinedockKit` パスは既にディレクトリ単位） |

## File Structure Plan

### Directory Structure（新規）
```
MinedockKit/Core/DesignSystem/
├── DesignTokens.swift        # 色・タイポグラフィ・スペーシング・角丸 + Web 用 hex パレット
├── Chips.swift               # ChipTone / ChipView / StatusChip / PriorityChip / トーン解決関数
├── Card.swift                # Card コンテナ + cardStyle() modifier
└── SharedStyles.swift        # 編集フィールド枠・メッセージ行・処理中表示など横断 View/Modifier
```

すべて `internal`（テストは `@testable import MinedockKit` で到達可能）。ファイル追加後は `xcodegen generate` を必ず実行する。

### Modified Files
- `minedock/minedockApp.swift` — `.windowStyle(.titleBar)` → `.hiddenTitleBar`
- `MinedockKit/App/AppShellView.swift` — `.toolbar`（更新・新規チケット作成）追加、`columnVisibility` の明示バインディング、サイドバー背景の透過維持
- `MinedockKit/App/AppCoordinator.swift` — `selectedProject` 追跡・`selectProject(_:)`・`presentIssueComposerForSelectedProject()` 追加、サーバー切替時のリセット
- `MinedockKit/Features/ProjectTree/ProjectTreeView.swift` — トークン/SF Symbols 適用、行操作から `onSelectProject` コールバック発火、ローディング/エラー表示の刷新
- `MinedockKit/Features/ProjectTree/ProjectTreePanelView.swift` — セグメントピッカー周りの余白トークン化（不透明背景を敷かない）
- `MinedockKit/Features/ServerManagement/ServerSidebarView.swift` — トークン適用、`.scrollContentBackground(.hidden)`、選択ハイライト刷新（ラベル「サーバーを追加」維持）
- `MinedockKit/Features/ServerManagement/ServerEditView.swift` — grouped Form のトークン化、エラー/警告表示を `MessageRow` へ統一（identifier 4 件維持）
- `MinedockKit/Features/IssueViewer/IssueTabBarView.swift` — タブ外観のトークン化（`issueTab-`/`closeTab-` identifier、160pt 省略、`.help` 維持）
- `MinedockKit/Features/IssueViewer/IssueDetailView.swift` — ヘッダー/メタデータチップ/説明・コメントカード化、タイポグラフィ階層適用
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditorView.swift` / `CommentComposeView.swift` / `CommentEditView.swift` — 共有 `EditorFieldStyle` / `MessageRow` へ置換（identifier 維持）
- `MinedockKit/Features/IssueComposer/IssueComposerView.swift` — フォームのトークン化（`labelsHidden + prompt` ワークアラウンド維持）
- `MinedockKit/Features/WikiViewer/WikiPageView.swift` — ページレイアウト・タイポグラフィのトークン化、本文カード化
- `MinedockKit/Core/Rendering/TextileRenderer.swift` — `css(for:)` を `DesignTokens.webPalette(for:)` 由来へ変更（body 背景 transparent）
- `MinedockKit/Core/Rendering/TextileWebView.swift` — `makeNSView` で KVC により背景描画を無効化

変更しないファイル: 全 ViewModel / Service / Model / `ContentRenderer.swift`（プロトコル）/ `WindowDiscardGate.swift` / `ShellCommands.swift` / `RootView.swift` / `IssueFilterView.swift` / テストコード。

## System Flows

### ツールバー起点の新規チケット作成（機能例外を含む唯一の新規フロー）

```mermaid
sequenceDiagram
    participant User
    participant Tree as ProjectTreeView
    participant Coord as AppCoordinator
    participant Shell as AppShellView Toolbar
    participant Composer as IssueComposerViewModel
    User->>Tree: プロジェクト行を操作 展開または折りたたみ
    Tree->>Coord: selectProject project
    Coord-->>Shell: selectedProject 更新 ボタン活性化
    User->>Shell: 新規チケット作成をクリック
    Shell->>Coord: presentIssueComposerForSelectedProject
    Coord->>Coord: guard selectedProject と activeContext
    Coord->>Composer: 既存 presentIssueComposer project を再利用
    Composer-->>User: 既存コンポーザーシートを表示
    Note over Coord: selectServerNow 実行時に selectedProject を nil へリセット
```

フロー上の決定: ツールバーの「更新」は既存 `coordinator.reloadActive()`（⌘R と同一経路）を呼ぶのみで新規フローなし。テーマ追従（2.4/9.3）も既存の `applyTheme` ファンアウトを変更しない — CSS がトークンパレット由来になる点のみが差分。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces / Flows |
|-------------|---------|------------|--------------------|
| 1.1 | タイトルバー透過 | minedockApp | `.windowStyle(.hiddenTitleBar)` |
| 1.2 | フルハイトサイドバー | AppShellView | NavigationSplitView 既定 + hiddenTitleBar |
| 1.3 | ツールバーへ更新/新規作成配置 | AppShellView Toolbar | `.toolbar` items |
| 1.4 | 既存コーディネータ経由の振る舞い維持 | AppShellView, AppCoordinator | `reloadActive()` / 既存コンポーザー経路 |
| 1.5 | 選択中プロジェクト追跡 | AppCoordinator, ProjectTreeView | `selectProject(_:)` / 新規作成フロー図 |
| 1.6 | 未選択時の無効化 | AppShellView Toolbar | `canCreateIssueFromToolbar` |
| 1.7 | 選択中プロジェクトでコンポーザー表示 | AppCoordinator | `presentIssueComposerForSelectedProject()` |
| 1.8 | サイドバー再表示操作 | AppShellView | NavigationSplitView 標準トグル + `columnVisibility` |
| 1.9 | 2 ペイン構造維持 | AppShellView | 構造変更なし |
| 2.1 | サイドバーの Material | AppShellView, ServerSidebarView | 既定 vibrancy + 不透明背景禁止制約 |
| 2.2 | SF Symbols 統一 | 全画面 View | 既存 SF Symbols 継続 + 欠落箇所追加 |
| 2.3 | システムアクセントカラー | DesignTokens.Colors | `Color.accentColor` 基底トークン |
| 2.4 | 外観モード追従 | DesignTokens, AppCoordinator | dynamicProvider + 既存 applyTheme 経路 |
| 2.5 | ダークモードのコントラスト | DesignTokens, Chips | セマンティックカラー + テスト/目視検証 |
| 3.1 | トークン一元定義 | DesignTokens | `DesignTokens` enum |
| 3.2 | 全 View がトークン参照 | 全対象 View | ハードコード排除（レビュー基準） |
| 3.3 | トークン変更の一括反映 | DesignTokens | 静的定義の単一ソース |
| 3.4 | ライト/ダーク両対応の色 | DesignTokens.Colors | `NSColor(name:dynamicProvider:)` |
| 4.1 | ステータスチップ | StatusChip | `StatusChip(status:)` |
| 4.2 | 優先度チップ | PriorityChip | `PriorityChip(name:)` |
| 4.3 | カードコンポーネント | Card | `Card { }` / `cardStyle()` |
| 4.4 | 画面間で同一視覚表現 | Chips, Card | 共有コンポーネント経由の描画 |
| 4.5 | チップ/カードのトークン利用 | Chips, Card | DesignTokens 参照 |
| 5.1 | プロジェクトツリーのモダン化 | ProjectTreeView | List(.sidebar) + トークン |
| 5.2 | 選択ハイライト | ProjectTreeView, ServerSidebarView | アクセント系トークン |
| 5.3 | サーバーサイドバーのモダン化 | ServerSidebarView | トークン + SF Symbols |
| 5.4 | 選択/展開の振る舞い維持 | ProjectTreeView | DisclosureGroup / Button 構造維持 |
| 5.5 | ローディング表示 | ProjectTreeView, SharedStyles | `LoadingRow` |
| 6.1 | タブ外観のモダン化 | IssueTabBarView | トークン化タブスタイル |
| 6.2 | 選択タブの強調 | IssueTabBarView | アクセント系トークン |
| 6.3 | タブ操作の振る舞い維持 | IssueTabBarView | 既存コールバック維持 |
| 6.4 | タブラベル仕様維持 | IssueTabBarView | 160pt 省略 + `.help` 維持 |
| 7.1 | メタデータのチップ/カード表示 | IssueDetailView, Chips | StatusChip / PriorityChip / メタデータ行 |
| 7.2 | 説明/コメントのセクション区分 | IssueDetailView, Card | カード化レイアウト |
| 7.3 | タイポグラフィ階層 | DesignTokens.Typography | pageTitle / sectionHeader / body |
| 7.4 | コメントの一貫スタイル | IssueDetailView | コメントカード（投稿者/日時ヘッダー） |
| 7.5 | レンダリング表示維持 | RenderedBodyView, TextileWebView | 分岐構造維持 + 背景透過 |
| 8.1-8.3 | 編集 UI/コンポーザーのフォームスタイル | Editing Views, IssueComposerView, SharedStyles | `EditorFieldStyle` / grouped Form |
| 8.4 | 保存/キャンセルの振る舞い維持 | Editing Views | 既存 session API 維持 |
| 8.5 | 処理中表示 | SharedStyles | `SavingIndicator`（identifier 維持） |
| 8.6 | エラー表示 | SharedStyles | `MessageRow`（既存メッセージ文言維持） |
| 9.1 | Wiki ページレイアウト | WikiPageView | トークン化レイアウト |
| 9.2 | レンダリング結果維持 | WikiPageView, TextileRenderer | 分岐維持 + CSS パレット化 |
| 9.3 | Wiki の外観追従 | TextileRenderer, AppCoordinator | 既存 applyTheme → HTML 再生成 |
| 10.1 | サーバー管理フォーム | ServerEditView | grouped Form + トークン |
| 10.2 | 一貫したアクション表現 | ServerSidebarView, ServerEditView | SF Symbols + アクセント |
| 10.3 | 保存/削除の振る舞い維持 | ServerEditView, ServerSidebarView | 既存 ViewModel API 維持 |
| 10.4 | エラー表示 | ServerEditView, SharedStyles | `MessageRow` |
| 11.1-11.2 | accessibilityIdentifier 維持 | 全対象 View | 維持必須インベントリ（下記） |
| 11.3 | 機能的振る舞い同一 | 全対象 View | 表示層のみの変更 + UITest 全件 |
| 11.4 | ビジネスロジック非変更 | — | Out of Boundary で担保 |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies | Contracts |
|-----------|--------------|--------|--------------|------------------|-----------|
| DesignTokens | Core/DesignSystem | トークン単一定義 | 2.3, 2.4, 3.1-3.4, 7.3 | SwiftUI, AppKit (P0) | Service |
| Chips (StatusChip / PriorityChip) | Core/DesignSystem | ステータス/優先度の一貫表示 | 4.1, 4.2, 4.4, 4.5, 2.5 | DesignTokens (P0) | Service |
| Card | Core/DesignSystem | コンテンツグルーピング | 4.3, 4.4, 4.5, 7.2 | DesignTokens (P0) | Service |
| SharedStyles | Core/DesignSystem | 編集枠/メッセージ行/処理中表示の共有 | 5.5, 8.1-8.3, 8.5, 8.6, 10.4 | DesignTokens (P0) | Service |
| AppShell (minedockApp + AppShellView) | App | ウィンドウクロームとツールバー | 1.1-1.4, 1.6, 1.8, 1.9, 2.1 | AppCoordinator (P0), DesignTokens (P1) | State |
| AppCoordinator 拡張 | App | 選択中プロジェクト追跡 | 1.4, 1.5, 1.7 | ProjectTreeView (P0), IssueComposerViewModel (P0) | Service, State |
| TextileRendering 更新 | Core/Rendering | CSS トークン化 + WebView 透過 | 7.5, 9.2, 9.3, 2.4 | DesignTokens (P0), WKWebView (P0) | Service |
| ProjectTree / ServerSidebar リデザイン | Features | サイドバー刷新 | 5.1-5.5, 2.1-2.3 | DesignTokens, Chips (P0) | — |
| IssueTabBar リデザイン | Features | タブバー刷新 | 6.1-6.4 | DesignTokens (P0) | — |
| IssueDetail リデザイン | Features | 詳細画面刷新 | 7.1-7.5 | Chips, Card, DesignTokens (P0) | — |
| Editing / Composer リデザイン | Features | 編集 UI 刷新 | 8.1-8.6 | SharedStyles, DesignTokens (P0) | — |
| Wiki リデザイン | Features | Wiki ビューア刷新 | 9.1-9.3 | Card, DesignTokens (P0) | — |
| ServerEdit リデザイン | Features | サーバー管理刷新 | 10.1-10.4 | SharedStyles, DesignTokens (P0) | — |

### Core / DesignSystem

#### DesignTokens

| Field | Detail |
|-------|--------|
| Intent | 色・タイポグラフィ・スペーシング・角丸の単一定義と Web（CSS）用パレットの供給 |
| Requirements | 2.3, 2.4, 3.1, 3.2, 3.3, 3.4, 7.3 |

**Responsibilities & Constraints**
- caseless `enum` の名前空間として静的トークンのみを保持する（状態・ロジックなし）
- 色はセマンティック命名（用途ベース）とし、ライト/ダークを `NSColor(name:dynamicProvider:)` で自動解決する。基底はシステムセマンティックカラー（`Color.accentColor`、`.primary`、`.secondary` 等）を優先し、独自値は最小限にする
- `AppTheme` を引数に取る Web パレット関数で Textile CSS と SwiftUI の配色を単一ソース化する
- Features / App への依存禁止（依存方向の最下流）

**Dependencies**
- External: SwiftUI / AppKit — 動的カラー生成（P0）
- Inbound: 全対象 View、Chips、Card、SharedStyles、TextileRenderer

**Contracts**: Service [x]

##### Service Interface
```swift
enum DesignTokens {
    /// セマンティックカラー。ライト/ダークは NSColor dynamicProvider で自動解決。
    enum Colors {
        static let accent: Color                 // = Color.accentColor（システムアクセント）
        static let accentMuted: Color            // 選択背景など低強度アクセント
        static let cardBackground: Color         // カード面（ライト/ダーク対応）
        static let cardBorder: Color             // カード/入力枠の境界線
        static let chipNeutralBackground: Color  // 中立チップ背景
        static let textPrimary: Color            // = .primary
        static let textSecondary: Color          // = .secondary
        static let warning: Color                // 警告（orange 系）
        static let danger: Color                 // エラー（red 系）
        static let success: Color                // 成功/低優先（green 系）
    }
    /// タイポグラフィスケール（Dynamic Type 対応の Font ベース）。
    enum Typography {
        static let pageTitle: Font       // チケット/Wiki タイトル
        static let sectionHeader: Font   // 「説明」「コメント」等の見出し
        static let body: Font            // 本文
        static let caption: Font         // メタ情報（投稿者・日時）
        static let chipLabel: Font       // チップ内ラベル
        static let editorBody: Font      // 編集フィールド（monospaced）
    }
    /// スペーシングスケール（pt）。
    enum Spacing {
        static let xs: CGFloat   // 2
        static let sm: CGFloat   // 4
        static let md: CGFloat   // 8
        static let lg: CGFloat   // 12
        static let xl: CGFloat   // 16
        static let xxl: CGFloat  // 24
    }
    /// 角丸スケール（pt）。
    enum Radius {
        static let small: CGFloat   // 4: チップ
        static let medium: CGFloat  // 6: 入力枠・タブ
        static let large: CGFloat   // 10: カード
    }
    /// Textile CSS 用パレット（hex / "transparent"）。SwiftUI 側トークンと同一定義から導出。
    static func webPalette(for theme: AppTheme) -> WebPalette
}

/// CSS 注入用のカラーパレット値オブジェクト。
struct WebPalette: Equatable {
    let background: String   // 既定 "transparent"（フォールバック時のみ hex）
    let text: String         // 本文色 hex
    let heading: String      // 見出し色 hex
    let link: String         // リンク色 hex
}
```
- Preconditions: なし（静的定義）
- Postconditions: 同一トークンは全画面で同一値を返す（3.3）。`webPalette` は light/dark で判読可能なコントラストの hex を返す（2.5）
- Invariants: トークン値の変更は定義箇所 1 箇所で完結する

**Implementation Notes**
- Integration: 具体数値（スケール値・hex）は実装時に現行画面の視覚検証で最終調整してよいが、シンボル名と構造は本契約に固定する
- Validation: 単体テストで light/dark パレットの差分・非空を検証
- Risks: 独自色の増殖 → 「システムセマンティックカラー優先」をレビュー基準にする

#### Chips（StatusChip / PriorityChip）

| Field | Detail |
|-------|--------|
| Intent | ステータス/優先度をトーンマッピングに基づく一貫したチップ表示にする |
| Requirements | 4.1, 4.2, 4.4, 4.5, 2.5 |

**Responsibilities & Constraints**
- 表示専用（タップ動作なし）。`IssueStatus` / 優先度名から `ChipTone` を純粋関数で解決する
- `isClosed == true` は最優先で中立（クローズ済み）トーン。未知の名前は中立トーンへフォールバック（色情報を持たない Redmine API 前提の安全設計）
- テキストは `Text` で描画し、VoiceOver/XCUITest から名前文字列で到達可能に保つ

**Dependencies**
- Outbound: DesignTokens — 配色・フォント・角丸（P0）
- Inbound: IssueDetailView（将来: 他画面）

**Contracts**: Service [x]

##### Service Interface
```swift
/// チップの意味トーン。配色は DesignTokens 経由で解決する。
enum ChipTone: Equatable {
    case neutral      // 未知値・クローズ済み・汎用
    case accent       // 進行中などアクティブ状態
    case success      // 低優先など
    case warning      // 高優先など
    case danger       // 緊急・即時など
}

/// トーン解決（純粋関数・単体テスト対象）。
enum ChipToneResolver {
    static func tone(for status: IssueStatus) -> ChipTone
    static func tone(forPriorityName name: String) -> ChipTone  // 日英代表名を正規化マッチ
}

struct StatusChip: View {
    init(status: IssueStatus)
}

struct PriorityChip: View {
    init(name: String)
}

/// 汎用チップ（担当者・期日などのメタデータ表示にも利用可）。
struct ChipView: View {
    init(text: String, systemImage: String?, tone: ChipTone)
}
```
- Preconditions: なし
- Postconditions: 同一入力は全画面で同一の視覚表現になる（4.4）
- Invariants: トーン → 配色の対応は DesignTokens のみで定義される

**Implementation Notes**
- Integration: 優先度代表名マッピング（低/Low→success, 通常/Normal→neutral, 高/High→warning, 急いで/Urgent・今すぐ/Immediate→danger）は research.md の決定に従う
- Validation: `ChipToneResolver` の単体テスト（既知名・未知名・isClosed 優先）
- Risks: ダークモードでのチップ背景/文字コントラスト → トークン側で opacity ではなく dynamicProvider の明示値を使う

#### Card / SharedStyles

| Field | Detail |
|-------|--------|
| Intent | カードコンテナと編集フィールド枠・メッセージ行・処理中/ローディング表示の共有スタイル |
| Requirements | 4.3, 4.5, 5.5, 7.2, 8.1, 8.2, 8.5, 8.6, 10.4 |

**Responsibilities & Constraints**
- `Card` は背景・境界線・角丸・内側余白をトークンで定義した汎用コンテナ。コンテンツの意味には関与しない
- `SharedStyles` は編集系 3 View + コンポーザーで重複している枠線/フォント定義（`RoundedRectangle(cornerRadius: 6).stroke(...)` + `.font(.body.monospaced())`）と、エラー/警告メッセージ行、処理中インジケータ、ローディング行を共通化する
- `MessageRow` は既存のメッセージ生成ロジック（`EditingErrorText` / 各 View の `message(for:)`）から受け取った文字列を表示するのみで、文言生成には関与しない（8.6, 10.4: 既存エラー内容の維持）

**Contracts**: Service [x]

##### Service Interface
```swift
struct Card<Content: View>: View {
    init(@ViewBuilder content: () -> Content)
}

extension View {
    /// カード面スタイル（背景・境界線・角丸・余白）を適用する。
    func cardStyle() -> some View
    /// 編集用 TextEditor の枠・フォント・パディングを適用する（identifier は呼び出し側で付与）。
    func editorFieldStyle() -> some View
}

/// エラー/警告/情報のメッセージ行。severity が SF Symbols と色を決める。
struct MessageRow: View {
    enum Severity { case error, warning, info }
    init(_ text: String, severity: Severity)
}

/// 送信処理中の共通インジケータ。identifier は呼び出し側で付与する。
struct SavingIndicator: View {
    init()
}

/// サイドバー等のローディング行（スピナー + テキスト）。
struct LoadingRow: View {
    init(_ text: String)
}
```
- Preconditions: なし
- Postconditions: 編集フィールド/メッセージ行/カードの見た目が全画面で一致する
- Invariants: accessibilityIdentifier はコンポーネント内部で付与しない（既存 identifier の所在を呼び出し側に固定し、二重付与・欠落を防ぐ）

**Implementation Notes**
- Integration: `TextEditor` は要素型 `textViews` として XCUITest から参照されるため、`NSTextView` ベースの `TextEditor` を置き換えない（modifier のみ適用）
- Validation: 編集 4 View の置換後に UITest（説明編集・コメント編集フロー）を実行
- Risks: `.idle` と `.loading` の描画区別（steering 教訓）を `LoadingRow` 適用時も維持する

### App 層

#### AppShell（minedockApp + AppShellView ツールバー）

| Field | Detail |
|-------|--------|
| Intent | タイトルバー透過・フルハイトサイドバー・統合ツールバーのウィンドウクローム |
| Requirements | 1.1, 1.2, 1.3, 1.4, 1.6, 1.8, 1.9, 2.1 |

**Responsibilities & Constraints**
- `minedockApp.swift`: `.windowStyle(.hiddenTitleBar)` へ変更（変更はこの 1 点のみ。`ShellCommands` / `NSApplicationDelegateAdaptor` は不変）
- `AppShellView`: detail コンテンツへ `.toolbar` を付与し、更新（`arrow.clockwise`）と新規チケット作成（`square.and.pencil`）の `ToolbarItem` を `primaryAction` 配置で追加する。両ボタンに新規 accessibilityIdentifier `toolbarReload` / `toolbarNewIssue` を付与する（新規追加は許容、既存変更は禁止）
- ツールバーアクションは既存コーディネータメソッドのみを呼ぶ: 更新 → `reloadActive()`（⌘R と同一）、新規作成 → `presentIssueComposerForSelectedProject()`。新規作成ボタンは `coordinator.canCreateIssueFromToolbar == false` で `.disabled`
- `NavigationSplitView` に `@State columnVisibility: NavigationSplitViewVisibility = .all` を明示バインドし、標準のサイドバートグル（1.8）を保証する。2 ペイン構造・カラム幅（240-480pt）・`focusedValue` / `sheet` / `confirmationDialog` 配線は不変（1.9）
- サイドバー列には不透明背景を追加しない（既定の vibrancy を透過させる。2.1）

**Dependencies**
- Outbound: AppCoordinator — 全アクションの調停（P0）
- External: `WindowDiscardGate` / ウィンドウ復元 — ウィンドウスタイル変更の回帰確認対象（P1）

**Contracts**: State [x]

##### State Management
- State model: `columnVisibility`（View ローカル `@State`）。ツールバーボタンの活性状態は `coordinator.selectedProject` / `serverViewModel.activeContext` から導出（コーディネータを SSoT とする）
- Concurrency strategy: 既存どおり `@MainActor`

**Implementation Notes**
- Integration: `.toolbar(removing: .title)`（macOS 14+）は `.hiddenTitleBar` で不要になる想定。実装時にタイトル残存があれば追加する
- Validation: 変更後に XCUITest 全件 + 破棄確認ダイアログ（ウィンドウ ×ボタン）+ `-ApplePersistenceIgnoreState` 起動を確認
- Risks: トラフィックライトとサイドバー先頭（セグメントピッカー）の重なり → ツールバー行が存在するため原則発生しないが、目視確認項目とする

#### AppCoordinator 拡張（選択中プロジェクト追跡）

| Field | Detail |
|-------|--------|
| Intent | ツールバーの新規チケット作成対象となる「選択中プロジェクト」の追跡（承認済み機能例外） |
| Requirements | 1.4, 1.5, 1.7 |

**Responsibilities & Constraints**
- 「選択中」の定義: ユーザーがプロジェクトツリーで最後に操作（展開・折りたたみ・行クリック）したプロジェクト。ハイライト表示の正式な選択機構は導入しない
- 不変条件: `selectedProject` はアクティブサーバーのプロジェクトのみを指す。`selectServerNow` 成功/失敗を問わずサーバー切替開始時に `nil` へリセットする
- 既存 `presentIssueComposer(project:)` は変更せず、新メソッドはその薄いラッパーとする（コンテキストメニュー経路 5.4 と完全に同一の下流フロー）

**Dependencies**
- Inbound: ProjectTreeView（`onSelectProject` コールバック経由）、AppShellView ツールバー
- Outbound: IssueComposerViewModel — 既存生成フロー（P0）

**Contracts**: Service [x] / State [x]

##### Service Interface
```swift
// AppCoordinator 本体への追加（stored property を含むため extension ではなくクラス定義に追加する）
@MainActor
final class AppCoordinator: ObservableObject {
    // ... 既存メンバー ...

    /// ツリーで最後に操作されたプロジェクト。サーバー切替で nil にリセットされる。
    @Published private(set) var selectedProject: Project?

    /// プロジェクトツリーの行操作から呼ばれる（調停の単一入口）。
    func selectProject(_ project: Project)

    /// ツールバーの新規チケット作成の活性条件。
    var canCreateIssueFromToolbar: Bool  // selectedProject != nil && activeContext != nil

    /// 選択中プロジェクトを対象に既存コンポーザーを表示する。
    /// 前提条件を満たさない場合は何もしない（ボタン側で disabled 済みの防御）。
    func presentIssueComposerForSelectedProject()
}
```
- Preconditions: `presentIssueComposerForSelectedProject` は `canCreateIssueFromToolbar == true` を想定（false 時は no-op）
- Postconditions: `composer != nil` となり既存シート表示バインディングが駆動される
- Invariants: `selectedProject?.id` はアクティブコンテキストのプロジェクト集合に属する

**Implementation Notes**
- Integration: `ProjectTreeView` に `var onSelectProject: (Project) -> Void = { _ in }` を追加し、`expansionBinding` の setter と行ラベル操作で発火。`AppShellView` が `coordinator.selectProject` へ配線する（steering の調停規約準拠）
- Validation: コーディネータ単体テスト — 選択追跡 / サーバー切替リセット / 未選択時 no-op / コンポーザー生成が既存経路と同一であること
- Risks: 折りたたみ操作でも選択扱いになる（仕様として許容。要件 1.5 の「選択」を「最後に操作した行」と定義）

### Core / Rendering

#### TextileRendering 更新（CSS トークン化 + WebView 透過）

| Field | Detail |
|-------|--------|
| Intent | Textile 描画の配色をトークン単一定義へ寄せ、カード埋め込みのため背景を透過する |
| Requirements | 2.4, 7.5, 9.2, 9.3 |

**Responsibilities & Constraints**
- `TextileRenderer.css(for:)` は `DesignTokens.webPalette(for: theme)` の値から CSS を生成する（ハードコード hex の排除）。`body` の背景は `transparent` とし、余白は `DesignTokens.Spacing` 相当の値を使う
- `TextileWebView.makeNSView` で `webView.setValue(false, forKey: "drawsBackground")` を設定し、下地（カード/ウィンドウ背景）を透過させる
- `ContentRenderer` プロトコル契約・CSP・Textile→HTML 変換ロジック・リンク捕捉デリゲートは一切変更しない（7.5, 9.2）
- テーマ切替時の再生成は既存経路（`applyTheme` → VM 再レンダリング → `updateNSView` の `loadHTMLString`）をそのまま使う（9.3）

**Dependencies**
- Outbound: DesignTokens.webPalette — 配色供給（P0）
- External: WKWebView KVC `drawsBackground` — 非公開プロパティ（P1、research.md 参照）

**Contracts**: Service [x]

##### Service Interface
```swift
// 変更: 既存シグネチャは維持し、内部実装のみパレット参照へ差し替える。
extension TextileRenderer {
    static func css(for theme: AppTheme) -> String  // WebPalette から生成
}
```
- Preconditions: `webPalette` が light/dark 双方の hex を返す
- Postconditions: 生成 CSS は `background-color: transparent` を含み、テキスト/リンク/見出し色はトークン値と一致する
- Invariants: CSP 文字列・HTML 構造は不変

**Implementation Notes**
- Integration: 透過が視覚的に破綻する場合（KVC 無効化）、`WebPalette.background` へカード背景相当の hex を設定するフォールバックに切り替え可能な構造にする
- Validation: 既存 `TextileRenderer` 単体テストの更新なしで通ることを確認しつつ、CSS へのトークン hex 注入を検証する新規テストを追加（テスト側の追加は許容 — 変更禁止は既存テストの改変）
- Risks: KVC 例外の可能性は実運用上報告例がなく低リスク。挙動退行は「白背景」に限定される

### Features（画面リデザイン — サマリーと実装ノート）

以下はいずれも新規契約を持たない表示層の変更のため、要点のみ記す。全画面共通の完了条件: **ハードコード値ゼロ（トークン参照のみ）/ 既存 identifier・ラベル・要素型の維持 / 対応する XCUITest グリーン**。

- **ProjectTreeView / ProjectTreePanelView**（5.1, 5.2, 5.4, 5.5, 2.1-2.3）: `List(.sidebar)` と `DisclosureGroup` 構造は維持（`disclosureTriangles` 依存）。行アイコン（folder / doc.text / book）は SF Symbols 継続、余白・フォントをトークン化。ローディング/エラー行を `LoadingRow` / `MessageRow` へ置換。`onSelectProject` コールバック追加（前述）。プロジェクト名・チケット題名の `staticTexts` / `buttons` 解決を変えない
- **ServerSidebarView**（5.2, 5.3, 10.2）: `.scrollContentBackground(.hidden)` でマテリアル透過。アクティブサーバー表示をアクセントトークンで刷新。「サーバーを追加」ボタンのラベル文字列と `sheet` 経路を維持。行の `onTapGesture` は既存挙動維持のため変更しない（挙動非変更を優先）
- **IssueTabBarView**（6.1-6.4）: 選択タブを `accentMuted` 背景 + `Radius.medium` で強調、非選択はホバー相当の控えめ表現。`TabMetrics.maxLabelWidth = 160` / `.help` / `issueTab-{id}` / `closeTab-{id}` / `xmark` 系 SF Symbol を維持
- **IssueDetailView**（7.1-7.5）: 構成を「タイトル（`Typography.pageTitle`）→ メタデータチップ行（`StatusChip` / `PriorityChip` / 担当者・期日 `ChipView`）→ 説明カード → コメントカード列 → コメント追加カード」へ再編。見出し「説明」「コメント」「コメントを追加」は `Text` のまま維持（`staticTexts` 依存）。「編集」ボタンと `editDescription` / `editComment-{id}` を維持。`RenderedBodyView` の分岐構造は不変
- **DescriptionEditorView / CommentComposeView / CommentEditView**（8.1, 8.2, 8.4-8.6）: 重複スタイルを `editorFieldStyle()` / `MessageRow` / `SavingIndicator` へ置換。`descriptionEditorField` / `descriptionSavingIndicator` / `descriptionSave` と「保存」「再試行」「キャンセル」「送信」ラベル、`keyboardShortcut`、`confirmationDialog`（競合解決）を維持
- **IssueComposerView**（8.3-8.6）: grouped Form 維持。`labelsHidden + prompt` の左寄せワークアラウンド維持（プロジェクトメモリ既知事項）。セクション余白・メッセージ表示をトークン/`MessageRow` 化。「作成」「再試行」ラベル維持
- **WikiPageView**（9.1-9.3）: タイトル/メタデータのタイポグラフィ階層をトークン化し、本文を `Card` 上に配置。`TextileWebView` のリンクハンドラ配線・`minHeight: 120` 相当のサイズ挙動を維持
- **ServerEditView**（10.1-10.4）: grouped Form のトークン化。`serverNameField` / `serverURLField` / `serverAPIKeyField` / `serverSaveButton`、`SecureField`（`secureTextFields` 依存）、「接続テストして保存」ラベル、セグメントピッカーを維持

#### 維持必須インベントリ（11.1, 11.2 の受け入れ基準）
- **accessibilityIdentifier（14 + 新規 2）**: `AppShell`, `Sidebar`, `serverNameField`, `serverURLField`, `serverAPIKeyField`, `serverSaveButton`, `issueTab-{id}`, `closeTab-{id}`, `editDescription`, `editComment-{id}`, `descriptionEditorField`, `descriptionSavingIndicator`, `descriptionSave` は変更・削除禁止。新規追加: `toolbarReload`, `toolbarNewIssue`
- **ラベル文字列**: 「サーバーを追加」「説明」「コメント」「保存」「再試行」「キャンセル」「破棄」「作成」「接続テストして保存」、プロジェクト/サーバー名・チケット題名の表示テキスト
- **要素型**: `TextEditor`（textViews）、`SecureField`（secureTextFields）、`DisclosureGroup`（disclosureTriangles + ラベルクリックフォールバック）、確認ダイアログのボタン構造

## Data Models

本機能は永続データ・API ペイロードを変更しない。新規の値オブジェクトは以下のみ。

- `ChipTone`（enum）: チップの意味トーン。`ChipToneResolver` が `IssueStatus` / 優先度名から純粋関数で導出（既存モデルへの変更なし）
- `WebPalette`（struct, Equatable）: CSS 注入用カラーパレット。`DesignTokens` が `AppTheme` から導出
- `AppCoordinator.selectedProject: Project?`: 実行時のみのメモリ内状態（永続化なし）。ライフサイクル: ツリー行操作で設定 → サーバー切替で `nil`

## Error Handling

### Error Strategy
本機能はエラーの発生源・種別・メッセージ生成（`AppError` / `EditingErrorText` / 各 View の `message(for:)`）を変更しない。変更するのは**エラーの視覚表現のみ**で、`MessageRow`（severity: error/warning/info）へ統一する（8.6, 10.4）。

### Error Categories and Responses
- 既存の取得エラー（ツリー/詳細/Wiki）: プレースホルダ + 再試行ボタンの構造を維持し、スタイルのみトークン化
- 既存の保存エラー: `MessageRow(severity: .error)` + 既存の「再試行」ボタンラベル
- 既存のバリデーション/警告: `MessageRow(severity: .warning)`
- 新規のエラーモードは導入しない。KVC 透過失敗など視覚系の失敗は機能に影響しない（graceful degradation: 白背景表示）

## Testing Strategy

### Unit Tests（MinedockKitTests — View 非依存）
1. `ChipToneResolver`: isClosed 優先・代表優先度名（日英）・未知名フォールバックのトーン解決
2. `DesignTokens.webPalette(for:)`: light/dark で異なる非空 hex を返し、背景が `transparent` であること
3. `TextileRenderer.css(for:)`: トークンパレットの値が CSS へ注入されること（既存レンダラテストは無変更でパス）
4. `AppCoordinator`: `selectProject` の追跡、`selectServer` 時の `selectedProject` リセット、`canCreateIssueFromToolbar` の真理値、`presentIssueComposerForSelectedProject` が既存経路と同一の `composer` を生成すること

### Integration Tests
1. テーマファンアウト: `applyTheme(.dark)` 後に Textile HTML がダークパレット CSS を含むこと（既存経路の回帰）
2. ツールバー新規作成フロー: 選択 → 作成 → `onCreated` → タブ表示 → ツリー更新（既存コンポーザーフローの回帰）

### E2E/UI Tests（minedockUITests — 変更禁止・全件グリーンが完了条件)
1. 既存スイート全件を各実装ステップ（シェル変更後・各画面変更後）で実行する
2. 特に回帰リスクが高いもの: ウィンドウ破棄確認（`WindowDiscardGate`）、サーバー登録フォーム、説明/コメント編集フロー、タブ操作
3. 手動目視: ライト/ダーク両外観での全画面確認（チップコントラスト、サイドバー vibrancy、Textile 透過背景、トラフィックライト周辺）

## Migration Strategy

実装は以下の順に段階適用し、各フェーズ完了時に UITest 全件を実行する（どのフェーズでもアプリは出荷可能な状態を保つ）。

```mermaid
flowchart LR
    P1[Phase 1 基盤 DesignSystem 追加 xcodegen] --> P2[Phase 2 シェル hiddenTitleBar ツールバー 選択追跡]
    P2 --> P3[Phase 3 サイドバー ツリーとサーバー]
    P3 --> P4[Phase 4 タブバーとチケット詳細]
    P4 --> P5[Phase 5 編集UIとコンポーザー]
    P5 --> P6[Phase 6 Wiki と Textile 透過]
    P6 --> P7[Phase 7 サーバー管理 最終検証]
```

- ロールバックトリガー: いずれかのフェーズで XCUITest が失敗し原因が視覚変更に起因する場合、当該フェーズの変更のみを差し戻す（フェーズ間は独立コミット）
- Phase 1 はコード追加のみで既存画面に影響しない（安全な起点）
- Phase 2 はウィンドウ挙動リスクが最大のため単独フェーズとし、破棄確認・ウィンドウ復元・`-ApplePersistenceIgnoreState` を重点確認する
