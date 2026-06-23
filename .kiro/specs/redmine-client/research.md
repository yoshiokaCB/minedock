# リサーチ・設計判断ログ

## サマリー

- **機能 (Feature)**: `redmine-client`
- **ディスカバリ範囲 (Discovery Scope)**: New Feature（グリーンフィールドの macOS ネイティブアプリ + 外部 REST API 連携を含む Complex Integration）
- **実施プロセス**: Full Discovery（`design-discovery-full.md`）
- **主要な発見 (Key Findings)**:
  - Redmine REST API は API キー認証（`X-Redmine-API-Key` ヘッダー推奨）をサポートし、`projects.json` / `issues.json` / `wiki_pages.json` などのリソースを JSON で提供する。`limit`（最大 100、デフォルト 25）と `offset` によるページネーションが必須。
  - Wiki ページ API はサーバー設定に応じて **Textile または Markdown の生テキスト**を返す（HTML ではない）。Swift には成熟した Textile パーサが存在しないため、レンダリング方式の分岐設計が必要。
  - macOS Keychain（Security フレームワーク, `kSecClassGenericPassword`）に API キーを保存するのが標準。`steering/tech.md` が SPM 依存の最小化を志向するため、薄いラッパーを自前実装し外部ライブラリを避ける。
  - 大量チケット/Wiki の仮想スクロールは SwiftUI 標準 `List`（セル再利用あり）+ ページネーション（`onAppear` トリガ）で要件 6.1 を満たせる。`LazyVStack` はメモリ解放されないため大量データには `List` を採用。

## リサーチログ

### Redmine REST API のリソースと認証

- **Context**: 要件 1〜4 が Redmine REST API への依存を中心に据えるため、利用可能なエンドポイント・認証方式・データ取得方法を確定する必要があった。
- **参照ソース (Sources Consulted)**:
  - [Redmine REST API (公式 Wiki)](https://www.redmine.org/projects/redmine/wiki/Rest_api)
  - [Rest Projects](https://www.redmine.org/projects/redmine/wiki/rest_projects)
  - [Rest Issues](https://www.redmine.org/projects/redmine/wiki/rest_issues)
  - [Wiki API](https://redmine-redmine.mintlify.app/developer/rest-api-wiki)
- **Findings**:
  - 認証は 3 方式: HTTP Basic / クエリパラメータ `?key=` / `X-Redmine-API-Key` ヘッダー（v1.1.0 以降）。ヘッダー方式が推奨（URL ログに残らない）。
  - 主要リソース（JSON URL / 安定度）:
    - `/projects.json`（Stable, v1.0）
    - `/issues.json`（Stable, v1.0、`include=journals,attachments,children,relations`）
    - `/issues/:id.json`（チケット詳細 + ジャーナル/コメント）
    - `/projects/:id/wiki/index.json`（Wiki ページ一覧, Alpha）
    - `/projects/:id/wiki/:title.json`（Wiki ページ本文 + `include=attachments`, Alpha）
    - `/issue_statuses.json`, `/trackers.json`, `/memberships.json`（Alpha、フィルタ用メタデータ）
  - ページネーション: `offset` / `limit`（デフォルト 25 / 最大 100）/ `page`。レスポンス先頭に `total_count`, `offset`, `limit` を含む。
  - フィルタ: チケットは `status_id`, `assigned_to_id`, `priority_id`, `project_id` 等のクエリパラメータでサーバーサイドフィルタ可能（要件 3.5 に直結）。
- **Implications**:
  - HTTP クライアント層は API キーをヘッダー注入し、`offset/limit` を抽象化したページネーション付き取得 API を提供する。
  - フィルタはサーバーサイド（クエリパラメータ）で実行し、クライアント側でのフルロードを避ける（要件 6.1 と整合）。
  - Wiki API は Alpha 表記だが v2.2 以降で実運用されており、本機能の閲覧用途では十分に安定。

### Wiki / チケット本文のフォーマットとレンダリング

- **Context**: 要件 3.2 / 4.1 が Textile または Markdown 記法のレンダリング表示を要求。Swift でのレンダリング手段を確定する必要があった。
- **参照ソース**:
  - [RedmineWikiFormatting (Textile)](https://www.redmine.org/help/en/wiki_syntax_detailed_textile.html)
  - [swift-markdown (swiftlang)](https://github.com/swiftlang/swift-markdown)
  - [swift-markdown-ui (gonzalezreal)](https://github.com/gonzalezreal/swift-markdown-ui)
  - [Down (cmark)](https://github.com/johnxnguyen/Down)
- **Findings**:
  - Redmine の `*_formatting` 設定により本文は Textile（既定の旧来設定）か Markdown（CommonMark）として保存・返却される。API は HTML へ変換せず生テキストを返す。
  - Markdown: `AttributedString(markdown:)` はインライン要素（太字/リンク等）のみで、**`Text(AttributedString)` は見出し/箇条書き/コードブロック等のブロック要素を視覚化せずフラットになる**（実装時に確認）。`swift-markdown-ui`（`Markdown` ビュー）はブロック要素を本格描画でき、既定テーマは `colorScheme` に自動追従する。
  - Textile: 成熟した Swift ネイティブパーサは存在しない。実用解は (a) `WKWebView` 上で JS の Textile→HTML 変換ライブラリを使う、(b) 簡易変換を自前実装、(c) フォールバックとして整形済みプレーンテキスト表示。
- **Implications**:
  - レンダリングを `ContentRenderer` プロトコルで抽象化し、`MarkdownRenderer`（生 Markdown を `.markdown` で渡し View 層 MarkdownUI が描画）と `TextileRenderer`（WKWebView ベース）の 2 経路に分岐。
  - **判定方針（確定）**: `*_formatting` はインスタンス全体設定で個別 JSON に含まれないため、記法種別は**サーバー登録時にユーザーが指定**し `RedmineServer.contentFormat` に保持する（要件 1.1 の入力項目に追加）。API 由来の自動判定やヒューリスティックには依存せず、不明時のみプレーン整形へフォールバック。
  - 初期実装では Markdown を第一級サポートとし、Textile は WKWebView 経由でレンダリング。リンククリックのナビゲーション（要件 4.2）も WKWebView/AttributedString のリンクハンドリングで実現。

### API キーのセキュアストレージ（Keychain）

- **Context**: 要件 1.5 が接続情報を macOS Keychain に保存することを要求。
- **参照ソース**:
  - [Apple Security / Keychain Services](https://developer.apple.com/documentation/security/keychain_services)
  - [KeychainAccess](https://github.com/kishikawakatsumi/KeychainAccess)
  - [macOS Keychain Tutorial — Store API Keys](https://noboxdev.com/blog/macos-keychain-tutorial-for-developers)
- **Findings**:
  - API キーは小さい機密データであり `kSecClassGenericPassword` での保存が適切。アクセス制御は `kSecAttrAccessibleAfterFirstUnlock`（バックグラウンド処理を阻害せず、ロック中常時アクセス可の `Always` より安全）を推奨。
  - サーバーのメタデータ（名前・URL）は機密性が低く、`UserDefaults` または app-support 内 JSON に保存し、Keychain には API キーのみを `service=bundleId, account=serverId` で格納する分離設計が一般的。
  - 外部ラッパー（KeychainAccess 等）は便利だが、`steering/tech.md` の「SPM 依存最小化」方針に従い、薄い自前 `KeychainService` を Security フレームワーク直叩きで実装する。
- **Implications**:
  - `KeychainService` プロトコルで抽象化（テスト時はインメモリ実装に差し替え可能、`structure.md` の「外部依存はプロトコル経由で抽象化」に準拠）。
  - サーバー定義（名前/URL）と API キーを分離保存。API キーは `serverId` をキーとして Keychain に格納。

### 大量データの仮想スクロールと非同期処理

- **Context**: 要件 6.1（仮想スクロール）、6.3（Swift Concurrency 非同期）、6.4（起動 3 秒以内）。
- **参照ソース**:
  - [List or LazyVStack (Fatbobman)](https://fatbobman.com/en/posts/list-or-lazyvstack/)
  - [Demystifying SwiftUI List Responsiveness](https://fatbobman.com/en/posts/optimize_the_response_efficiency_of_list/)
- **Findings**:
  - SwiftUI `List` は UITableView 同様のセル再利用を行い、オフスクリーンビューを破棄するため大量データに適する。`LazyVStack` は表示済みビューをメモリに保持し続けるため大量データには不利。
  - リモートデータはページネーション（`onAppear` で末尾近接時に次ページ取得）と組み合わせるのが定石。
  - 全ネットワーク I/O は `async/await` + `actor` で実行し、`@MainActor` で UI 更新する（`steering/tech.md` 準拠）。
- **Implications**:
  - 一覧表示は `List` + ページネーション。取得済みデータはローカルキャッシュ（要件 6.2）し再表示を高速化。
  - **キャッシュ方針（確定）**: セッション中の表示高速化のみを目的とした **in-memory のみ**で実装（ディスク永続化なし）。短め TTL（目安 5 分）、サーバー切替時は非アクティブ分を破棄。初回起動の重い処理（全プロジェクト取得）は遅延・非同期化し 3 秒以内の起動を担保（要件 6.4）。オフライン閲覧・起動高速化は非ゴール。

## アーキテクチャパターン評価

| Option | 説明 | 強み | リスク / 制約 | Notes |
|--------|------|------|----------------|-------|
| MVVM + Service 層 | SwiftUI View / ViewModel / プロトコル抽象化された Service | steering の structure.md に明記された方針と一致、テスト容易、SwiftUI と親和性高 | レイヤ規律をチームで徹底する必要 | **採用**。`structure.md` の「View→ViewModel→Service」「外部依存はプロトコル抽象化」と完全整合 |
| Clean Architecture (UseCase 層追加) | UseCase/Interactor を明示的に分離 | 大規模化に強い | 閲覧専用の現スコープには過剰、ボイラープレート増 | 却下（Simplification 観点で不要な抽象）|
| TCA (The Composable Architecture) | 単方向データフロー FW | 状態管理が厳格 | 外部依存追加、学習コスト、steering の SPM 最小化に反する | 却下 |

## 設計判断 (Design Decisions)

### Decision: MVVM + プロトコル抽象化 Service 層を採用

- **Context**: macOS ネイティブ閲覧アプリで、テスト容易性と steering 整合が求められる。
- **検討した代替案**:
  1. Clean Architecture（UseCase 層追加）— 現スコープには過剰。
  2. TCA — 外部依存と学習コストが steering 方針に反する。
- **採用アプローチ**: SwiftUI `View` → `ViewModel`（`@MainActor`, `ObservableObject`）→ `Service`（プロトコル抽象）→ `RedmineAPIClient` / `KeychainService` / `CacheStore`。
- **Rationale**: `structure.md` の組織原則とそのまま一致し、依存方向（Types → Config → Repository/Service → ViewModel → View）を自然に強制できる。
- **Trade-offs**: ViewModel と Service の責務分離を明確に保つ規律が必要。
- **Follow-up**: ViewModel が View に依存しないこと、Service がプロトコル経由であることをレビューで担保。

### Decision: Redmine REST 連携は専用 `RedmineAPIClient` に集約し DTO とドメインモデルを分離

- **Context**: 複数サーバー・複数リソース（projects/issues/wiki）・ページネーション・フィルタを扱う。
- **検討した代替案**:
  1. 各 ViewModel から直接 URLSession を叩く — 重複・テスト困難。
  2. リソースごとに別クライアント — 認証/ページネーションの重複。
- **採用アプローチ**: 単一の `RedmineAPIClient`（`actor`）が `X-Redmine-API-Key` 注入、ページネーション、デコードを担当。レスポンスは DTO（Codable）で受け、Mapper でドメインモデルへ変換。
- **Rationale**: 認証・ページネーション・エラー処理を一箇所に集約し、要件 1〜4 を横断的に満たす。サーバー切替は `RedmineServerContext` の差し替えで実現。
- **Trade-offs**: DTO とドメインモデルの二重定義コスト。Redmine API のバージョン差異吸収のためには許容。
- **Follow-up**: Wiki API（Alpha）のフィールド差異を実機検証。

### Decision: 本文レンダリングを `ContentRenderer` で抽象化（Markdown ネイティブ / Textile は WKWebView）

- **Context**: 要件 3.2 / 4.1 が Textile または Markdown のレンダリングを要求するが、Swift に成熟 Textile パーサがない。
- **検討した代替案**:
  1. 全文 WKWebView でレンダリング — Markdown でもネイティブ表現を捨てることになる。
  2. Textile を自前パーサ実装 — コスト大・保守困難。
- **採用アプローチ（確定）**: `ContentRenderer` プロトコル + `MarkdownRenderer`（生 Markdown を `.markdown(String)` で返し、**View 層の MarkdownUI `Markdown` ビューで描画**）と `TextileRenderer`（WKWebView + ローカル変換 + テーマ別 CSS）。フォーマットはサーバー登録時のユーザー指定で判定（[[Decision: API キーは Keychain]] 周辺の contentFormat 方針）。
- **Rationale**: `Text(AttributedString)` ではブロック要素がフラットになるため、Markdown は MarkdownUI でブロック描画する。Textile は WKWebView で確実にレンダリング。リンクナビゲーション（4.2）は WKWebView の `decidePolicyFor` でハンドリング。
- **Trade-offs**: 描画が View 層に寄るため `render` の出力（`.markdown`）はテーマ非依存になり、テーマ追従は Markdown=環境（`colorScheme`）自動 / Textile=明示的な CSS 再描画、と経路で分かれる。
- **確定事項（実装後）**: テーマ変更時は `AppCoordinator.applyTheme` が Issue/Wiki 両 VM へファンアウトして再描画をトリガ（Textile の CSS 切替に必須、Markdown は環境追従のため実質ノーオペだが両経路を同一トリガで回す）。

### Decision: API キーは Keychain、サーバーメタデータは app-support JSON に分離保存

- **Context**: 要件 1.5（Keychain 保存）と複数サーバー管理。
- **採用アプローチ**: `KeychainService`（Security フレームワーク直叩き、`kSecClassGenericPassword`, `kSecAttrAccessibleAfterFirstUnlock`）に API キーのみ格納。サーバー名/URL は `ServerStore`（JSON）で管理。
- **Rationale**: 機密データを最小化して Keychain に保存、メタデータは扱いやすい JSON に。steering の SPM 最小化に従い外部 Keychain ラッパーは不採用。
- **Trade-offs**: 自前実装の Keychain ラッパーに対する単体テストが必要。
- **Follow-up**: 接続テスト失敗時の API キー保存ロールバック方針を実装で確認。

### Decision: 一覧は SwiftUI `List` + ページネーション、取得データはキャッシュ

- **Context**: 要件 6.1（仮想スクロール）、6.2（キャッシュ）、6.4（起動 3 秒）。
- **採用アプローチ**: 一覧表示は `List`（セル再利用）。末尾近接で次ページを `async` 取得。取得結果は `CacheStore`（**in-memory のみ・セッションキャッシュ**）に保存。起動時は重い全件取得を遅延実行。
- **Rationale**: `List` は大量データでメモリ効率が良く、ページネーションでフルロードを回避。キャッシュで再表示を高速化。
- **Trade-offs**: セッションキャッシュのため再起動後は再取得が発生するが、永続化に伴う整合・失効の複雑さを回避できる。
- **決定事項（確定）**: in-memory のみ／短め TTL（目安 5 分）／サーバー切替時は非アクティブ `serverId` を破棄／手動リフレッシュで即時失効。キャッシュキーは `serverId` を含めサーバー間分離。

## リスクと緩和策 (Risks & Mitigations)

- **Wiki API が Alpha 安定度** — 閲覧用途に限定し、フィールド欠落に耐えるデコード（オプショナル）と実機検証で緩和。
- **Textile レンダリングの品質/テーマ追従** — WKWebView + ダークモード対応 CSS、未対応記法はプレーン表示フォールバック。テーマ切替時は ViewModel が `colorScheme` を観測し、開いている全タブ/Wiki を再 `render`（Markdown・Textile 双方を同一トリガーで再描画）して片側のみ追従する不整合を防ぐ（要件 5.3）。
- **大量データ/レート制限** — サーバーサイドフィルタ + ページネーション + キャッシュで API 呼び出しを最小化。Redmine 側のレート制限に対しリトライ/バックオフを用意。
- **複数サーバーの認証情報混在** — Keychain のキーを `serverId` 単位に分離、サーバー切替時にコンテキストを再構築。
- **起動 3 秒以内（6.4）** — 起動時の重い API 呼び出しを遅延化し、UI シェルを先に表示、データは非同期ロード。

## 参考文献 (References)

- [Redmine REST API (公式)](https://www.redmine.org/projects/redmine/wiki/Rest_api) — 利用可能リソース・認証・ページネーションの一次情報
- [Rest Issues](https://www.redmine.org/projects/redmine/wiki/rest_issues) — チケットフィルタ/include パラメータ
- [Rest Projects](https://www.redmine.org/projects/redmine/wiki/rest_projects) — プロジェクト一覧/階層
- [Wiki API](https://redmine-redmine.mintlify.app/developer/rest-api-wiki) — Wiki ページ取得仕様
- [RedmineWikiFormatting (Textile)](https://www.redmine.org/help/en/wiki_syntax_detailed_textile.html) — Textile 記法仕様
- [swift-markdown](https://github.com/swiftlang/swift-markdown) / [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui) — Markdown レンダリング選択肢
- [Apple Keychain Services](https://developer.apple.com/documentation/security/keychain_services) — Keychain 保存の一次情報
- [List or LazyVStack (Fatbobman)](https://fatbobman.com/en/posts/list-or-lazyvstack/) — 大量データの List 採用根拠
