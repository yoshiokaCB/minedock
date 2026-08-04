# Technology Stack

## Architecture

macOS ネイティブアプリケーション。Swift を主言語とし、Apple の標準フレームワークを活用する。

Redmine REST API のクライアントとして動作する。HTTP 層（`RedmineAPIClient`）は GET に加えて **POST / PUT（JSON ボディ）による書き込み**をサポートし、その上の `RedmineService` がキャッシュ込みの読み取り＋書き込みファサード（説明文更新・コメント追加/編集・チケット作成）を提供する。認証は API キー、資格情報は Keychain（`Core/Security`）に保存する。

## Core Technologies

- **Language**: Swift
- **Platform**: macOS
- **Build System**: Xcode（`xcodebuild`）。`.xcodeproj` は **xcodegen** が `project.yml` から生成する（プロジェクトは git に入れず生成物として扱う）
- **Dependency Management**: Swift Package Manager（`project.yml` の `packages:` で定義。CocoaPods・Carthage は必要に応じて追加可）

## Key Libraries

- **swift-markdown-ui**（gonzalezreal）: Markdown 本文のレンダリング。`MinedockKit` ターゲットの SPM 依存。**View 層で `Markdown` ビューを使う**（見出し/箇条書き/コード/引用/表をブロック描画。既定テーマは `colorScheme` 追従）。
  - 注意: `AttributedString(markdown:)` + `Text(_:)` は**ブロック要素を視覚化せずフラットになる**ため本文描画には使わない。レンダラは生 Markdown を渡し、描画は View 層に寄せる。
- Textile レンダリングは外部依存を増やさず、`WKWebView` + ローカル変換 + テーマ別 CSS で対応（`MinedockKit/Core/Rendering`）。
- **aws-sdk-swift**（awslabs）: AI 入力支援の Bedrock Runtime 呼び出し（ConverseStream）。SDK 境界・エラー正規化の規約は `ai-integration.md` を参照。

## Development Standards

### Swift スタイル
- Swift の標準的な命名規則に従う（型は UpperCamelCase、変数・関数は lowerCamelCase）
- `force unwrap (!)` は極力避け、`guard let` / `if let` / `Result` 型を使う
- `async/await` を優先し、コールバックベースの非同期処理は最小化する

### UI スタイル
- 色・フォント・余白・角丸は **`DesignTokens`（`Core/DesignSystem`）を参照**し、View にリテラル値をハードコードしない
- チップ・カード・エディタ欄・メッセージ行などの繰り返し UI は `Core/DesignSystem` の共有コンポーネント／ViewModifier（`Chips` / `Card` / `SharedStyles`）を使う
- ライト/ダークは `DesignTokens.dynamicColor` によるダイナミックカラーで追従させる（テーマ分岐を View に書かない）

### Code Quality
- Swift コンパイラの警告はゼロを目指す
- `SwiftLint` の導入を推奨（設定は `.swiftlint.yml` で管理）

### Testing
- XCTest による単体テスト・UIテストを基本とする
- テストターゲットはメインターゲットと分離して管理する
- ネットワーク層の単体・統合テストは `MockURLProtocol` で HTTP をスタブする（実サーバー不要・高速）
- XCUITest（`minedockUITests`）は **ローカル Docker 上の Redmine を前提とした実サーバー受け入れテスト**。GUI セッションが必要で、ウィンドウ復元状態の破損対策として `-ApplePersistenceIgnoreState` を適用済み
- AI 機能の UI テストは**実 Bedrock に接続しない**（環境変数によるフェイク注入。詳細は `ai-integration.md` のテスト戦略を参照）

## Development Environment

### Required Tools
- Xcode（最新安定版。フル Xcode が必要 — Command Line Tools のみでは `xcodebuild` 不可）
- xcodegen（`brew install xcodegen`） — `.xcodeproj` 生成
- Swift Package Manager（Xcode に同梱）
- macOS（開発・実行ともに macOS が対象）

### Common Commands
```bash
# プロジェクト生成（ソース追加・削除のたびに実行）
xcodegen generate

# 単体・統合テスト（アプリ起動・署名不要・高速）
xcodebuild test -project minedock.xcodeproj -scheme MinedockKit -destination 'platform=macOS'

# アプリ本体ビルド
xcodebuild build -project minedock.xcodeproj -scheme minedock -destination 'platform=macOS'

# UI テスト（要 GUI セッション）
xcodebuild test -project minedock.xcodeproj -scheme minedock -destination 'platform=macOS'
```

## Key Technical Decisions

- **ネイティブ優先**: Electron や Web 技術ではなく、Swift による完全ネイティブ実装を選択
- **SPM 優先**: 依存管理には CocoaPods より Swift Package Manager を優先する
- **非同期処理**: Swift Concurrency（async/await, Actor）を標準とする
- **キャッシュ戦略**: 読み取りは TTL 付きキャッシュ（`CacheStore`、キーは serverId + identifier）。**書き込み成功時は関連する一覧キャッシュを identifier プレフィックスで失効**（`invalidate(serverId:identifierPrefix:)`）し、詳細は再取得して整合させる
- **競合検知**: 編集の保存は楽観的に行い、サーバー側更新との競合を検知した場合はユーザーに上書き確認を出す（`ConflictPrompt`）
- **AI はオプトイン＋境界に閉じた統合**: 同意ゲート・Keychain 分離・ストリーミング/キャンセル・SDK 境界など AI 統合の規約は `ai-integration.md` に集約
- **並列 API 実行は結果を再整列してから合成する**: `withTaskGroup` の fan-out は完了順が不定なので、**呼び出し順のインデックスで並べ直してから**マージ・集約へ渡す。非同期の完了順が出力に影響してはならない
- **外部 API の順序保証を前提にしない**: Redmine の `/search.json` はソート指定も順序保証も仕様にない。サーバー返却順に依存する並びは、**最終キーに ID を置いた全順序**で決定性を担保する
- **Redmine API の構造的上限**: `issue_id` の指定は 100 件まで、クエリ長は HTTP 414 を避けるため 200 文字まで。上限は定数化し、二重防御（呼び出し側の切り詰め＋クライアント側の `prefix`）を掛ける

---
_Document standards and patterns, not every dependency_
_Last updated: 2026-07-26 — 並列実行の再整列・外部 API の順序無保証・Redmine の構造的上限を追記（前回: 2026-07-13）_
