# 調査と設計判断（editor-preview）

---
**目的**: ディスカバリで得た知見と、design.md に反映した設計判断の根拠を記録する。
---

## サマリー

- **機能**: `editor-preview`
- **ディスカバリ範囲**: Extension（既存編集機能・レンダリング基盤への拡張。Light Discovery を実施）
- **主要な発見**:
  - 閲覧用レンダリング基盤（`ContentRenderer` プロトコル + `MarkdownRenderer` / `TextileRenderer` / `TextileWebView`）は「生テキスト + `ContentFormat` + `AppTheme` → `RenderedContent`」の純粋関数として完成しており、プレビューにそのまま再利用できる。新規依存は不要
  - デプロイメントターゲットが macOS 14.0 のため、`TextEditor(text:selection:)`（macOS 15+）によるカーソル位置の取得・復元は使えない。編集状態の保持は「TextEditor をビュー階層から外さない（ZStack 保持 + opacity 切替）」方式で実現するのが最も堅牢
  - キーボードショートカットは既存の `ShellCommands`（メニューコマンド + `FocusedValues`）パターンを踏襲すれば、フォーカス中のエディタだけに作用し（要件 2.1）、編集フィールド非表示時の無効化（要件 2.3）も `FocusedValue` の nil で自然に表現できる

## 調査ログ

### 既存レンダリング基盤の再利用可否

- **コンテキスト**: 要件 3（閲覧時と同一レンダラーの再利用）・要件 6（独立コンポーネント）の実現手段の確認
- **参照ソース**: `MinedockKit/Core/Rendering/ContentRenderer.swift`, `MarkdownRenderer.swift`, `TextileRenderer.swift`, `TextileWebView.swift`, `MinedockKit/App/CompositeContentRenderer.swift`, `MinedockKit/Features/IssueViewer/IssueDetailView.swift`（`RenderedBodyView`）
- **発見**:
  - `ContentRenderer.render(_:format:theme:)` は純粋関数。Markdown は `.markdown(String)` を返し View 層の MarkdownUI `Markdown` ビューで描画、Textile は CSS/CSP 込みの完全 HTML `.html(String)` を返し `TextileWebView`（WKWebView）で描画する
  - `CompositeContentRenderer` は format で Markdown/Textile レンダラへ振り分ける複合実装だが、**`App/` 層に置かれている**。Core のプレビューコンポーネントから参照すると依存方向（Core → App）が逆転する
  - `TextileWebView` の `Coordinator.decidePolicyFor` は `linkActivated` を常に `.cancel` する（ハンドラが nil でも遷移しない）→ 要件 3.7 / 7.2 の Textile 側は既存実装で充足
  - `RenderedBodyView`（`RenderedContent` の switch 描画）は `IssueDetailView.swift` 内に定義されており Feature 層に閉じている。プレビューコンポーネントは Core 側に同等の switch を持つ独立 View として新設する
- **含意**: `CompositeContentRenderer` を `Core/Rendering/` へ移動し（依存関係は Core 内で完結しているため移動のみで成立）、プレビューコンポーネント `ContentPreviewView` の既定レンダラとして使う

### text_formatting（記法設定）の取得経路

- **コンテキスト**: 要件 3.1（サーバー設定への自動追従）
- **参照ソース**: `MinedockKit/Core/Models/ContentFormat.swift`, `RedmineServerContext.swift`, 各編集セッション / `IssueComposerViewModel`
- **発見**:
  - Redmine の text_formatting はインスタンス全体設定で個別 JSON には含まれないため、既存設計ではサーバー登録時にユーザーが指定した `RedmineServer.contentFormat` を `RedmineServerContext.contentFormat` として保持している
  - 4 つの編集セッション/VM（`DescriptionEditSession` / `CommentComposeSession` / `CommentEditSession` / `IssueComposerViewModel`）はいずれも `context: RedmineServerContext` を **private に保持**しており、View から記法種別へ到達できない
- **含意**: 各セッション/VM に `contentFormat: ContentFormat` の読み取り専用計算プロパティを追加する（context 自体は非公開のまま、最小の露出に留める）

### テーマ追従の仕組み

- **コンテキスト**: 要件 3.5（ライト/ダーク追従）
- **参照ソース**: `MinedockKit/App/AppShellView.swift`（`AppTheme(colorScheme)` を `applyTheme` へ伝搬）、`TextileRenderer.css(for:)`
- **発見**: アプリのテーマはシステムの `colorScheme` からの導出のみ（独自テーマ設定なし）。Markdown は MarkdownUI が環境 `colorScheme` に自動追従し、Textile はテーマ引数で CSS を切り替える
- **含意**: プレビューコンポーネントは `@Environment(\.colorScheme)` から `AppTheme` を導出すれば、ViewModel を介さずにテーマ追従できる（切替時は SwiftUI が再評価し Textile HTML も再生成される）

### カーソル位置・スクロール位置の保持手段

- **コンテキスト**: 要件 4.2 / 4.3（編集タブへ戻ったときの復元）
- **参照ソース**: `project.yml`（deploymentTarget macOS "14.0"）、SwiftUI API 可用性
- **発見**:
  - `TextEditor(text:selection:)` + `TextSelection` は macOS 15+ であり利用不可
  - SwiftUI `TextEditor`（内部 NSTextView）はビュー階層に存在し続ける限り、選択範囲・スクロール位置・ファーストレスポンダ状態を内部で保持する。`if/else` で階層から外すと破棄される
- **含意**: プレビュー表示中も `TextEditor` を階層から外さず、`opacity(0)` + `allowsHitTesting(false)` + `accessibilityHidden(true)` で不可視化し、プレビューを同領域に重ねる「ZStack 保持方式」を採用する。位置の明示的な保存・復元 API が不要になり、要件 4.1〜4.3 が構造的に満たされる

### MarkdownUI のリンク遷移抑止

- **コンテキスト**: 要件 3.7 / 7.2（プレビュー内リンクは装飾のみ・遷移しない）
- **参照ソース**: swift-markdown-ui のドキュメント/ディスカッション（下記 References）
- **発見**: MarkdownUI のリンクは SwiftUI の `openURL` 環境値経由で開かれるため、`.environment(\.openURL, OpenURLAction { _ in .handled })` で遷移を握りつぶせる（macOS 12+ で利用可、本プロジェクトは 14.0）
- **含意**: `ContentPreviewView` の Markdown 描画経路にこの環境上書きを適用する。Textile 側は `TextileWebView` の既存キャンセル動作で充足

### 未保存変更ゲートへの影響

- **コンテキスト**: 要件 5（破棄確認ゲートとの整合）
- **参照ソース**: `AppCoordinator.swift`（`PendingDiscard` 集約）、`WindowDiscardGate.swift`、各セッションの `hasUnsavedChanges`
- **発見**: `hasUnsavedChanges` は「`draft` と初期値の比較」の計算プロパティであり、表示モードに一切依存しない。破棄確認は `AppCoordinator` の調停メソッドと `WindowDiscardGate` に集約済み
- **含意**: プレビュー機構が `draft` を読み取り専用で参照し、切替 UI の状態を View ローカル（`@State`）に閉じる限り、要件 5.1〜5.3 は**既存コード無変更**で成立する。設計上の制約として「プレビューコンポーネント/コンテナは draft を変更しない」を契約に明記する

## アーキテクチャパターン評価

| 案 | 説明 | 強み | リスク/制約 | 備考 |
|----|------|------|-------------|------|
| A. ZStack 保持 + opacity 切替（採用） | TextEditor を階層に残し、プレビューを重ねて表示切替 | カーソル/スクロール/フォーカスが構造的に保持される。macOS 14 で成立 | 不可視の TextEditor が残るためヒットテスト/アクセシビリティの明示的無効化が必要 | 要件 4 を API 依存なしで充足 |
| B. if/else 切替 + 位置の保存復元 | 切替時に選択範囲・スクロール量を保存し戻り時に復元 | 階層が単純 | `TextSelection` は macOS 15+。NSViewRepresentable での自前 NSTextView 化は改修範囲が大きい | 却下 |
| C. Redmine `/preview` API 利用 | サーバーレンダリングで完全一致 | 表示差異ゼロ | 要件 3.4（ローカル変換のみ・サーバーリクエスト禁止）に違反 | 却下 |

## 設計判断

### 判断: プレビューコンポーネントを `Core/Rendering` に新設し、`CompositeContentRenderer` を Core へ移動する

- **コンテキスト**: 要件 6（タブ UI・セッション・画面に依存しない独立コンポーネント）と依存方向の整合
- **選択肢**:
  1. Feature 層の `RenderedBodyView` を流用 — IssueViewer に依存が生まれ再利用性が損なわれる
  2. Core/Rendering に `ContentPreviewView` を新設し、既定レンダラとして `CompositeContentRenderer`（Core へ移動）を注入可能にする
- **採用**: 選択肢 2
- **根拠**: `CompositeContentRenderer` の依存は Core 型のみで移動コストゼロ。プレビューは「text + format → 描画」の純粋な入力駆動 View になり、将来のサイドバイサイド流用（設計方針）に直結する
- **トレードオフ**: `RenderedBodyView` と描画 switch が二重になるが、閲覧側はリンク遷移あり・プレビュー側は遷移なしと契約が異なるため、統合はスコープ外とする
- **フォローアップ**: ファイル移動後に `xcodegen generate` の再実行が必要

### 判断: 切替ショートカットはメニューコマンド + `FocusedValues` で実装する

- **コンテキスト**: 要件 2（Cmd+Shift+P、フォーカス中のみ、非表示時は無効）
- **選択肢**:
  1. 各コンテナに隠しボタン + `.keyboardShortcut` — 複数エディタ同時表示（説明編集 + コメント追加は共存し得る）でショートカットが衝突する
  2. `ShellCommands` にメニュー項目を追加し、`FocusedValue` で「フォーカス中のコンテナ」の切替アクションを解決する
- **採用**: 選択肢 2
- **根拠**: 既存の `appCoordinator` FocusedValue パターンと一致。フォーカス中のエディタのみが対象になり（2.1）、対象がなければ `FocusedValue` が nil でメニューが無効化される（2.3）。メニューに載ることでショートカットが発見可能になる副次効果もある
- **トレードオフ**: プレビュー表示中に不可視 TextEditor がファーストレスポンダを失うと FocusedValue が消え、ショートカットで編集タブへ戻れなくなる可能性がある
- **フォローアップ**: 実装時に「プレビュー切替後もフォーカスが維持されるか」を UI テストで検証する。失われる場合はコンテナの `@FocusState` でセグメンテッドコントロール側にフォーカスを保持する緩和策を適用する

### 判断: 空入力プレースホルダ判定を純粋関数として切り出す

- **コンテキスト**: 要件 3.6 とテスト容易性
- **採用**: `ContentPreviewView` 内の表示状態決定（空白のみ → プレースホルダ / それ以外 → レンダリング）を static な純粋関数にし、単体テスト対象にする
- **根拠**: View 本体は XCTest で直接検証しづらいため、判定ロジックのみ分離してカバレッジを確保する

## リスクと緩和策

- **不可視 TextEditor のフォーカス喪失によりショートカットで戻れない** — コンテナの `@FocusState` によるフォーカス維持/再付与を緩和策として設計に含める。UI テストで往復切替を検証
- **プレビューが body 評価ごとに Textile 変換（正規表現処理）を実行し無駄が出る** — プレビューは表示中のみ描画され、表示中は text が不変のため実害は小さい。必要になった場合のみ (text, format, theme) キーの memo 化を追加する
- **Textile プレビューの WKWebView 生成コスト** — 閲覧側で既に許容済みのコストと同等。切替のたびに生成されるが、編集フィールド単位の小さな HTML なので許容
- **`img-src https:` により本文中の画像参照だけは外部取得が発生し得る** — 要件 3.4 の意図は「レンダリングのための API リクエスト禁止」であり、画像取得は閲覧時と同一挙動として許容する（設計書に明記）

## References

- [swift-markdown-ui (Swift Package Registry)](https://swiftpackageregistry.com/gonzalezreal/MarkdownUI) — `openURL` 環境値によるリンクハンドリングのカスタマイズ（macOS 12+）
- [swift-markdown-ui Discussion #236](https://github.com/gonzalezreal/swift-markdown-ui/discussions/236) — リンクをカスタムアクションで処理する手法
- `.kiro/specs/issue-editing/` — 編集セッション・破棄確認ゲートの既存仕様
- `.kiro/steering/structure.md` — 編集 UI パターン（セッション + `AppCoordinator` 集約ゲート）
