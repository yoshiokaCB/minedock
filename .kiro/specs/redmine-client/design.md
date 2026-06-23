# 技術設計書: redmine-client

## 概要 (Overview)

本機能は minedock の中核として、複数の Redmine インスタンスへの接続管理と、Redmine REST API を介したプロジェクト・チケット・Wiki の **閲覧体験** を macOS ネイティブで提供する。ユーザー（Redmine を日常的に参照する開発者・PM）は、VS Code に近い 2 ペイン構成（左：プロジェクトツリー、中央：コンテンツ）で、慣れた操作感のまま複数組織の Redmine 情報へ素早くアクセスできる。

技術的には SwiftUI + Swift Concurrency をベースに、MVVM とプロトコル抽象化された Service 層で構成する。Redmine 連携は単一の `RedmineAPIClient`（actor）に集約し、API キーは macOS Keychain にセキュアに保存する。本文（チケット説明・コメント・Wiki）は Markdown / Textile の両記法に対応したレンダラで描画する。

本設計はグリーンフィールド（初期セットアップ段階）に対するものであり、`steering/structure.md` のフィーチャーファースト構成と「View→ViewModel→Service」「外部依存はプロトコル抽象化」の原則をそのまま土台とする。

### ゴール (Goals)

- 複数 Redmine サーバーの登録・接続テスト・切り替えを安全（Keychain）に提供する。
- プロジェクト階層・チケット詳細・Wiki ページを 2 ペイン UI で閲覧可能にする。
- 大量データでも快適な操作（仮想スクロール・キャッシュ・非同期通信）を実現する。
- macOS HIG / ライト・ダークモードに準拠したネイティブ UI を提供する。

### 非ゴール (Non-Goals)

- Redmine サーバー自体の管理・設定変更。
- チケット・Wiki の作成 / 編集 / 削除（将来拡張。本機能は読み取り専用）。
- AI チャット統合、ターミナル表示（要件スコープ外。レイアウトは将来拡張を阻害しない構成にとどめる）。
- Redmine 以外のサービス連携。

## 境界コミットメント (Boundary Commitments)

### 本仕様が所有するもの (This Spec Owns)

- Redmine サーバー接続定義（名前・URL）の管理と永続化、API キーの Keychain 保存。
- Redmine REST API への接続・認証・ページネーション・デコード（`RedmineAPIClient`）。
- プロジェクトツリー、チケット閲覧（詳細・コメント・フィルタ・タブ）、Wiki 閲覧の表示ロジックと ViewModel。
- 本文（Markdown / Textile）のレンダリング契約 `ContentRenderer`。記法種別はサーバー登録時にユーザーが指定し `RedmineServer` が保持する。
- 取得データのインメモリ・セッションキャッシュ（読み取り高速化。永続化せず、アプリ終了・サーバー切替で破棄）。
- 2 ペインレイアウトのシェル、テーマ追従、キーボードショートカット、ローカルファイルツリー閲覧。

### 境界外 (Out of Boundary)

- Redmine データの書き込み系操作（作成/更新/削除）。
- AI チャット・ターミナル（右ペイン・下ペイン）の実体。レイアウト上の将来拡張余地のみ確保。
- Redmine サーバーのインストール・権限設定・プラグイン。
- ローカルファイルの編集（閲覧のみ）。

### 許可される依存 (Allowed Dependencies)

- Apple 標準フレームワーク: SwiftUI, Foundation, Security（Keychain）, WebKit（Textile レンダリング）, AppKit（必要時のみ）。
- Redmine REST API（外部・読み取り）。
- 任意の SPM 依存（Markdown レンダリング）。`steering/tech.md` の SPM 最小化方針に従い、追加は本設計で明示したもののみ。

### 再検証トリガー (Revalidation Triggers)

- `RedmineAPIClient` の公開契約（メソッドシグネチャ・DTO）の変更。
- Keychain 保存スキーマ（service/account キー設計）の変更。
- サーバーコンテキスト（`RedmineServerContext`）の所有・受け渡し方法の変更。
- 起動シーケンス / キャッシュ無効化ポリシーの前提変更。

## アーキテクチャ (Architecture)

### アーキテクチャパターンと境界マップ

```mermaid
graph TB
    subgraph View_Layer
        AppShell[AppShell View]
        ServerSidebar[Server Sidebar]
        ProjectTree[Project Tree Panel]
        ContentTabs[Content Tab Panel]
        LocalFileTree[Local File Tree]
    end

    subgraph ViewModel_Layer
        ServerVM[Server ViewModel]
        TreeVM[Project Tree ViewModel]
        IssueVM[Issue ViewModel]
        WikiVM[Wiki ViewModel]
    end

    subgraph Service_Layer
        ServerStore[Server Store]
        KeychainSvc[Keychain Service]
        RedmineSvc[Redmine Service]
        CacheStore[Cache Store]
        Renderer[Content Renderer]
        FileSvc[Local File Service]
    end

    subgraph Infrastructure
        APIClient[Redmine API Client actor]
        Keychain[(macOS Keychain)]
        Disk[(App Support JSON: Server定義)]
        RedmineAPI[Redmine REST API]
        WebKitView[WKWebView]
    end

    AppShell --> ServerSidebar
    AppShell --> ProjectTree
    AppShell --> ContentTabs
    ProjectTree --> LocalFileTree

    ServerSidebar --> ServerVM
    ProjectTree --> TreeVM
    ContentTabs --> IssueVM
    ContentTabs --> WikiVM
    LocalFileTree --> FileSvc

    ServerVM --> ServerStore
    ServerVM --> KeychainSvc
    ServerVM --> RedmineSvc
    TreeVM --> RedmineSvc
    IssueVM --> RedmineSvc
    IssueVM --> Renderer
    WikiVM --> RedmineSvc
    WikiVM --> Renderer

    RedmineSvc --> APIClient
    RedmineSvc --> CacheStore
    KeychainSvc --> Keychain
    ServerStore --> Disk
    APIClient --> RedmineAPI
    Renderer --> WebKitView
```

**アーキテクチャ統合**:

- **採用パターン**: MVVM + プロトコル抽象化 Service 層（`research.md` 参照）。`structure.md` の組織原則と一致。
- **ドメイン/機能境界**: `Features/` 配下に `ServerManagement` / `ProjectTree` / `IssueViewer` / `WikiViewer` / `LocalFiles` を分離し、機能ごとの変更を局所化（フィーチャーファースト）。横断的な Redmine 連携・Keychain・キャッシュ・レンダリングは `Core/` の共有 Service として提供。
- **既存パターンの保持**: View は表示ロジックのみ、ビジネスロジックは ViewModel/Service へ委譲。外部依存（ネットワーク・永続化・Keychain）はプロトコル経由で抽象化（差し替え可能 = テスト容易）。
- **新規コンポーネントの根拠**: `RedmineAPIClient`（認証・ページネーション集約）、`KeychainService`（要件 1.5）、`CacheStore`（要件 6.2）、`ContentRenderer`（要件 3.2/4.1）は各々が単一責務の新境界を導入する。
- **依存方向（厳守）**: `Types(Models/DTO) → Config(ServerContext) → Service(Redmine/Keychain/Cache/Renderer) → ViewModel → View`。各層は左方向のみを import し、上位（View 方向）への逆依存を禁止する。違反はレビューでエラー扱いとする。

### テクノロジースタック

| Layer | 選択 / バージョン | 機能における役割 | 備考 |
|-------|------------------|------------------|------|
| Frontend / UI | SwiftUI（macOS 最新安定版）, AppKit 補完 | 2 ペインレイアウト、ツリー/タブ/詳細表示、テーマ追従 | HIG 準拠。AppKit は macOS 固有 API 必要時のみ |
| 本文レンダリング | swift-markdown-ui（Markdown）/ WebKit `WKWebView`（Textile） | チケット/Wiki 本文の描画（要件 3.2, 4.1） | Textile は JS 変換 + ダークモード CSS |
| ViewModel / 状態 | Swift Concurrency（`async/await`, `actor`, `@MainActor`） | 非同期通信と UI 更新（要件 6.3） | UI 更新は `@MainActor` |
| Service / 連携 | URLSession ベース `RedmineAPIClient`（actor） | Redmine REST 認証・ページネーション・デコード | `X-Redmine-API-Key` ヘッダー |
| Data / Storage | Security フレームワーク（Keychain）, app-support JSON, インメモリキャッシュ | API キー保存（要件 1.5）、サーバー定義の永続化、取得データのセッションキャッシュ（要件 6.2） | API キーとメタデータを分離保存。キャッシュは永続化せずメモリ保持のみ |
| Infrastructure / Runtime | macOS / Xcode / Swift Package Manager | ビルド・依存管理 | SPM 依存は最小化 |

## ファイル構成計画 (File Structure Plan)

### ディレクトリ構成

```
minedock/
├── minedockApp.swift            # エントリーポイント
├── App/
│   └── AppShellView.swift       # 2ペインレイアウトのシェル、テーマ/ショートカット
├── Features/
│   ├── ServerManagement/        # サーバー登録・接続テスト・切替（要件1）
│   │   ├── ServerSidebarView.swift
│   │   ├── ServerEditView.swift
│   │   └── ServerViewModel.swift
│   ├── ProjectTree/             # プロジェクト/チケット/Wikiツリー（要件2）
│   │   ├── ProjectTreeView.swift
│   │   └── ProjectTreeViewModel.swift
│   ├── IssueViewer/             # チケット閲覧・タブ・フィルタ（要件3）
│   │   ├── IssueTabView.swift
│   │   ├── IssueDetailView.swift
│   │   ├── IssueFilterView.swift
│   │   └── IssueViewModel.swift
│   ├── WikiViewer/              # Wiki閲覧・ナビゲーション（要件4）
│   │   ├── WikiPageView.swift
│   │   └── WikiViewModel.swift
│   └── LocalFiles/              # ローカルファイルツリー（要件2.3, 2.4）
│       ├── LocalFileTreeView.swift
│       └── LocalFileService.swift
└── Core/
    ├── Models/                  # ドメインモデル（Server, Project, Issue, WikiPage…）
    ├── Redmine/
    │   ├── RedmineAPIClient.swift   # actor: 認証/ページネーション/デコード
    │   ├── RedmineService.swift     # Serviceファサード + キャッシュ統合
    │   ├── RedmineDTO.swift         # Codable DTO
    │   └── RedmineMapper.swift      # DTO→ドメイン変換
    ├── Security/
    │   └── KeychainService.swift    # Security直叩きラッパー
    ├── Persistence/
    │   ├── ServerStore.swift        # サーバー定義のJSON永続化
    │   └── CacheStore.swift         # 取得データのキャッシュ（要件6.2）
    └── Rendering/
        ├── ContentRenderer.swift    # プロトコル
        ├── MarkdownRenderer.swift   # ネイティブMarkdown
        └── TextileRenderer.swift    # WKWebViewベース
```

> 各 `Features/<Name>/` は View + ViewModel をペアで持つ同一パターンに従う。`Core/` の各 Service はプロトコルと既定実装を併置し、テスト時に差し替え可能とする。

### 変更ファイル

- 既存ファイルなし（初期セットアップ段階のため新規追加のみ）。`Package.swift` に Markdown レンダリング依存（swift-markdown-ui）を追加する。

## システムフロー (System Flows)

### サーバー登録 → 接続テスト → 保存（要件 1.1, 1.2, 1.5）

```mermaid
sequenceDiagram
    participant U as User
    participant V as ServerEditView
    participant VM as ServerViewModel
    participant API as RedmineAPIClient
    participant KC as KeychainService
    participant ST as ServerStore

    U->>V: 名前 / URL / APIキー / 記法(Markdown|Textile) を入力し保存
    V->>VM: save(serverDraft)
    VM->>API: testConnection(url, apiKey)
    API->>API: GET /users/current.json (X-Redmine-API-Key)
    alt 接続成功
        API-->>VM: success
        VM->>KC: store(apiKey, serverId)
        VM->>ST: upsert(serverMeta)
        VM-->>V: 成功通知
    else 接続失敗
        API-->>VM: failure(error)
        VM-->>V: エラー表示 + 再試行
    end
```

> 接続テストは保存前に必ず実行し、成功時のみ Keychain と ServerStore に永続化する（保存後の不整合を防止）。失敗時は再試行手段を提示（要件 1.4）。

### サーバー切替 → ツリー再構築 → 遅延取得（要件 1.3, 2.1, 2.2, 6.1）

```mermaid
sequenceDiagram
    participant U as User
    participant VM as ProjectTreeViewModel
    participant SVC as RedmineService
    participant CACHE as CacheStore
    participant API as RedmineAPIClient

    U->>VM: サーバー選択
    VM->>SVC: loadProjects(serverContext)
    SVC->>CACHE: lookup(serverId, projects)
    alt キャッシュヒット
        CACHE-->>SVC: cachedProjects
        SVC-->>VM: projects (即時表示)
    else ミス
        SVC->>API: GET /projects.json offset limit
        API-->>SVC: page (total_count)
        SVC->>CACHE: store(serverId, projects)
        SVC-->>VM: projects
    end
    U->>VM: プロジェクト展開
    VM->>SVC: loadIssues + loadWikiIndex (project)
    SVC->>API: ページネーション取得
    SVC-->>VM: issues / wikiPages (List仮想スクロール)
```

## 要件トレーサビリティ (Requirements Traceability)

| Requirement | 概要 | Components | Interfaces | Flows |
|-------------|------|------------|------------|-------|
| 1.1 | 複数サーバー登録 | ServerViewModel, ServerStore, KeychainService | ServerStore, KeychainService | サーバー登録フロー |
| 1.2 | 接続テストと通知 | ServerViewModel, RedmineAPIClient | RedmineService.testConnection | サーバー登録フロー |
| 1.3 | サーバー切替で再構築 | ServerViewModel, ProjectTreeViewModel | RedmineService.loadProjects | サーバー切替フロー |
| 1.4 | 接続失敗時エラー+再試行 | ServerViewModel | AppError | サーバー登録フロー |
| 1.5 | API キーを Keychain 保存 | KeychainService | KeychainService | サーバー登録フロー |
| 1.6 | 記法をサーバー定義として保持 | ServerStore, ServerViewModel, ContentRenderer | ServerStore, ContentRenderer(format) | サーバー登録フロー |
| 2.1 | プロジェクト一覧をツリー表示 | ProjectTreeViewModel | RedmineService.loadProjects | サーバー切替フロー |
| 2.2 | 展開でチケット/Wiki 取得 | ProjectTreeViewModel | RedmineService.loadIssues/loadWikiIndex | サーバー切替フロー |
| 2.3 | Redmine/ローカル タブ切替 | ProjectTreeView, LocalFileTreeView | — | — |
| 2.4 | ローカルファイルツリー | LocalFileService | LocalFileService | — |
| 2.5 | 取得中ローディング表示 | ProjectTreeViewModel | LoadState | サーバー切替フロー |
| 3.1 | チケット詳細表示 | IssueViewModel, IssueDetailView | RedmineService.loadIssueDetail | — |
| 3.2 | 本文記法レンダリング | ContentRenderer, Markdown/TextileRenderer | ContentRenderer | — |
| 3.3 | 複数チケットのタブ表示 | IssueTabView, IssueViewModel | TabState | — |
| 3.4 | 取得失敗時エラー+再読込 | IssueViewModel | AppError | — |
| 3.5 | ステータス/担当者/優先度フィルタ | IssueFilterView, IssueViewModel | RedmineService.loadIssues(filter) | — |
| 4.1 | Wiki レンダリング表示 | WikiViewModel, ContentRenderer | RedmineService.loadWikiPage | — |
| 4.2 | Wiki 内リンクナビゲーション | WikiViewModel, ContentRenderer | ContentRenderer link handling | — |
| 4.3 | 最終更新日時/更新者表示 | WikiViewModel, WikiPageView | RedmineService.loadWikiPage | — |
| 4.4 | 取得失敗時エラー+再読込 | WikiViewModel | AppError | — |
| 5.1 | 2 ペイン構成 | AppShellView | — | — |
| 5.2 | ペインリサイズ | AppShellView | — | — |
| 5.3 | ライト/ダーク追従 | AppShellView, IssueViewModel, WikiViewModel, ContentRenderer | ContentRenderer(theme) | — |
| 5.4 | キーボードショートカット | AppShellView | — | — |
| 5.5 | HIG 準拠ネイティブ UI | 全 View | — | — |
| 6.1 | 仮想スクロール | ProjectTreeViewModel, IssueViewModel | List + pagination | サーバー切替フロー |
| 6.2 | ローカルキャッシュ | CacheStore, RedmineService | CacheStore | サーバー切替フロー |
| 6.3 | 非同期処理 | RedmineAPIClient, 全 Service | async/await actor | 全フロー |
| 6.4 | 起動 3 秒以内 | AppShellView, RedmineService | 遅延ロード | — |

## コンポーネントとインターフェース (Components and Interfaces)

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| KeychainService | Core/Security | API キーのセキュア保存 | 1.5, 1.1 | macOS Keychain (P0) | Service |
| ServerStore | Core/Persistence | サーバー定義の永続化 | 1.1, 1.3 | Disk (P0) | Service, State |
| RedmineAPIClient | Core/Redmine | REST 認証/ページネーション/デコード | 1.2, 2.x, 3.x, 4.x, 6.3 | Redmine API (P0) | Service, API |
| RedmineService | Core/Redmine | API + キャッシュのファサード | 2.x, 3.x, 4.x, 6.1, 6.2 | RedmineAPIClient (P0), CacheStore (P1) | Service |
| CacheStore | Core/Persistence | 取得データのキャッシュ | 6.2 | Disk (P1) | Service, State |
| ContentRenderer | Core/Rendering | 本文記法の描画契約 | 3.2, 4.1, 4.2, 5.3 | WKWebView (P1) | Service |
| ServerViewModel | Features/ServerManagement | サーバー登録/切替の状態管理 | 1.1-1.5 | RedmineService (P0), KeychainService (P0), ServerStore (P0) | State |
| ProjectTreeViewModel | Features/ProjectTree | ツリー構築/遅延取得 | 2.1, 2.2, 2.5, 6.1 | RedmineService (P0) | State |
| IssueViewModel | Features/IssueViewer | チケット詳細/タブ/フィルタ | 3.1-3.5, 6.1 | RedmineService (P0), ContentRenderer (P1) | State |
| WikiViewModel | Features/WikiViewer | Wiki 表示/ナビゲーション | 4.1-4.4 | RedmineService (P0), ContentRenderer (P1) | State |
| LocalFileService | Features/LocalFiles | ローカル FS ブラウズ | 2.4 | FileManager (P1) | Service |
| AppCoordinator | App | フィーチャー VM の所有・UI イベントの配線・テーマファンアウト | 1.3, 2.x, 3.x, 4.x, 5.3 | 全 ViewModel (P0) | State |
| AppShellView | App | 2 ペイン/テーマ/ショートカット | 5.1-5.5, 6.4 | AppCoordinator (P1) | — |

UI/プレゼンテーション専用コンポーネント（`ServerSidebarView`, `IssueDetailView`, `WikiPageView`, `LocalFileTreeView`, `IssueFilterView` 等）は新境界を持たないためサマリ行に集約し、以下では新境界を導入する Service と ViewModel を詳細化する。

> **App 統合の配線規約（`AppCoordinator`）** — UI の操作は **必ず `AppCoordinator` の調停メソッドを経由**して複数 VM へ波及させる。直接 VM の単機能だけを呼ぶと連鎖（ツリー活性化・中央ペイン表示）が漏れる（実装時に実際に発生したため明文化）。
> - サーバー選択 → `selectServer(_:)`：`ServerViewModel` でコンテキスト構築 **＋** `ProjectTreeViewModel.activate`（プロジェクト取得）＋ Issue/Wiki VM へコンテキスト伝搬。
> - ツリーのチケット選択 → `openIssue(_:)`：中央ペインにタブを開き詳細取得。Wiki 選択 → `openWiki(projectIdentifier:title:)`：中央ペインに表示。
> - テーマ変更 → `applyTheme(_:)`：Issue/Wiki 両 VM へファンアウト（要件 5.3）。
> - **SwiftUI の入れ子 ObservableObject 非監視**に注意：中央ペインは `coordinator` 経由ではなく `IssueViewModel`/`WikiViewModel` を直接 `@ObservedObject` するビュー（`CenterContentView`）で監視する。`List`/`DisclosureGroup` 内の行アクションは `onTapGesture` が吸われるため `Button` を用いる。

### Core / Security

#### KeychainService

| Field | Detail |
|-------|--------|
| Intent | API キーを macOS Keychain に保存・取得・削除する |
| Requirements | 1.5, 1.1 |

**責務と制約 (Responsibilities & Constraints)**
- API キーのみを `kSecClassGenericPassword`（`service = bundleId`, `account = serverId`）で保存。
- アクセス制御は `kSecAttrAccessibleAfterFirstUnlock`。
- サーバーメタデータ（名前/URL）は保持しない（ServerStore が所有）。

**依存関係 (Dependencies)**
- Outbound: なし
- External: macOS Security フレームワーク（Keychain） — セキュア保存（P0）

**Contracts**: Service [x]

##### Service Interface
```swift
protocol KeychainService {
    func storeAPIKey(_ apiKey: String, for serverId: ServerID) throws
    func apiKey(for serverId: ServerID) throws -> String?
    func deleteAPIKey(for serverId: ServerID) throws
}
```
- Preconditions: `serverId` は一意。
- Postconditions: `store` 後は同 `serverId` で取得可能。`delete` 後は `nil`。
- Invariants: 平文 API キーは Keychain 外に永続化しない。

**実装メモ**
- Integration: Security 直叩き。`steering` の SPM 最小化に従い外部ラッパー不採用。
- Validation: 重複保存は更新（upsert）として扱う。
- Risks: 自前ラッパーのため単体テストはインメモリ実装で代替。

### Core / Persistence

#### ServerStore

| Field | Detail |
|-------|--------|
| Intent | サーバー定義（名前・URL）の永続化と列挙 |
| Requirements | 1.1, 1.3 |

**責務と制約**
- サーバーメタデータを app-support 内 JSON に保存。API キーは保持しない。
- アクティブサーバー選択状態の永続化。

**依存関係**
- External: FileManager / Disk — JSON 永続化（P0）

**Contracts**: Service [x] / State [x]

##### Service Interface
```swift
protocol ServerStore {
    func servers() throws -> [RedmineServer]
    func upsert(_ server: RedmineServer) throws
    func remove(_ serverId: ServerID) throws
    func setActive(_ serverId: ServerID) throws
    func activeServerId() -> ServerID?
}
```
- Preconditions: `upsert` の `RedmineServer.id` は一意。
- Postconditions: `remove` 時は対応する Keychain 削除を ServerViewModel が連動実行。
- Invariants: API キーは含めない。

##### State Management
- State model: `RedmineServer { id, name, baseURL, contentFormat }` のコレクション + activeId。`contentFormat`（markdown / textile）はサーバー登録時にユーザーが選択（要件 1.1 の入力項目）。
- Persistence: app-support JSON（`contentFormat` を含む。API キーは含めない）。
- Concurrency: 書き込みは直列化（actor または DispatchQueue）。

#### CacheStore

| Field | Detail |
|-------|--------|
| Intent | Redmine から取得したデータのインメモリ・セッションキャッシュ（読み取り高速化） |
| Requirements | 6.2 |

**責務と制約**
- `serverId` 単位でプロジェクト/チケット/Wiki をメモリ上にキャッシュ（サーバー間でキー分離）。
- **キャッシュ方針（確定）**: セッション中の表示高速化のみを目的とし、**ディスク永続化は行わない**。アプリ再起動時はクリア（起動高速化やオフライン閲覧は非ゴール）。
- **TTL**: デフォルト TTL は短め（目安 5 分程度）。TTL 超過後の再表示は API から再取得し最新性を担保。
- **サーバー切替時**: 非アクティブサーバーのキャッシュはメモリ保持コストを避けるため破棄（再選択時は再取得）。アクティブ `serverId` 配下のみ保持。
- **手動リフレッシュ**: ユーザー起点の再読込（要件 3.4 / 4.4 の再読込ボタンと共有）で該当キーを即時失効。

**依存関係**
- External: in-memory ストア（プロセス内）— 高速層（P1）

**Contracts**: Service [x] / State [x]

##### Service Interface
```swift
protocol CacheStore {
    func value<T: Codable>(_ type: T.Type, key: CacheKey) -> T?
    func store<T: Codable>(_ value: T, key: CacheKey, ttl: TimeInterval)
    func invalidate(key: CacheKey)
    func invalidateAll(serverId: ServerID)
}
```
- Preconditions: `CacheKey` は `serverId` を含み衝突しない。
- Postconditions: TTL 超過後 `value` は `nil`。
- Invariants: サーバー削除・切替時は当該 `serverId` を全失効。値はプロセス外に永続化しない。

**実装メモ**
- Integration: RedmineService がリード/ライトスルーで利用。`store` の `ttl` 既定は短め（目安 5 分）。
- Concurrency: メモリ辞書への並行アクセスは `actor` で直列化。
- Failure handling: メモリのみのため I/O 失敗の経路はなく、ミス時は常に API へフォールバック。

### Core / Redmine

#### RedmineAPIClient

| Field | Detail |
|-------|--------|
| Intent | Redmine REST への認証付きアクセス、ページネーション、デコードを集約 |
| Requirements | 1.2, 2.1, 2.2, 3.1, 3.5, 4.1, 4.3, 6.3 |

**責務と制約**
- `X-Redmine-API-Key` ヘッダーを注入。`offset/limit`（最大 100）でページ取得し `total_count` を返す。
- DTO（Codable）でデコードし、ドメイン変換は `RedmineMapper` に委譲。
- `actor` として非同期処理を直列・安全に実行（要件 6.3）。

**依存関係**
- Inbound: RedmineService — 連携要求（P0）
- External: Redmine REST API — データ供給（P0）

**Contracts**: Service [x] / API [x]

##### Service Interface
```swift
actor RedmineAPIClient {
    init(context: RedmineServerContext, session: URLSession)

    func currentUser() async throws -> RedmineUserDTO            // 接続テスト
    func projects(page: PageRequest) async throws -> Page<ProjectDTO>
    func issues(filter: IssueFilter, page: PageRequest) async throws -> Page<IssueDTO>
    func issue(id: Int, include: [IssueInclude]) async throws -> IssueDTO
    func wikiIndex(projectId: String) async throws -> [WikiPageSummaryDTO]
    func wikiPage(projectId: String, title: String) async throws -> WikiPageDTO
    func issueStatuses() async throws -> [IssueStatusDTO]
    func memberships(projectId: String) async throws -> [MembershipDTO]
}
```
- Preconditions: `context` に有効な baseURL と API キーが設定済み。
- Postconditions: 失敗時は `AppError`（discriminated）を throw。
- Invariants: 認証情報はクエリ文字列に露出させずヘッダーで送信。

##### API Contract
| Method | Endpoint | Request | Response | Errors |
|--------|----------|---------|----------|--------|
| GET | /users/current.json | header(API key) | RedmineUserDTO | 401, 403, timeout |
| GET | /projects.json | offset, limit | Page(ProjectDTO) | 401, 500, timeout |
| GET | /issues.json | status_id, assigned_to_id, priority_id, project_id, offset, limit | Page(IssueDTO) | 401, 422, 500 |
| GET | /issues/:id.json | include=journals,attachments,children,relations | IssueDTO | 401, 404, 500 |
| GET | /projects/:id/wiki/index.json | — | WikiPageSummaryDTO list | 401, 404 |
| GET | /projects/:id/wiki/:title.json | include=attachments | WikiPageDTO | 401, 404 |
| GET | /issue_statuses.json | — | IssueStatusDTO list | 401 |
| GET | /projects/:id/memberships.json | offset, limit | MembershipDTO list | 401, 404 |

**実装メモ**
- Integration: フィルタはサーバーサイド（クエリパラメータ）で適用し全件ロードを回避（要件 3.5 / 6.1）。
- Validation: Wiki API は Alpha のためオプショナルデコードで欠落フィールドに耐性を持たせる。
- Risks: Redmine 側レート制限に対しリトライ/バックオフを用意（`research.md`）。

#### RedmineService

| Field | Detail |
|-------|--------|
| Intent | APIClient とキャッシュを束ねる Service ファサード |
| Requirements | 2.1, 2.2, 3.1, 3.5, 4.1, 4.3, 6.1, 6.2 |

**責務と制約**
- リード/ライトスルーキャッシュで取得（キャッシュヒット時は即時返却、ミス時に API 取得）。
- ページネーションの集約と、ドメインモデル（DTO ではない）の供給。
- サーバーコンテキスト差し替え（切替）の起点。

**依存関係**
- Inbound: 各 ViewModel — データ要求（P0）
- Outbound: RedmineAPIClient（P0）, CacheStore（P1）, RedmineMapper（P1）

**Contracts**: Service [x]

##### Service Interface
```swift
protocol RedmineService {
    func testConnection(baseURL: URL, apiKey: String) async -> Result<RedmineUser, AppError>
    func loadProjects(_ ctx: RedmineServerContext) async -> Result<[Project], AppError>
    func loadIssues(_ ctx: RedmineServerContext, filter: IssueFilter, page: PageRequest) async -> Result<Page<Issue>, AppError>
    func loadIssueDetail(_ ctx: RedmineServerContext, id: Int) async -> Result<Issue, AppError>
    func loadWikiIndex(_ ctx: RedmineServerContext, projectId: String) async -> Result<[WikiPageSummary], AppError>
    func loadWikiPage(_ ctx: RedmineServerContext, projectId: String, title: String) async -> Result<WikiPage, AppError>
    func loadFilterMetadata(_ ctx: RedmineServerContext, projectId: String) async -> Result<IssueFilterMetadata, AppError>
}
```
- Preconditions: `ctx` は ServerStore + KeychainService から構築済み。
- Postconditions: 成功時はドメインモデルを返し、キャッシュに格納。
- Invariants: ViewModel に DTO を漏らさない。

**実装メモ**
- Integration: `RedmineServerContext` 切替でキャッシュキーが分離されるため、サーバー間のデータ混在は発生しない。切替時は非アクティブ `serverId` のキャッシュを破棄（インメモリ・セッションキャッシュ方針）。
- Cache policy: セッション中のメモリキャッシュのみ（永続化なし）。既定 TTL は短め（目安 5 分）、手動リフレッシュで即時失効。

### Core / Rendering

#### ContentRenderer

| Field | Detail |
|-------|--------|
| Intent | チケット/Wiki 本文を記法に応じてレンダリングする契約 |
| Requirements | 3.2, 4.1, 4.2, 5.3 |

**責務と制約**
- 入力（生テキスト + 記法種別）からレンダリング結果を生成する。**Markdown は生テキストをそのまま `.markdown` で返し、見出し/箇条書き/コード/引用/表などのブロック要素は View 層（MarkdownUI）が本格描画する**。`Text(AttributedString)` はブロック要素を視覚化できずフラットになるため採用しない（実装時に判明）。Textile は WKWebView 用 HTML（`.html`）を返す。
- 記法種別（`ContentFormat`）は**アクティブサーバーの `contentFormat`（登録時にユーザー指定）**を `RedmineServerContext` 経由で呼び出し側が供給する。チケット/Wiki 個別 JSON には通常含まれないため API 由来の判定には依存しない。値が未設定/不明な場合のみプレーン整形（`.attributed`）へフォールバック。
- リンククリックのナビゲーションイベントを呼び出し側へ通知（要件 4.2、Textile=WKWebView 経路）。
- **ライト/ダークモード追従（要件 5.3）**: 経路で追従方式が異なる。
  - **Markdown**: MarkdownUI が SwiftUI 環境（`colorScheme`）で**自動追従**するため、`render` の出力（生テキスト）はテーマ非依存。
  - **Textile**: WKWebView へ注入する CSS をテーマで切替えるため、テーマ変更時の**明示的な再 `render` が必要**。
  - ViewModel が `colorScheme` の変化を観測し、開いている全タブ/Wiki に対し両 ViewModel へファンアウトして再 `render` する（`AppCoordinator.applyTheme`）。Markdown 側の再 render は実質ノーオペだが、片側のみ追従する不整合を防ぐため同一トリガーで両経路を回す。

**依存関係**
- External: MarkdownUI（swift-markdown-ui, Markdown 経路の View 描画）, WebKit `WKWebView`（Textile 経路, P1）

**Contracts**: Service [x]

##### Service Interface
```swift
enum ContentFormat { case markdown, textile }

protocol ContentRenderer {
    func render(_ raw: String, format: ContentFormat, theme: AppTheme) -> RenderedContent
}

enum RenderedContent {
    case markdown(String)                    // 生 Markdown -> View 層で MarkdownUI 描画
    case attributed(AttributedString)        // プレーン整形フォールバック
    case html(String)                        // Textile -> WKWebView
}
```
- Preconditions: `format` はアクティブサーバーの `contentFormat`（登録時にユーザー指定）から供給済み。
- Postconditions: Markdown は `.markdown`（生テキスト、テーマ非依存）、Textile は `.html`（テーマ別 CSS 込み）を返す。
- Invariants: 未対応/不明記法はプレーン整形（`.attributed`）にフォールバック。

**実装メモ**
- Integration: `MarkdownRenderer`（生 Markdown を `.markdown` で渡す）+ View 層の MarkdownUI `Markdown` ビュー / `TextileRenderer`（WKWebView + ローカル変換 + ダークモード CSS）の 2 経路。
- Theme: テーマ変更観測→開いているコンテンツの再描画は ViewModel/Coordinator の責務（`AppCoordinator.applyTheme` が両 VM へファンアウト）。Markdown は環境追従、Textile は注入 CSS をテーマで切替。
- Validation: WKWebView のリンクは `decidePolicyFor` で捕捉しナビゲーション通知。
- Risks: Markdown のリッチ描画品質は MarkdownUI 既定テーマ（環境追従）に依存。Textile→HTML 変換とテーマ CSS は実機検証。

### Features（ViewModel）

#### ServerViewModel / ProjectTreeViewModel / IssueViewModel / WikiViewModel

| Field | Detail |
|-------|--------|
| Intent | 各機能の状態管理と Service 呼び出し（`@MainActor`, `ObservableObject`） |
| Requirements | 1.1-1.5 / 2.1,2.2,2.5,6.1 / 3.1-3.5,6.1 / 4.1-4.4 |

**責務と制約（共通）**
- View に依存しない（テスト可能）。Service はプロトコル経由で注入（差し替え可能）。
- 共通の `LoadState`（idle/loading/loaded/error）でローディング（要件 2.5）とエラー+再試行（要件 1.4, 3.4, 4.4）を表現。

**依存関係（共通）**
- Outbound: RedmineService（P0）。ServerViewModel は加えて KeychainService / ServerStore（P0）。IssueViewModel / WikiViewModel は ContentRenderer（P1）。

**Contracts**: State [x]

##### State Management
```swift
enum LoadState<T> { case idle, loading, loaded(T), error(AppError) }

@MainActor final class IssueViewModel: ObservableObject {
    @Published var openTabs: [IssueTab]
    @Published var activeTabId: IssueTab.ID?
    @Published var filter: IssueFilter
    @Published var listState: LoadState<Page<Issue>>
    func loadNextPageIfNeeded(current: Issue) async  // ページネーション(6.1)
    func openIssue(_ id: Int) async                  // タブ追加(3.3)
    func applyFilter(_ filter: IssueFilter) async    // サーバーサイドフィルタ(3.5)
}
```
- 状態モデル: タブ集合（要件 3.3）、フィルタ、ページ化リスト。
- 永続化/一貫性: 一覧データはキャッシュ経由、タブは ViewModel メモリ保持。
- 並行性: 取得は `async`、UI 更新は `@MainActor`。

**実装メモ（共通）**
- Integration: ViewModel は `RedmineServerContext` をアクティブサーバーから構築して Service へ渡す。
- Validation: 取得失敗は `LoadState.error` に集約し View で再試行ボタンを提示。
- Risks: タブ多数時のメモリ管理（非アクティブタブの本文解放）は実装時に調整。

## データモデル (Data Models)

### ドメインモデル (Domain Model)

```mermaid
erDiagram
    RedmineServer ||--o{ Project : has
    Project ||--o{ Issue : contains
    Project ||--o{ WikiPage : contains
    Issue ||--o{ Journal : has
    Issue }o--|| IssueStatus : has
    Issue }o--o| User : assignedTo

    RedmineServer {
        ServerID id
        string name
        URL baseURL
        ContentFormat contentFormat
    }
    Project {
        string identifier
        int id
        string name
        int parentId
    }
    Issue {
        int id
        string subject
        string description
        date dueDate
    }
    WikiPage {
        string title
        string text
        date updatedOn
        string author
    }
```

- 集約ルート: `RedmineServer`（接続境界）、`Project`（チケット/Wiki の所属境界）。
- 値オブジェクト: `ServerID`, `IssueFilter`, `PageRequest`, `RedmineServerContext`。
- **記法種別の所在**: `ContentFormat` はチケット/Wiki 個別ではなく `RedmineServer.contentFormat`（サーバー単位、登録時にユーザー指定）が保持する。Redmine の text_formatting はインスタンス全体設定であり個別 JSON に含まれないため、本文描画時は `RedmineServerContext.contentFormat` を `ContentRenderer` へ渡す。
- 不変条件: `RedmineServerContext` は `RedmineServer`（メタ + contentFormat）+ Keychain 由来の API キーから実行時に構築し、永続層には API キーを混在させない。

### 論理データモデル (Logical Data Model)

- **永続化対象**:
  - サーバー定義（`RedmineServer { id, name, baseURL, contentFormat }` 配列 + activeId）→ app-support JSON（ServerStore）。
  - API キー → Keychain（`service=bundleId`, `account=serverId`）。
- **非永続（セッションのみ）**:
  - キャッシュ（projects/issues/wiki）→ **in-memory のみ**、キーに `serverId` を含む（CacheStore）。ディスクには書き込まず、アプリ終了・サーバー切替で破棄。
- **参照整合性**: サーバー削除時は ServerStore・Keychain・CacheStore（メモリ）の当該 `serverId` を連動削除（ServerViewModel が調停）。
- **時相**: キャッシュは短め TTL（目安 5 分）を持ち、超過後は API 再取得。手動リフレッシュで即時失効。永続的な世代管理は持たない。

### データ契約と統合 (Data Contracts & Integration)

- **API データ転送**: Redmine REST から JSON を取得。DTO（Codable）で受領し、`RedmineMapper` でドメインモデルへ変換。`total_count/offset/limit` を `Page<T>` に集約。
- **シリアライズ形式**: JSON（`Accept: application/json`、`Content-Type` 不要の GET のみ）。
- **互換性**: Wiki/Status/Tracker など Alpha リソースは欠落フィールドをオプショナル化し前方互換を確保。

## エラーハンドリング (Error Handling)

### エラー戦略 (Error Strategy)

全ネットワーク/永続化エラーを単一の discriminated な `AppError` に正規化し、ViewModel の `LoadState.error` に集約する。View はエラー種別に応じたメッセージと再試行/再読み込み手段を提示する（要件 1.4, 3.4, 4.4）。

```swift
enum AppError: Error, Equatable {
    case unauthorized            // 401/403: API キー無効
    case notFound                // 404: リソース欠落
    case validation(String)      // 422: フィルタ等の不正
    case network(String)         // タイムアウト/接続不可
    case server(Int)             // 5xx
    case decoding(String)        // DTO デコード失敗
    case keychain(String)        // Keychain 操作失敗
    case unknown(String)
}
```

### エラーカテゴリと対応

- **ユーザー/認証 (401/403)**: API キー無効 → サーバー設定の再確認導線（要件 1.4）。
- **見つからない (404)**: Wiki/チケット欠落 → 中央エリアにメッセージ + 再読み込み（要件 3.4, 4.4）。
- **検証 (422)**: 不正フィルタ → フィルタ条件の説明と再設定導線（要件 3.5）。
- **システム (5xx/timeout)**: グレースフルデグレード（キャッシュ表示があれば維持）+ 再試行。
- **Keychain 失敗**: 保存失敗時は接続テスト成功でも永続化をロールバックし、ユーザーに通知。

### モニタリング (Monitoring)

- 構造化ログ（`os.Logger`、カテゴリ: network / cache / keychain / render）で API レイテンシとエラーを記録。機密値（API キー）はログ出力しない。

## テスト戦略 (Testing Strategy)

### ユニットテスト (Unit Tests)
- `KeychainService`: 保存→取得→削除のラウンドトリップ（インメモリ実装で代替）。
- `RedmineMapper`: DTO→ドメイン変換（Alpha フィールド欠落含む）。
- `RedmineAPIClient`: `X-Redmine-API-Key` ヘッダー注入とページネーション（`offset/limit` 計算、`total_count` 解釈）。
- `IssueViewModel.applyFilter`: フィルタがサーバーサイドクエリへ正しく変換される。
- `CacheStore`: TTL 失効、サーバー単位の全失効、サーバー切替時の非アクティブ `serverId` 破棄（インメモリ）。
- `ContentRenderer`: サーバー指定 `contentFormat` に応じた経路選択（Markdown→`attributed` / Textile→`html`）と、`theme` 変更時に結果が再生成されること。

### 統合テスト (Integration Tests)
- サーバー登録フロー: 接続テスト成功→Keychain/ServerStore 永続化、失敗→ロールバック（要件 1.2, 1.5）。
- サーバー切替: アクティブコンテキスト再構築でツリー/コンテンツがキャッシュ分離して切り替わる（要件 1.3, 6.2）。
- チケット取得: キャッシュヒット/ミスの両経路（モック URLProtocol 利用）。

### E2E / UI テスト (UI Tests)
- 2 ペインのリサイズとライト/ダーク切替の追従。切替時に**開いているチケット/Wiki タブが再描画されテーマに追従**すること（要件 5.2, 5.3）。
- チケットを複数タブで開き切り替える（要件 3.3）。
- Wiki 内リンクをクリックして関連ページへ遷移（要件 4.2）。

### パフォーマンステスト (Performance)
- 大量チケット一覧の `List` 仮想スクロールでメモリ/スクロール性能を測定（要件 6.1）。
- 起動からメインウィンドウ表示まで 3 秒以内（要件 6.4）。
- ネットワーク進行中に UI がフリーズしない（要件 6.3）。

## セキュリティ考慮事項 (Security Considerations)

- **資格情報の保護**: API キーは Keychain（`kSecAttrAccessibleAfterFirstUnlock`）のみに保存。URL クエリ・ログ・キャッシュ・JSON 永続化に平文 API キーを残さない。
- **転送**: baseURL は HTTPS を推奨し、接続テスト時に非 HTTPS を警告。
- **WKWebView（Textile）**: ローカル変換に限定し、外部スクリプト実行を抑止する CSP/サンドボックス設定で XSS を緩和。
- **削除時のクリーンアップ**: サーバー削除で Keychain・キャッシュの当該データを完全削除。

## パフォーマンスとスケーラビリティ (Performance & Scalability)

- **目標**: 起動 3 秒以内（6.4）、大量データのスムーズ表示（6.1）。
- **手法**: サーバーサイドフィルタ + ページネーションで取得量を最小化。`List` のセル再利用 + キャッシュ（6.2）で再表示を高速化。起動時の重い全件取得は遅延・非同期実行し UI シェルを先行表示。
- **並行性**: 全 I/O を `async/await` + `actor` で実行、UI 更新は `@MainActor`（6.3）。
