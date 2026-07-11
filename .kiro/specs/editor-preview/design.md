# 技術設計書: editor-preview

## Overview

**目的**: 本機能は、minedock の全編集フィールド（チケット説明文の編集・コメントの追加/編集・新規チケット作成の説明文）に「編集 / プレビュー」のタブ切替を追加し、保存前にレンダリング結果を確認できるようにする。書式ミスによる保存し直しをなくすことが狙いである。

**ユーザー**: Redmine ユーザーが、説明文やコメントの編集中にセグメンテッドコントロールまたは Cmd+Shift+P で表示を切り替え、閲覧時と同じ見た目のプレビューを確認するワークフローで利用する。

**影響**: 既存の 4 つの編集 View（`DescriptionEditorView` / `CommentComposeView` / `CommentEditView` / `IssueComposerView`）の TextEditor を共通コンテナでラップする。編集セッション・保存ロジック・破棄確認ゲートには変更を加えない。閲覧用レンダリング基盤（`Core/Rendering`）を再利用し、`CompositeContentRenderer` を App 層から Core 層へ移動する。

### Goals

- 4 箇所の編集フィールドに同一のタブ切替 UI コンポーネントを共通適用する
- 閲覧時と同一のレンダラー（Markdown: MarkdownUI / Textile: WKWebView + ローカル変換）をサーバーの記法設定に自動追従して再利用する
- プレビュー往復で編集内容・カーソル位置・スクロール位置を保持する
- テキストとフォーマットのみを入力とする独立した再利用可能プレビューコンポーネントを提供する（将来のサイドバイサイド流用を想定）

### Non-Goals

- 書式挿入ツールバー（太字・リスト等）
- サイドバイサイドのライブプレビュー、別ウィンドウ（シート）型の拡大編集
- Redmine 固有記法（#123 / [[WikiPage]] / マクロ）のサーバーレンダリングとの完全一致
- Wiki ページの編集、閲覧側 `RenderedBodyView` との描画コード統合

## Boundary Commitments

### This Spec Owns

- 編集/プレビューの表示モード切替 UI（`EditorPreviewContainer`）とその View ローカル状態
- 再利用可能プレビューコンポーネント（`ContentPreviewView`）の契約: 「text + `ContentFormat` → レンダリング表示（リンク遷移なし・テーマ追従・空プレースホルダ）」
- 切替ショートカット（Cmd+Shift+P）のメニューコマンドと `FocusedValues` 連携
- 各編集セッション/VM への `contentFormat` 読み取り専用プロパティの追加
- `CompositeContentRenderer` の `App/` → `Core/Rendering/` への移動（配置の正常化）

### Out of Boundary

- 編集セッションの draft 管理・保存・競合検知ロジック（issue-editing 仕様の所有）
- 未保存変更の破棄確認ゲート（`AppCoordinator.pendingDiscard` / `WindowDiscardGate`。本機能は無変更で整合する）
- `ContentRenderer` 実装（`MarkdownRenderer` / `TextileRenderer`）の変換ロジック拡張
- 閲覧側の本文描画（`RenderedBodyView`）の変更
- サーバーの text_formatting 設定の取得方法（既存どおりサーバー登録時のユーザー指定）

### Allowed Dependencies

- `Core/Rendering`: `ContentRenderer` / `RenderedContent` / `TextileWebView` / `AppTheme`（プレビュー描画の基盤）
- `Core/Models`: `ContentFormat` / `RedmineServerContext`
- `Core/DesignSystem`: `DesignTokens` / `editorFieldStyle()` / `MessageRow` 等（スタイル値のハードコード禁止）
- SPM: swift-markdown-ui（既存依存。新規依存の追加は不可）
- 依存方向: `Core/Models` → `Core/Rendering` → `Core/Editing` → `Features` → `App`。左のレイヤーのみ import 可（逆方向は違反）

### Revalidation Triggers

- `ContentRenderer` プロトコルまたは `RenderedContent` の形状変更
- `ContentFormat` の値追加（例: CommonMark 系の細分化）
- 編集セッションの draft 保持方式や `hasUnsavedChanges` 判定の変更
- 将来のサイドバイサイドプレビュー仕様が `ContentPreviewView` の契約変更を要求する場合

## Architecture

### Existing Architecture Analysis

- **レンダリング**: `ContentRenderer.render(raw:format:theme:)` は純粋関数。Markdown は生テキストを `.markdown` で返し View 層の MarkdownUI が描画、Textile はテーマ CSS + CSP 込みの完全 HTML を `.html` で返し `TextileWebView`（WKWebView、JS 無効・リンククリックは常にキャンセル）が描画する
- **編集 UI**: 編集単位ごとの `*Session`（`ObservableObject`）が `draft` / `SaveState` / `hasUnsavedChanges` を保持し、View はセッションを `@ObservedObject` する（issue-editing で確立したパターン）
- **破棄確認**: `AppCoordinator` の `PendingDiscard` と `WindowDiscardGate` に集約済み。`hasUnsavedChanges` は draft と初期値の比較のみで表示モードに依存しない
- **ショートカット**: `ShellCommands`（メニューコマンド）+ `FocusedValues.appCoordinator` パターン
- **テーマ**: `AppShellView` がシステム `colorScheme` から `AppTheme` を導出する（独自テーマ設定なし）
- **制約**: デプロイメントターゲット macOS 14.0 のため `TextEditor(text:selection:)`（macOS 15+）は利用不可

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    subgraph AppLayer[App 層]
        ShellCommands[ShellCommands プレビュー切替コマンド]
    end
    subgraph FeatureLayer[Features 層]
        DescView[DescriptionEditorView]
        ComposeView[CommentComposeView]
        EditView[CommentEditView]
        ComposerView[IssueComposerView]
        Sessions[編集セッションと ComposerVM contentFormat 公開]
    end
    subgraph CoreEditing[Core Editing 新設]
        Container[EditorPreviewContainer タブ切替と状態保持]
        ToggleKey[EditorPreviewToggleAction FocusedValue]
    end
    subgraph CoreRendering[Core Rendering]
        Preview[ContentPreviewView 再利用可能プレビュー]
        Composite[CompositeContentRenderer App から移動]
        Markdown[MarkdownRenderer]
        Textile[TextileRenderer]
        WebView[TextileWebView]
    end

    ShellCommands -->|FocusedValue 経由で toggle| ToggleKey
    DescView --> Container
    ComposeView --> Container
    EditView --> Container
    ComposerView --> Container
    DescView --> Sessions
    Container -->|text と format を渡す| Preview
    Container -->|公開| ToggleKey
    Preview --> Composite
    Composite --> Markdown
    Composite --> Textile
    Preview --> WebView
```

**Architecture Integration**:

- 採用パターン: 既存のフィーチャーファースト + Core 共有コンポーネント構成に、横断的な編集 UI 用の `Core/Editing/` を新設して合流させる
- 責務分離: `ContentPreviewView` は「入力（text, format）→ 描画」のみ（要件 6.2）。`EditorPreviewContainer` は「モード切替とエディタ保持」のみ。draft の所有・変更は従来どおりセッション/VM 側に残す
- 保持する既存パターン: 編集セッションパターン、`FocusedValues` によるメニューコマンド連携、`DesignTokens` 参照、`ContentRenderer` の純粋関数契約
- 新規コンポーネントの理由: 閲覧側 `RenderedBodyView` は Feature 層にありリンク遷移を許可する契約のため、遷移禁止・画面非依存のプレビューは Core 側に別 View として新設する
- ステアリング準拠: SwiftUI 優先、View にビジネスロジックを持たせない、スタイル値のハードコード禁止、依存方向の維持

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI（macOS 14.0+） | タブ切替コンテナ・プレビュー View | `TextSelection` API（macOS 15+）は不使用。ZStack 保持方式で代替 |
| Markdown 描画 | swift-markdown-ui（既存 SPM 依存） | プレビューの Markdown 描画（閲覧時と同一） | リンクは `openURL` 環境上書きで遷移抑止 |
| Textile 描画 | WKWebView + `TextileRenderer`（既存） | プレビューの Textile 描画（閲覧時と同一） | `TextileWebView` はリンククリックを常にキャンセル済み |
| ショートカット | SwiftUI Commands + FocusedValues | Cmd+Shift+P によるモード切替 | 既存 `ShellCommands` パターンを踏襲 |

新規外部依存: なし。詳細な調査経緯は `research.md` を参照。

## File Structure Plan

### Directory Structure

```
MinedockKit/
├── Core/
│   ├── Rendering/
│   │   ├── CompositeContentRenderer.swift   # App/ から移動（内容変更なし、レイヤー正常化）
│   │   └── ContentPreviewView.swift         # 新規: 再利用可能プレビューコンポーネント
│   └── Editing/                             # 新規ディレクトリ: 横断的な編集 UI
│       └── EditorPreviewContainer.swift     # 新規: タブ切替コンテナ + モード型 + FocusedValue キー
MinedockKitTests/
├── Core/
│   ├── ContentPreviewViewTests.swift        # 新規: プレビュー表示状態決定の単体テスト
│   └── EditorPreviewModeTests.swift         # 新規: モード切替の単体テスト
```

### Modified Files

- `MinedockKit/App/CompositeContentRenderer.swift` — `Core/Rendering/` へ移動（削除側）
- `MinedockKit/App/ShellCommands.swift` — 「表示」メニューに「編集 / プレビューを切り替え」（Cmd+Shift+P）を追加
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditorView.swift` — TextEditor を `EditorPreviewContainer` でラップ
- `MinedockKit/Features/IssueViewer/Editing/CommentComposeView.swift` — 同上
- `MinedockKit/Features/IssueViewer/Editing/CommentEditView.swift` — 同上
- `MinedockKit/Features/IssueComposer/IssueComposerView.swift` — 説明文 TextEditor を `EditorPreviewContainer` でラップ
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditSession.swift` / `CommentComposeSession.swift` / `CommentEditSession.swift` — `contentFormat` 読み取り専用プロパティを追加
- `MinedockKit/Features/IssueComposer/IssueComposerViewModel.swift` — `contentFormat` 読み取り専用プロパティを追加

**注意**: ファイルの追加・移動後は `xcodegen generate` の再実行が必須。

## System Flows

### タブ/ショートカットによる切替と状態保持

```mermaid
sequenceDiagram
    participant User as ユーザー
    participant Menu as ShellCommands
    participant Container as EditorPreviewContainer
    participant Editor as TextEditor 階層に常駐
    participant Preview as ContentPreviewView
    participant Session as 編集セッション

    User->>Container: プレビュータブ選択 または Cmd+Shift+P
    Note over Menu,Container: ショートカットは FocusedValue 経由で<br/>フォーカス中のコンテナの toggle を呼ぶ
    Container->>Container: mode を preview に変更
    Container->>Editor: opacity 0 / hitTest 無効化（階層には残す）
    Container->>Session: draft を読み取り（変更しない）
    Container->>Preview: text と format を渡して表示
    Preview->>Preview: colorScheme から AppTheme を導出しローカル変換
    User->>Container: 編集タブ選択 または Cmd+Shift+P
    Container->>Container: mode を edit に変更
    Container->>Preview: 非表示
    Container->>Editor: opacity 1 / hitTest 有効化
    Note over Editor: NSTextView が破棄されないため<br/>カーソル位置とスクロール位置が保持される
```

**フロー上の設計判断**:

- **ZStack 保持方式**: プレビュー中も TextEditor を階層から外さない。macOS 14 では選択範囲の保存/復元 API がないため、View を破棄しないことで要件 4.2 / 4.3 を構造的に満たす（`research.md` のパターン評価を参照）
- **ゲート非干渉**: コンテナは draft を読み取るだけで書き込まないため、`hasUnsavedChanges` と破棄確認フロー（`PendingDiscard` / `WindowDiscardGate`)は無変更で従来どおり機能する（要件 5.1〜5.3）。破棄確認ダイアログはコンテナの View 階層を破棄しないため、キャンセル時はモード・内容とも保持される
- **ショートカットの有効範囲**: `FocusedValue` はフォーカスがコンテナ内にあるときのみ公開される。編集フィールドが 1 つも表示されていなければ値は nil となり、メニュー項目が無効化される（要件 2.3）。複数エディタ同時表示時はフォーカス中の 1 つだけが対象になる

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1 | 4 箇所へのタブ切替提供 | EditorPreviewContainer、4 編集 View | `EditorPreviewContainer.init` | 切替フロー |
| 1.2 | プレビュー選択で同領域に描画 | EditorPreviewContainer、ContentPreviewView | `EditorPreviewMode` | 切替フロー |
| 1.3 | 編集選択で入力領域を再表示 | EditorPreviewContainer | `EditorPreviewMode` | 切替フロー |
| 1.4 | 初期状態は編集タブ | EditorPreviewContainer | `@State mode = .edit` | — |
| 1.5 | 同一 UI コンポーネントの共通適用 | EditorPreviewContainer | `EditorPreviewContainer.init` | — |
| 2.1 | Cmd+Shift+P で相互切替 | ShellCommands、EditorPreviewToggleAction | `FocusedValues.editorPreviewToggle` | 切替フロー |
| 2.2 | 切替後のタブ選択状態の一致 | EditorPreviewContainer | `@State mode`（単一ソース） | 切替フロー |
| 2.3 | 非表示時はショートカット無効 | ShellCommands | FocusedValue nil で disabled | 切替フロー |
| 3.1 | text_formatting への自動追従 | 編集セッション/ComposerVM の contentFormat 公開 | `contentFormat: ContentFormat` | — |
| 3.2 | Markdown は MarkdownUI で描画 | ContentPreviewView、CompositeContentRenderer | `RenderedContent.markdown` | — |
| 3.3 | Textile は WKWebView + ローカル変換 | ContentPreviewView、TextileWebView | `RenderedContent.html` | — |
| 3.4 | ローカル変換のみ・サーバー非依存 | ContentPreviewView | `ContentRenderer.render`（純粋関数） | — |
| 3.5 | ライト/ダーク追従 | ContentPreviewView | `@Environment(\.colorScheme)` → `AppTheme` | — |
| 3.6 | 空入力のプレースホルダ | ContentPreviewView | `PreviewDisplayState.placeholder` | — |
| 3.7 | リンクは装飾のみ・遷移なし | ContentPreviewView | `openURL` 上書き / WebView キャンセル | — |
| 4.1 | テキスト内容の保持 | EditorPreviewContainer | draft は読み取り専用参照 | 切替フロー |
| 4.2 | カーソル位置の復元 | EditorPreviewContainer | ZStack 保持方式 | 切替フロー |
| 4.3 | スクロール位置の復元 | EditorPreviewContainer | ZStack 保持方式 | 切替フロー |
| 4.4 | draft の非破棄 | EditorPreviewContainer | draft 書き込み禁止の契約 | 切替フロー |
| 5.1 | hasUnsavedChanges の同一判定 | 既存セッション（無変更） | 既存 `hasUnsavedChanges` | — |
| 5.2 | 破棄確認ゲートの継続動作 | 既存 AppCoordinator / WindowDiscardGate（無変更） | 既存 `PendingDiscard` | 切替フロー |
| 5.3 | 継続選択時の状態保持 | EditorPreviewContainer | View ローカル `@State` | 切替フロー |
| 6.1 | 独立プレビューコンポーネント | ContentPreviewView | `ContentPreviewView.init` | — |
| 6.2 | タブ UI・セッション非依存 | ContentPreviewView | 入力は text と format のみ | — |
| 6.3 | 入力変更でレンダリング更新 | ContentPreviewView | SwiftUI 入力駆動再評価 | — |
| 7.1 | 固有記法でも破綻しない描画 | 既存レンダラ（無変更） | Textile はエスケープフォールバック | — |
| 7.2 | 固有記法由来リンクの遷移なし | ContentPreviewView | 3.7 と同一機構 | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| ContentPreviewView | Core/Rendering | text + format のレンダリング表示のみ | 3.2–3.7, 6.1–6.3, 7.1, 7.2 | CompositeContentRenderer (P0), TextileWebView (P0), MarkdownUI (P0) | State |
| EditorPreviewContainer | Core/Editing | タブ切替・編集状態保持・ショートカット公開 | 1.1–1.5, 2.2, 4.1–4.4, 5.3 | ContentPreviewView (P0), DesignTokens (P1) | State |
| ShellCommands 拡張 | App | Cmd+Shift+P メニューコマンド | 2.1, 2.3 | EditorPreviewToggleAction (P0) | Service |
| CompositeContentRenderer 移動 | Core/Rendering | format 別レンダラ振り分け（既存機能の配置変更） | 3.2, 3.3 | MarkdownRenderer (P0), TextileRenderer (P0) | Service |
| セッション/VM の contentFormat 公開 | Features | View への記法種別の提供 | 3.1 | RedmineServerContext (P0) | State |

### Core/Rendering

#### ContentPreviewView

| Field | Detail |
|-------|--------|
| Intent | テキストとフォーマットを受け取り、閲覧時と同一レンダラーでレンダリング結果を表示するだけの独立 View |
| Requirements | 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 6.1, 6.2, 6.3, 7.1, 7.2 |

**Responsibilities & Constraints**

- 入力は `text: String` と `format: ContentFormat` のみ。編集セッション・タブ UI・特定画面の型を一切 import しない（要件 6.2）
- テーマは `@Environment(\.colorScheme)` から `AppTheme` を導出する（要件 3.5）。外部からのテーマ注入は行わない
- レンダリングは注入された `ContentRenderer`（既定: `CompositeContentRenderer`）によるローカル変換のみ（要件 3.4）。画像参照（`img-src https:`）のみ閲覧時と同様に外部取得が発生し得るが、レンダリングのためのサーバーリクエストは発生しない
- リンク遷移の禁止: Markdown 経路は `.environment(\.openURL, OpenURLAction { _ in .handled })` を適用、Textile 経路は `TextileWebView` の既存キャンセル動作（`onLinkActivated` は渡さない）に依存する（要件 3.7, 7.2）
- Markdown / attributed 経路は `ScrollView` で包み、独立したスクロールを持つ。Textile 経路は WKWebView 自身がスクロールする

**Dependencies**

- Inbound: `EditorPreviewContainer` — プレビュー表示（P0）
- Outbound: `CompositeContentRenderer` — text の変換（P0）、`TextileWebView` — HTML 描画（P0）
- External: swift-markdown-ui — `Markdown` ビューによるブロック描画（P0、既存依存）

**Contracts**: State [x]

##### State Management

```swift
/// プレビューの表示状態。判定を純粋関数に切り出し単体テスト可能にする（要件 3.6）。
enum PreviewDisplayState: Equatable {
    /// 入力が空または空白のみ → プレースホルダ表示
    case placeholder
    /// レンダリング結果を表示
    case rendered(RenderedContent)

    /// text / format / theme から表示状態を決定する純粋関数。
    static func make(
        text: String,
        format: ContentFormat,
        theme: AppTheme,
        renderer: ContentRenderer
    ) -> PreviewDisplayState
}

/// 再利用可能プレビューコンポーネント（要件 6.1）。
struct ContentPreviewView: View {
    /// - Parameters:
    ///   - text: プレビュー対象の生テキスト（読み取り専用）
    ///   - format: 記法種別（サーバーの text_formatting 由来）
    ///   - renderer: 変換器。既定は CompositeContentRenderer（テストで差し替え可能）
    init(text: String, format: ContentFormat, renderer: ContentRenderer = CompositeContentRenderer())
}
```

- 事前条件: なし（任意のテキストを受け付け、固有記法を含んでもエラーにしない — 要件 7.1 は既存レンダラのエスケープ/フォールバックで担保）
- 事後条件: `text` / `format` / `colorScheme` の変更は SwiftUI の再評価により表示へ反映される（要件 6.3）。`text` を変更しない
- 不変条件: サーバー API を呼ばない。リンク活性化がアプリの画面遷移・外部ブラウザ起動を引き起こさない

**Implementation Notes**

- Integration: プレースホルダ文言（例:「プレビューする内容がありません」）は `DesignTokens.Colors.textSecondary` / `Typography.body` を使用
- Validation: `PreviewDisplayState.make` の単体テスト（空/空白のみ/通常/固有記法入り × markdown/textile）
- Risks: body 評価ごとの Textile 変換コスト — 表示中は入力が不変のため許容。問題化した場合のみ memo 化（`research.md` 参照）

#### CompositeContentRenderer（移動）

| Field | Detail |
|-------|--------|
| Intent | format 別に Markdown/Textile レンダラへ委譲する既存複合レンダラの配置を `App/` → `Core/Rendering/` に正す |
| Requirements | 3.2, 3.3 |

- 内容変更なし・移動のみ。依存は Core 型のみのため成立する。`Core/Rendering` 内の他型から参照可能になり、依存方向（Core → App の逆転禁止）を守れる
- 既存の閲覧側注入（`AppCoordinator` での組み立て）は同一モジュール内のため無修正で動作する

### Core/Editing

#### EditorPreviewContainer

| Field | Detail |
|-------|--------|
| Intent | 編集 View に共通適用するタブ切替コンテナ。エディタの生存保持とプレビューの重ね表示、ショートカット公開を担う |
| Requirements | 1.1, 1.2, 1.3, 1.4, 1.5, 2.2, 4.1, 4.2, 4.3, 4.4, 5.3 |

**Responsibilities & Constraints**

- 上部にセグメンテッドコントロール（「編集」「プレビュー」）、下部に ZStack（エディタ + プレビュー）を配置する
- **エディタは常に View 階層に残す**。プレビュー表示中は `opacity(0)` + `allowsHitTesting(false)` + `accessibilityHidden(true)` で不可視化し、`ContentPreviewView` を同領域（同一 `minHeight`）に重ねる。これによりカーソル位置・スクロール位置が破棄されない（要件 4.2, 4.3）
- draft への書き込みを行わない。`text` は読み取り専用で受け取り、エディタ本体（TextEditor + バインディング）は呼び出し側が `@ViewBuilder` で注入する（要件 4.1, 4.4 / セッションの所有権は Features 側に残す）
- モード状態は `@State`（View ローカル）で保持し、初期値は `.edit`（要件 1.4）。破棄確認ダイアログ表示ではコンテナが破棄されないため、キャンセル時に状態が保持される（要件 5.3）
- フォーカスがコンテナ内にある間、`FocusedValues.editorPreviewToggle` に切替アクションを公開する。セグメント UI とショートカットは同一の `@State mode` を更新するため選択状態は常に一致する（要件 2.2）

**Dependencies**

- Inbound: `DescriptionEditorView` / `CommentComposeView` / `CommentEditView` / `IssueComposerView` — 共通適用（P0）
- Outbound: `ContentPreviewView` — プレビュー描画（P0）、`DesignTokens` — スタイル（P1）
- External: なし

**Contracts**: State [x]

##### State Management

```swift
/// 編集/プレビューの表示モード。
enum EditorPreviewMode: Equatable {
    case edit
    case preview

    mutating func toggle()
}

/// メニューコマンド（Cmd+Shift+P）からフォーカス中のコンテナの切替を起動するアクション。
struct EditorPreviewToggleAction: Equatable {
    let id: UUID              // FocusedValue の等値判定用
    let toggle: () -> Void    // mode.toggle() を呼ぶ
}

extension FocusedValues {
    /// フォーカス中の編集フィールドが公開する切替アクション。編集フィールド非表示/非フォーカス時は nil。
    var editorPreviewToggle: EditorPreviewToggleAction? { get set }
}

/// 4 箇所の編集フィールドへ共通適用するタブ切替コンテナ（要件 1.5）。
struct EditorPreviewContainer<Editor: View>: View {
    /// - Parameters:
    ///   - text: プレビュー対象の現在の draft（読み取り専用）
    ///   - format: 記法種別（セッション/VM の contentFormat）
    ///   - minHeight: エディタ/プレビュー領域の最小高さ（呼び出し側の既存値を踏襲）
    ///   - editor: TextEditor を含む編集 UI（バインディングは呼び出し側が所有）
    init(
        text: String,
        format: ContentFormat,
        minHeight: CGFloat,
        @ViewBuilder editor: () -> Editor
    )
}
```

- State model: `@State private var mode: EditorPreviewMode = .edit` が単一ソース。永続化しない（画面破棄でリセット）
- Persistence & consistency: なし（View ローカルのみ）。draft の一貫性はセッション側の所有で担保
- Concurrency strategy: `@MainActor`（SwiftUI View）。非同期処理なし

**Implementation Notes**

- Integration: セグメンテッドコントロールは `Picker` + `.pickerStyle(.segmented)`。アクセシビリティ識別子（例: `editorPreviewTabs`）を付与し UI テストから操作可能にする。保存中（`saveState.isSaving`）のエディタ無効化は従来どおり呼び出し側が editor クロージャ内で適用する
- Validation: `EditorPreviewMode.toggle()` の単体テスト。往復切替でカーソル/スクロールが保持されることは UI テストで検証
- Risks: プレビュー表示中に不可視 TextEditor がファーストレスポンダを失うと `FocusedValue` が消えショートカットで戻れない可能性 — コンテナの `@FocusState` でフォーカスを追跡し、必要ならセグメント側へフォーカスを維持/再付与する緩和策を実装時に適用（`research.md` の設計判断を参照）

### App

#### ShellCommands 拡張

| Field | Detail |
|-------|--------|
| Intent | 「表示」メニューに「編集 / プレビューを切り替え」（Cmd+Shift+P）を追加し、フォーカス中のコンテナへ委譲する |
| Requirements | 2.1, 2.3 |

**Contracts**: Service [x]

##### Service Interface

```swift
// ShellCommands.body 内に追加するコマンド（既存 CommandMenu「表示」へ追記）
// @FocusedValue(\.editorPreviewToggle) private var editorPreviewToggle
Button("編集 / プレビューを切り替え") {
    editorPreviewToggle?.toggle()
}
.keyboardShortcut("p", modifiers: [.command, .shift])
.disabled(editorPreviewToggle == nil)
```

- 事前条件: なし（`FocusedValue` が nil のときはメニュー項目が無効 — 要件 2.3）
- 事後条件: フォーカス中のコンテナの `mode` が反転し、セグメント UI の選択状態も一致する（要件 2.1, 2.2）
- 不変条件: 複数の編集フィールドが同時表示されていても、作用するのはフォーカス中の 1 つのみ

### Features（サマリーのみ）

- **4 編集 View の改修**（1.1, 1.5）: 既存の `TextEditor(...).editorFieldStyle()` ブロックを `EditorPreviewContainer(text: session.draft, format: session.contentFormat, minHeight: 既存値) { TextEditor(...) }` でラップする。保存ボタン行・エラー表示・競合ダイアログは変更しない。`IssueComposerView` は grouped `Form` の Section 内でのラップとなるため、レイアウト崩れがないことを実装時に確認する
- **セッション/VM の `contentFormat` 公開**（3.1): `DescriptionEditSession` / `CommentComposeSession` / `CommentEditSession` / `IssueComposerViewModel` に `var contentFormat: ContentFormat { context.contentFormat }` を追加する。`context` の非公開は維持し、露出を記法種別のみに限定する。`hasUnsavedChanges` / `draft` / 保存ロジックは無変更（5.1, 5.2 は既存実装のまま成立）

## Data Models

本機能は永続データ・API ペイロードを追加しない。導入する型は UI 状態の値型のみ。

- `EditorPreviewMode`（enum: `edit` / `preview`）— View ローカル状態。永続化・共有なし
- `EditorPreviewToggleAction`（struct）— FocusedValue 経由で受け渡すアクション値
- `PreviewDisplayState`（enum: `placeholder` / `rendered(RenderedContent)`）— プレビュー表示の派生状態（`text` / `format` / `theme` からの純粋な導出であり、真のデータは持たない）

draft の所有権・保存データモデルは issue-editing 仕様のまま変更しない。

## Error Handling

### Error Strategy

プレビューのレンダリングは失敗しない設計を維持する。新規のエラー型・エラー UI は追加しない。

- **不正/未対応な記法**: 既存レンダラのフォールバックに委ねる。`TextileRenderer` は未対応構文をエスケープ済みプレーン段落へ、`MarkdownRenderer` は format 不一致時に `.attributed` へフォールバックする（要件 7.1 — エラーにしない）
- **空入力**: エラーではなくプレースホルダ表示（要件 3.6）
- **保存系エラー**: 従来どおりセッションの `SaveState` + `MessageRow` が担当（本機能のスコープ外、表示位置も変更しない）

### Monitoring

新規のロギングは追加しない。既存方針に従う。

## Testing Strategy

### Unit Tests（MinedockKitTests）

1. `PreviewDisplayState.make`: 空文字列・空白/改行のみ → `.placeholder`（3.6）
2. `PreviewDisplayState.make`: markdown format → `.rendered(.markdown(raw))`、textile format → `.rendered(.html(...))` で閲覧時と同一レンダラ出力になる（3.2, 3.3）
3. `PreviewDisplayState.make`: Redmine 固有記法（`#123` / `[[WikiPage]]` / マクロ）を含む入力でもクラッシュ・エラーなく `.rendered` を返す（7.1）
4. `EditorPreviewMode.toggle()`: edit ⇔ preview の相互反転（2.1 のロジック部）
5. 各セッション/VM の `contentFormat` が `RedmineServerContext.contentFormat` と一致する（3.1）
6. `CompositeContentRenderer` 移動後の回帰: format 振り分けの既存テストがグリーンであること

### Integration Tests

1. `DescriptionEditSession` 等の `hasUnsavedChanges` が draft 変更後、プレビュー相当の読み取り操作を挟んでも真のまま維持される（5.1）
2. `ContentPreviewView` にテーマ（AppTheme）別で render した際、Textile HTML の CSS がテーマに応じて切り替わる（3.5、既存 `TextileRenderer.css(for:)` テストの流用/拡張）

### E2E/UI Tests（minedockUITests、Docker Redmine 前提）

1. 説明文編集でセグメント切替 → プレビュー表示 → 編集へ戻り、入力テキストが保持されている（1.2, 1.3, 4.1）
2. Cmd+Shift+P（メニューコマンド）でプレビュー ⇔ 編集を往復でき、セグメント選択状態が一致する（2.1, 2.2）。編集フィールドを閉じた状態ではメニュー項目が無効（2.3）
3. プレビュー表示中に未保存変更がある状態でタブを閉じる → 破棄確認ダイアログが表示され、キャンセルでプレビュー状態と内容が保持される（5.2, 5.3）
4. 新規チケット作成シートの説明文プレビューが表示できる（1.1 の IssueComposer 経路）
