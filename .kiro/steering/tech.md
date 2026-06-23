# Technology Stack

## Architecture

macOS ネイティブアプリケーション。Swift を主言語とし、Apple の標準フレームワークを活用する。

## Core Technologies

- **Language**: Swift
- **Platform**: macOS
- **Build System**: Xcode（`xcodebuild`）。`.xcodeproj` は **xcodegen** が `project.yml` から生成する（プロジェクトは git に入れず生成物として扱う）
- **Dependency Management**: Swift Package Manager（`project.yml` の `packages:` で定義。CocoaPods・Carthage は必要に応じて追加可）

## Key Libraries

- **swift-markdown-ui**（gonzalezreal）: Markdown 本文のレンダリング。`MinedockKit` ターゲットの SPM 依存。**View 層で `Markdown` ビューを使う**（見出し/箇条書き/コード/引用/表をブロック描画。既定テーマは `colorScheme` 追従）。
  - 注意: `AttributedString(markdown:)` + `Text(_:)` は**ブロック要素を視覚化せずフラットになる**ため本文描画には使わない。レンダラは生 Markdown を渡し、描画は View 層に寄せる。
- Textile レンダリングは外部依存を増やさず、`WKWebView` + ローカル変換 + テーマ別 CSS で対応（`MinedockKit/Core/Rendering`）。

## Development Standards

### Swift スタイル
- Swift の標準的な命名規則に従う（型は UpperCamelCase、変数・関数は lowerCamelCase）
- `force unwrap (!)` は極力避け、`guard let` / `if let` / `Result` 型を使う
- `async/await` を優先し、コールバックベースの非同期処理は最小化する

### Code Quality
- Swift コンパイラの警告はゼロを目指す
- `SwiftLint` の導入を推奨（設定は `.swiftlint.yml` で管理）

### Testing
- XCTest による単体テスト・UIテストを基本とする
- テストターゲットはメインターゲットと分離して管理する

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

---
_Document standards and patterns, not every dependency_
