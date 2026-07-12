# 技術設計書: editor-sheet

## Overview

**目的**: 本機能は、minedock の 4 箇所の編集フィールド（チケット説明文の編集・コメントの追加/編集・新規チケット作成の説明文）に、シート（大型モーダル）で下書きを編集できる「拡大編集」を追加する。広い編集領域と左: エディタ / 右: ライブプレビューのサイドバイサイド表示により、長文でもレンダリング結果を確認しながら快適に書けるようにする。

**ユーザー**: Redmine ユーザーが、編集フィールドの「拡大して編集」ボタンまたは Cmd+Shift+E でシートを開き、ライブプレビューを見ながら長文を編集し、「完了」でインラインフィールドへ反映するワークフローで利用する。

**影響**: editor-preview 機能で導入した `EditorPreviewContainer`（タブ切替コンテナ）を拡張し、タブバー右端に拡大ボタンとシート表示を追加する。プレビューは `ContentPreviewView` を**無変更で流用**する。シートは下書きのワーキングコピーを編集し、「完了」時のみ呼び出し元の draft へ書き戻す。編集セッションの保存ロジック・破棄確認ゲート機構（`AppCoordinator` / `WindowDiscardGate`）自体は変更せず、各セッションの `hasUnsavedChanges` 集約にシート内の未反映変更を加える。

### Goals

- 4 箇所の編集フィールドに同一の「拡大して編集」ボタン（アイコンのみ + ツールチップ）を共通適用する
- シート内でエディタ + ライブプレビューの 2 ペイン編集（プレビュートグル付き）を提供する
- 「完了」で反映・「キャンセル」（Esc）で破棄する下書き編集専用の保存モデルを実現する
- 既存の編集セッション・未保存変更破棄確認ゲートと矛盾なく整合させる
- シート往復でインラインフィールドの編集状態（タブ選択・カーソル・スクロール）を保持する

### Non-Goals

- シートへのサーバー保存（送信）操作の追加（保存は従来どおりインライン側）
- インライン側の既存「編集 / プレビュー」タブ切替 UI の構成・挙動変更
- 書式挿入ツールバー（太字・リスト等）
- Redmine 固有記法（#123 / [[WikiPage]] / マクロ）のサーバーレンダリングとの完全一致
- 新規チケット作成における説明文以外のフィールドのシートへの取り込み、Wiki ページの編集

## Boundary Commitments

### This Spec Owns

- 拡大編集シート（`ExpandedEditorSheet`）の UI・ワーキングコピーのライフサイクル（開く→編集→完了/キャンセル→閉じる）
- 「拡大して編集」ボタンとシート表示状態（`EditorPreviewContainer` のタブバー右端への追加）
- 完了時のコミット契約: 「ワーキングコピーに変更があるときのみ、呼び出し元の draft バインディングへ 1 回書き戻す」
- Cmd+Shift+E メニューコマンドと `EditorExpandAction`（FocusedValue）の連携
- `EditorPreviewContainer` の契約変更: `text: String`（読み取り専用）→ `text: Binding<String>`（完了コミット経路のみ書き込み可）
- 各編集セッション/ComposerVM への「シート内未反映変更」フラグの追加と `hasUnsavedChanges` への集約

### Out of Boundary

- 再利用可能プレビューコンポーネント `ContentPreviewView` の内部実装（editor-preview 仕様の所有。本機能は無変更で流用する）
- 編集セッションの draft 管理・保存・競合検知・`SaveState`（issue-editing 仕様の所有。加法的なフラグ追加のみ行う）
- 破棄確認ゲートの機構そのもの（`AppCoordinator.pendingDiscard` / `WindowDiscardGate` / `applicationShouldTerminate`。入力となる `hasUnsavedChanges` の値が変わるのみで機構は無変更）
- インライン側の「編集 / プレビュー」タブ切替の挙動、Cmd+Shift+P コマンド
- `ContentRenderer` 実装（`MarkdownRenderer` / `TextileRenderer`）の変換ロジック

### Allowed Dependencies

- `Core/Rendering`: `ContentPreviewView` / `ContentFormat`（プレビュー描画の流用）
- `Core/Editing`: `EditorPreviewContainer` / `EditorPreviewMode`（拡張対象）
- `Core/DesignSystem`: `DesignTokens` / `editorFieldStyle()`（スタイル値のハードコード禁止）
- SwiftUI Commands + FocusedValues（既存 `ShellCommands` パターン。Cmd+Shift+P と同型）
- 依存方向: `Core/Models` → `Core/Rendering` → `Core/Editing` → `Features` → `App`。左のレイヤーのみ import 可（逆方向は違反 = レビューエラー）
- 新規 SPM 依存: なし

### Revalidation Triggers

- `EditorPreviewContainer.init` のシグネチャ変更（`String` → `Binding<String>`）— editor-preview 仕様の「draft 書き込み禁止」契約を「タブ切替・プレビュー表示は書き込まない。書き込みは完了コミットの単一経路のみ」へ狭義化する。editor-preview 仕様の消費者（4 編集 View）は本仕様内で同時に更新する
- 各セッション/VM の `hasUnsavedChanges` 判定式の変更（issue-editing / redmine-client の破棄確認テストは再確認が必要）
- `ContentPreviewView` の契約（text + format → 描画）が変わる場合（editor-preview 仕様側のトリガーと相互）
- 将来シートにサーバー保存（送信）を追加する場合は保存モデル（要件 6）の再設計が必要

## Architecture

### Existing Architecture Analysis

- **タブ切替コンテナ**: `EditorPreviewContainer`（`Core/Editing`）は上部に `Picker`（segmented）、下部に ZStack（エディタ常駐 + プレビュー重ね表示）を持つ。`text` は読み取り専用 `String`、エディタ本体は呼び出し側が `@ViewBuilder` で注入。`FocusedValues.editorPreviewToggle` で Cmd+Shift+P と連携する
- **プレビュー**: `ContentPreviewView`（`Core/Rendering`）は `text + format` のみを入力とし、`colorScheme` から `AppTheme` を導出してローカル変換で描画する。リンク遷移は抑止済み。editor-preview 設計時から「サイドバイサイド流用」を想定した契約（本機能はその計画済みフォローアップ）
- **編集セッション**: `DescriptionEditSession` / `CommentComposeSession` / `CommentEditSession` / `IssueComposerViewModel` が `draft` / `SaveState` / `hasUnsavedChanges` を所有。View はセッションを直接 `@ObservedObject` する
- **破棄確認ゲート**: `AppCoordinator` が `hasAnyUnsavedChanges`（全タブ + composer の集約）を判定し `PendingDiscard` → `confirmationDialog`（`AppShellView`）で駆動。ウィンドウクローズは `WindowDiscardGate`、アプリ終了は `applicationShouldTerminate` でフック済み
- **シート表示の既存パターン**: `AppShellView` が `.sheet(isPresented:)` で `IssueComposerView` をホスト。破棄確認は `confirmationDialog` + 「破棄（destructive）/ 継続」の二択
- **ショートカット**: `ShellCommands` + `@FocusedValue` パターン（Cmd+Shift+P 実装済み。FocusedValue が nil のときメニュー項目を無効化）
- **制約**: デプロイメントターゲット macOS 14.0。`TextEditor(text:selection:)`（macOS 15+）は利用不可のため、シートとインラインでカーソル位置を共有する手段はない（要件もこれを求めない）

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    subgraph AppLayer[App 層]
        ShellCommands[ShellCommands 拡大コマンド追加]
        Coordinator[AppCoordinator 既存ゲート 無変更]
    end
    subgraph FeaturesLayer[Features 層]
        CallSites[4 編集 View バインディングと dirty 配線]
        Sessions[編集セッションと ComposerVM 未反映フラグ追加]
    end
    subgraph CoreEditing[Core Editing]
        Container[EditorPreviewContainer 拡大ボタンとシート表示]
        ExpandKey[EditorExpandAction FocusedValue]
        Sheet[ExpandedEditorSheet 2 ペイン編集]
        DraftState[ExpandedEditorDraftState ワーキングコピー]
    end
    subgraph CoreRendering[Core Rendering]
        Preview[ContentPreviewView 無変更で流用]
    end

    ShellCommands -->|FocusedValue 経由で expand| ExpandKey
    CallSites --> Container
    CallSites --> Sessions
    Container -->|表示| Sheet
    Container -->|公開| ExpandKey
    Sheet --> DraftState
    Sheet -->|debounce 後の workingText| Preview
    Sessions -->|hasUnsavedChanges 集約| Coordinator
```

**Architecture Integration**:

- 採用パターン: editor-preview で確立した「横断的編集 UI は `Core/Editing/` に集約 + `FocusedValues` によるメニューコマンド連携」を延長する。シート表示はグローバル（`AppCoordinator` 経由）ではなく**コンテナローカルの `.sheet`** で行う — IssueComposer は自身がシートであり、その内側からの拡大編集はネストシートとして呼び出し元のビュー階層から提示するのが唯一成立する配置のため
- 責務分離: `ExpandedEditorSheet` は「ワーキングコピーの編集・2 ペイン表示・完了/キャンセル判定」のみ。draft の所有はセッション/VM、コミット（書き戻し）判断はコンテナ、プレビュー描画は `ContentPreviewView` に分離する
- **ワーキングコピー方式**（ライブ同期の不採用）: シート編集中は draft を変更せず、「完了」時のみ書き戻す。これにより「キャンセルで元フィールド維持」（6.4, 6.6）と「インライン TextEditor の状態非破壊」（8.2, 8.3）が構造的に成立する。代償として、シート内の未反映変更が draft ベースの `hasUnsavedChanges` に映らないため、セッションへの未反映フラグ伝搬で補完する（7.2）
- 保持する既存パターン: 編集セッションパターン、`FocusedValues` メニュー連携、ZStack エディタ常駐方式、`DesignTokens` 参照、破棄確認の文言/ボタン構成
- ステアリング準拠: SwiftUI 優先、View にビジネスロジックを持たせない（判定は `ExpandedEditorDraftState` 値型へ切り出し）、依存方向の維持

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI（macOS 14.0+） | シート表示・HSplitView 2 ペイン・破棄確認 | `.sheet` はコンテナローカル。ネストシート（IssueComposer 内）は実装時に動作検証 |
| プレビュー | `ContentPreviewView`（既存・無変更） | シート右ペインのライブプレビュー | Markdown: MarkdownUI / Textile: WKWebView + ローカル変換 |
| ショートカット | SwiftUI Commands + FocusedValues | Cmd+Shift+E によるシート起動 | 既存 Cmd+Shift+P（`editorPreviewToggle`）と同型 |
| 更新制御 | Swift Concurrency（`.task(id:)`） | プレビュー更新の debounce（目安 200ms） | WKWebView / MarkdownUI のキーストローク毎再描画を抑制 |

新規外部依存: なし。

## File Structure Plan

### Directory Structure

```
MinedockKit/
├── Core/
│   └── Editing/
│       ├── EditorPreviewContainer.swift     # 変更: 拡大ボタン + シート表示 + Binding 化
│       ├── EditorPreviewMode.swift          # 無変更
│       ├── EditorExpandAction.swift         # 新規: Cmd+Shift+E 用 FocusedValue キー
│       ├── ExpandedEditorSheet.swift        # 新規: シート View（2 ペイン + 完了/キャンセル + 破棄確認）
│       └── ExpandedEditorDraftState.swift   # 新規: ワーキングコピー値型（未反映判定・コミット値）
MinedockKitTests/
└── Core/
    └── ExpandedEditorDraftStateTests.swift  # 新規: 未反映判定・コミットスキップの単体テスト
```

### Modified Files

- `MinedockKit/Core/Editing/EditorPreviewContainer.swift` — `text` を `Binding<String>` へ変更。タブバー行（`HStack`）右端に拡大ボタンを追加。`.sheet` で `ExpandedEditorSheet` を表示。`FocusedValues.editorExpand` を公開。`expandDisabled`（保存中の起動抑止）と `onExpandedDirtyChanged` コールバックを追加
- `MinedockKit/App/ShellCommands.swift` — 「表示」メニューに「拡大して編集」（Cmd+Shift+E）を追加（FocusedValue nil で無効化）
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditorView.swift` — `text: $session.draft` に変更し、`expandDisabled` / `onExpandedDirtyChanged` を配線
- `MinedockKit/Features/IssueViewer/Editing/CommentComposeView.swift` — 同上
- `MinedockKit/Features/IssueViewer/Editing/CommentEditView.swift` — 同上
- `MinedockKit/Features/IssueComposer/IssueComposerView.swift` — 同上（説明文フィールドのみ。要件 2.4 はフィールド単位適用により構造的に成立）
- `MinedockKit/Features/IssueViewer/Editing/DescriptionEditSession.swift` / `CommentComposeSession.swift` / `CommentEditSession.swift` — `expandedEditorHasUnappliedChanges` を追加し `hasUnsavedChanges` へ OR 集約
- `MinedockKit/Features/IssueComposer/IssueComposerViewModel.swift` — 同上

**注意**: ファイル追加後は `xcodegen generate` の再実行が必須。

## System Flows

### シートの開閉と完了/キャンセル（保存モデル）

```mermaid
sequenceDiagram
    participant User as ユーザー
    participant Container as EditorPreviewContainer
    participant Sheet as ExpandedEditorSheet
    participant Preview as ContentPreviewView
    participant Session as 編集セッション

    User->>Container: 拡大ボタン押下 または Cmd+Shift+E
    Container->>Sheet: initialText に現在の draft を渡して表示
    User->>Sheet: シート内エディタで入力
    Sheet->>Sheet: workingText 更新 未反映判定
    Sheet->>Session: onDirtyChanged で未反映フラグを反映
    Sheet->>Preview: debounce 後の workingText で再描画
    alt 完了 Cmd+Return
        Sheet->>Container: onDone に commitValue を渡す
        Note over Container,Session: commitValue が nil 以外のときのみ<br/>draft バインディングへ書き戻す
        Container->>Container: シートを閉じ 未反映フラグを解除
    else キャンセル または Esc
        alt 未反映の変更なし
            Sheet->>Container: onCancel 即クローズ draft 無変更
        else 未反映の変更あり
            Sheet->>Sheet: 破棄確認ダイアログを表示
            alt 破棄を選択
                Sheet->>Container: onCancel クローズ draft 無変更
            else 編集を続ける
                Sheet->>Sheet: シートと編集内容を保持
            end
        end
    end
```

**フロー上の設計判断**:

- **完了時の条件付き書き戻し**: `commitValue` は「workingText が元の draft と異なるときのみ非 nil」。無変更完了では draft バインディングへ書き込まないため、インライン NSTextView のカーソル・スクロール位置が乱れない（8.3）。キャンセル経路では一切書き込まないため 8.2 も構造的に成立する
- **未反映フラグの伝搬**: シートの dirty 状態変化（開閉・入力）を `onExpandedDirtyChanged` でセッションへ伝え、`hasUnsavedChanges = draft 差分 OR シート未反映` とする。シートはモーダルだがメニューコマンド（Cmd+W / Cmd+Q）とウィンドウクローズは到達可能なため、この伝搬がないと「draft 未変更 + シートのみ編集」の状態でゲートをすり抜けて内容が失われる（7.2 の担保）
- **プレビューの debounce**: `ContentPreviewView` は入力変更ごとに再変換するため、シートでは `.task(id: workingText)` による約 200ms の debounce を挟んだ `previewText` を渡す。Textile（WKWebView の HTML 差し替え）・長文 Markdown のキーストローク毎再描画を抑制しつつ、体感上はリアルタイム更新となる（3.2）
- **Esc の一元化**: キャンセルボタンに `.keyboardShortcut(.cancelAction)` を付与し、Esc をキャンセル操作（破棄確認込み）へ集約する（5.3）。シートの既定 dismiss で破棄確認を迂回しないことを実装時に検証する

### 既存破棄確認ゲートとの整合（要件 7）

```mermaid
flowchart TD
    A[シート表示中に Cmd+W Cmd+Q ウィンドウクローズ] --> B{hasUnsavedChanges}
    B -- draft 差分あり または シート未反映あり --> C[既存の PendingDiscard 確認ダイアログ]
    B -- どちらもなし --> D[操作を即実行]
    C -- 破棄 --> E[セッション破棄 シートも親 View と共に閉じる]
    C -- 編集を続ける --> F[操作を中止 シートと内容を保持]
```

ゲート機構（`AppCoordinator` / `WindowDiscardGate` / `applicationShouldTerminate`）は無変更。入力となる各セッションの `hasUnsavedChanges` にシート未反映分が加わるのみ（7.1, 7.2）。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1 | 4 箇所へのボタン提供 | EditorPreviewContainer、4 編集 View | `EditorPreviewContainer` タブバー行 | 開閉フロー |
| 1.2 | タブ切替 UI 右端に配置 | EditorPreviewContainer | Picker と同一 `HStack` の trailing | — |
| 1.3 | アイコンのみ表示 | EditorPreviewContainer | SF Symbols `arrow.up.left.and.arrow.down.right` | — |
| 1.4 | ツールチップ表示 | EditorPreviewContainer | `.help("拡大して編集")` | — |
| 1.5 | 同一コンポーネント共通適用 | EditorPreviewContainer | 単一実装をコンテナ内に内蔵 | — |
| 1.6 | 既存タブ UI の無変更 | EditorPreviewContainer | Picker・ZStack 切替は非変更（右端追加のみ） | — |
| 2.1 | ボタン押下でシートを開く | EditorPreviewContainer | `.sheet(isPresented:)` | 開閉フロー |
| 2.2 | 現在の入力内容の引き継ぎ | ExpandedEditorSheet | `init(initialText: text.wrappedValue)` | 開閉フロー |
| 2.3 | シート内での編集受付 | ExpandedEditorSheet | `TextEditor($draft.workingText)` | 開閉フロー |
| 2.4 | Composer は説明文のみ | IssueComposerView | フィールド単位のコンテナ適用（構造的に成立） | — |
| 3.1 | デフォルト 2 ペイン表示 | ExpandedEditorSheet | `@State isPreviewVisible = true` | — |
| 3.2 | リアルタイムプレビュー更新 | ExpandedEditorSheet、ContentPreviewView | debounce 済み `previewText` | 開閉フロー |
| 3.3 | 空入力のプレースホルダ | ContentPreviewView（既存・無変更） | `PreviewDisplayState.placeholder` | — |
| 4.1 | プレビュートグルの提供 | ExpandedEditorSheet | 上部バーのトグルボタン | — |
| 4.2 | 非表示でエディタ全幅 | ExpandedEditorSheet | `isPreviewVisible` による条件レイアウト | — |
| 4.3 | 再表示で 2 ペイン復帰 | ExpandedEditorSheet | 同上 | — |
| 4.4 | トグルで編集内容保持 | ExpandedEditorSheet | `workingText` は `@State` で不変 | — |
| 5.1 | Cmd+Shift+E でシートを開く | ShellCommands、EditorExpandAction | `FocusedValues.editorExpand` | 開閉フロー |
| 5.2 | 非フォーカス時は開かない | ShellCommands | FocusedValue nil でメニュー無効 | — |
| 5.3 | Esc はキャンセル扱い | ExpandedEditorSheet | `.keyboardShortcut(.cancelAction)` | 開閉フロー |
| 6.1 | シートに保存操作なし | ExpandedEditorSheet | 完了/キャンセルのみの UI 契約 | — |
| 6.2 | 完了で反映して閉じる | ExpandedEditorSheet、EditorPreviewContainer | `onDone(commitValue)` → binding 書き戻し | 開閉フロー |
| 6.3 | 保存はインライン側のみ | 既存編集 View（無変更） | 既存保存/送信ボタン | — |
| 6.4 | 変更なしキャンセルは確認なし | ExpandedEditorDraftState | `hasUnappliedChanges == false` | 開閉フロー |
| 6.5 | 変更ありキャンセルは破棄確認 | ExpandedEditorSheet | `confirmationDialog`（既存パターン踏襲） | 開閉フロー |
| 6.6 | 破棄選択で閉じて元維持 | ExpandedEditorSheet | `onCancel`（draft 無変更） | 開閉フロー |
| 6.7 | 継続選択でシート保持 | ExpandedEditorSheet | ダイアログキャンセルで状態維持 | 開閉フロー |
| 7.1 | 編集セッションの非破棄 | ワーキングコピー方式 | セッション/draft へは完了時のみ作用 | ゲートフロー |
| 7.2 | ゲートの継続動作 | セッション/VM 拡張 | `expandedEditorHasUnappliedChanges` の OR 集約 | ゲートフロー |
| 7.3 | 完了後の hasUnsavedChanges 更新 | EditorPreviewContainer、セッション | binding 書き戻し → 既存 draft 差分判定 | 開閉フロー |
| 8.1 | インラインタブ状態の維持 | EditorPreviewContainer | `@State mode` はシート表示で非破壊 | — |
| 8.2 | キャンセル時のカーソル/スクロール維持 | EditorPreviewContainer | draft 無変更 + ZStack エディタ常駐 | 開閉フロー |
| 8.3 | 無変更完了時の維持 | ExpandedEditorDraftState | `commitValue == nil` で書き戻しスキップ | 開閉フロー |
| 9.1 | プレビューコンポーネント流用 | ContentPreviewView（無変更） | `init(text:format:)` | — |
| 9.2 | text_formatting 自動追従 | 4 編集 View → コンテナ → シート | `format: session.contentFormat`（既存経路） | — |
| 9.3 | ローカル変換のみ | ContentPreviewView（既存不変条件） | `ContentRenderer.render`（純粋関数） | — |
| 9.4 | ライト/ダークテーマ追従 | ContentPreviewView、ExpandedEditorSheet | `colorScheme` → `AppTheme`（既存） | — |
| 9.5 | 固有記法でもエラーなし描画 | 既存レンダラ（無変更） | エスケープ/フォールバック | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| ExpandedEditorSheet | Core/Editing | シート内 2 ペイン編集と完了/キャンセル判定 | 2.2, 2.3, 3.1, 3.2, 4.1–4.4, 5.3, 6.1, 6.2, 6.4–6.7, 9.4 | ContentPreviewView (P0), ExpandedEditorDraftState (P0), DesignTokens (P1) | State |
| ExpandedEditorDraftState | Core/Editing | ワーキングコピーの未反映判定・コミット値決定 | 6.4, 6.5, 8.3 | — | State |
| EditorPreviewContainer（拡張） | Core/Editing | 拡大ボタン・シート表示・コミット書き戻し・expand 公開 | 1.1–1.6, 2.1, 5.1, 6.2, 7.3, 8.1, 8.2 | ExpandedEditorSheet (P0), EditorExpandAction (P0) | State |
| EditorExpandAction | Core/Editing | Cmd+Shift+E 用 FocusedValue | 5.1, 5.2 | — | State |
| ShellCommands 拡張 | App | 「拡大して編集」メニューコマンド | 5.1, 5.2 | EditorExpandAction (P0) | Service |
| セッション/VM 拡張 | Features | シート未反映変更の hasUnsavedChanges 集約 | 7.1, 7.2, 7.3 | — | State |
| 4 編集 View 改修 | Features | binding 化とコールバック配線（新境界なし） | 1.1, 1.5, 2.4, 9.2 | EditorPreviewContainer (P0) | — |
| ContentPreviewView（流用・無変更） | Core/Rendering | シート右ペインのレンダリング | 3.3, 9.1–9.5 | 既存レンダラ (P0) | State |

### Core/Editing

#### ExpandedEditorDraftState

| Field | Detail |
|-------|--------|
| Intent | シート内ワーキングコピーの「未反映変更の有無」と「完了時に書き戻すべき値」を純粋に決定する値型 |
| Requirements | 6.4, 6.5, 8.3 |

**Contracts**: State [x]

##### State Management

```swift
/// 拡大編集シートのワーキングコピー。draft とは独立に保持し、判定を単体テスト可能にする。
struct ExpandedEditorDraftState: Equatable {
    /// シートを開いた時点の draft（不変のスナップショット）
    let originalText: String
    /// シート内で編集中のテキスト
    var workingText: String

    /// 元フィールドから未反映の変更が存在するか（キャンセル時の破棄確認要否 — 6.4, 6.5）
    var hasUnappliedChanges: Bool { workingText != originalText }

    /// 完了時に書き戻すべき値。無変更なら nil（書き戻しスキップ → 8.3）
    var commitValue: String? { hasUnappliedChanges ? workingText : nil }
}
```

- 不変条件: `originalText` はシート表示中に変化しない（シートはモーダルであり、インライン側から draft は変更されない）
- 事後条件: `commitValue == nil` ⇔ `hasUnappliedChanges == false`

#### ExpandedEditorSheet

| Field | Detail |
|-------|--------|
| Intent | エディタ + ライブプレビューの 2 ペインシート。完了/キャンセル（破棄確認込み）とプレビュートグルを提供する |
| Requirements | 2.2, 2.3, 3.1, 3.2, 4.1, 4.2, 4.3, 4.4, 5.3, 6.1, 6.2, 6.4, 6.5, 6.6, 6.7, 9.4 |

**Responsibilities & Constraints**

- レイアウト: 上部バー（タイトル「拡大して編集」+ プレビュートグルボタン）、中央に `HSplitView`（左: `TextEditor` / 右: `ContentPreviewView`）、下部バー（「キャンセル」「完了」）。`isPreviewVisible == false` のときは右ペインを除去しエディタを全幅表示（4.2, 4.3）。トグルは `workingText` に触れない（4.4）
- サイズ: `frame(minWidth: 880, idealWidth: 1000, minHeight: 560, idealHeight: 680)` を目安とする「大型モーダル」。値は実装時に `IssueComposerView`（480×520）より十分大きいことを確認して調整可
- **サーバー保存 UI を持たない**（6.1）。ボタンは「完了」（Cmd+Return）と「キャンセル」（`.keyboardShortcut(.cancelAction)` = Esc）のみ。「完了」に平文 Return を割り当てない（TextEditor の改行入力と衝突するため）
- キャンセル時: `draft.hasUnappliedChanges` が偽なら即 `onCancel`（6.4）。真なら既存パターンの `confirmationDialog`（「破棄」destructive / キャンセルで継続）を表示する（6.5, 6.6, 6.7）
- プレビューには debounce 済み `previewText` を渡す（System Flows の設計判断参照）。`format` は受け取った値をそのまま `ContentPreviewView` へ渡す（9.2 の経路）
- テーマはシート・プレビューとも環境の `colorScheme` に自動追従する（9.4。独自のテーマ分岐を書かない）
- dirty 状態の変化（`hasUnappliedChanges` の遷移と表示終了）を `onDirtyChanged` で通知する（7.2 の伝搬元）
- 表示時にシート内エディタへフォーカスを移す（`@FocusState` + `onAppear`。ショートカットから開いた場合も即入力可能にする）

**Dependencies**

- Inbound: `EditorPreviewContainer` — シート表示と結果受領（P0）
- Outbound: `ContentPreviewView` — プレビュー描画（P0）、`DesignTokens` — スタイル（P1）
- External: なし

**Contracts**: State [x]

##### State Management

```swift
/// 拡大編集シート本体。
struct ExpandedEditorSheet: View {
    /// - Parameters:
    ///   - initialText: シートを開いた時点の draft（ワーキングコピーの初期値）
    ///   - format: 記法種別（呼び出し元の contentFormat をそのまま渡す）
    ///   - onDirtyChanged: 未反映変更の有無が変化したときの通知（クローズ時は必ず false）
    ///   - onDone: 完了。commitValue（無変更なら nil）を渡す
    ///   - onCancel: キャンセル確定（破棄確認通過後を含む）。draft へは何も書かない
    init(
        initialText: String,
        format: ContentFormat,
        onDirtyChanged: @escaping (Bool) -> Void,
        onDone: @escaping (String?) -> Void,
        onCancel: @escaping () -> Void
    )
}
```

- State model: `@State draft: ExpandedEditorDraftState` / `@State isPreviewVisible = true`（3.1。表示ごとにリセット）/ `@State previewText: String`（debounce 済み）/ `@State isDiscardConfirmationPresented`
- Persistence & consistency: なし（View ローカルのみ）。draft の一貫性はワーキングコピー方式で担保
- Concurrency strategy: `@MainActor`（SwiftUI View）。debounce は `.task(id:)` + `Task.sleep`

**Implementation Notes**

- Integration: アクセシビリティ識別子を付与する — シートエディタ `expandedEditorField`、完了 `expandedEditorDone`、キャンセル `expandedEditorCancel`、プレビュートグル `expandedEditorPreviewToggle`。プレビュートグルのアイコンは SF Symbols `sidebar.right` 系 + `.help` を付与
- Validation: 破棄確認の文言・ボタン構成は `AppShellView` の既存 `confirmationDialog` に合わせる（例: 「シートの編集内容を破棄しますか？」+「破棄」destructive）
- Risks: Esc がシートの既定 dismiss を先に発火させ破棄確認を迂回する可能性 — `.keyboardShortcut(.cancelAction)` 付きボタンが優先されることを実装時に検証し、必要なら `interactiveDismissDisabled` を併用する

#### EditorPreviewContainer（拡張）

| Field | Detail |
|-------|--------|
| Intent | タブバー右端の拡大ボタン・シート表示状態・完了時の条件付き書き戻し・Cmd+Shift+E アクション公開を追加する |
| Requirements | 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 2.1, 5.1, 6.2, 7.3, 8.1, 8.2 |

**Responsibilities & Constraints**

- タブバー行を `HStack { Picker(...); Spacer(); 拡大ボタン }` に変更する。`Picker` 自体（タグ・スタイル・`editorPreviewTabs` 識別子・Cmd+Shift+P 連携）と ZStack 切替は**一切変更しない**（1.6）
- 拡大ボタン: `Image(systemName: "arrow.up.left.and.arrow.down.right")` のアイコンのみ + `.help("拡大して編集")` + 識別子 `editorExpandButton`（1.3, 1.4）。`expandDisabled == true`（呼び出し側の保存中）のとき無効化する
- `text` を `Binding<String>` へ変更する。**書き込みは完了コミットの単一経路のみ**: `onDone(commitValue)` で `commitValue != nil` のときだけ `text.wrappedValue = commitValue` を実行する（6.2, 7.3）。タブ切替・プレビュー表示・キャンセルでは従来どおり書き込まない（editor-preview 契約の狭義化）
- シート表示中もインラインエディタは ZStack に常駐したままであり、`@State mode`（タブ選択）も破棄されない（8.1, 8.2）
- フォーカスがコンテナ内にある間、`FocusedValues.editorExpand` に「シートを開く」アクションを公開する（既存 `editorPreviewToggle` と併設）。シート表示中はフォーカスがシート側へ移り FocusedValue が nil となるため、二重起動は構造的に発生しない
- シートからの `onDirtyChanged` を `onExpandedDirtyChanged` パラメータへそのまま転送する（コンテナはセッション型を知らない — 依存方向の維持）

**Dependencies**

- Inbound: 4 編集 View — 共通適用（P0）、`ShellCommands` — FocusedValue 経由の起動（P0）
- Outbound: `ExpandedEditorSheet` — シート表示（P0）、`ContentPreviewView` — 既存インラインプレビュー（P0、無変更）

**Contracts**: State [x]

##### State Management

```swift
struct EditorPreviewContainer<Editor: View>: View {
    /// - Parameters:
    ///   - text: 現在の draft。プレビュー表示は読み取りのみ。書き込みは拡大シートの完了コミット時のみ
    ///   - format: 記法種別（従来どおり）
    ///   - minHeight: エディタ/プレビュー領域の最小高さ（従来どおり）
    ///   - expandDisabled: 拡大ボタンの無効化（呼び出し側の saveState.isSaving を渡す）
    ///   - onExpandedDirtyChanged: シート内未反映変更の有無の通知（セッションのフラグへ配線する）
    ///   - editor: 編集 UI（従来どおり呼び出し側が所有）
    init(
        text: Binding<String>,
        format: ContentFormat,
        minHeight: CGFloat,
        expandDisabled: Bool = false,
        onExpandedDirtyChanged: ((Bool) -> Void)? = nil,
        @ViewBuilder editor: () -> Editor
    )
}

/// メニューコマンド（Cmd+Shift+E）からフォーカス中のコンテナのシート表示を起動するアクション。
/// EditorPreviewToggleAction と同型（id による Equatable）。
struct EditorExpandAction: Equatable {
    let id: UUID
    let expand: () -> Void
}

extension FocusedValues {
    /// フォーカス中の編集フィールドが公開する拡大アクション。非フォーカス/非表示/シート表示中は nil。
    var editorExpand: EditorExpandAction? { get set }
}
```

- State model: 既存 `@State mode` に加え `@State isExpandedEditorPresented = false` を追加。単一コンテナが同時に開けるシートは 1 つ
- 事後条件: 完了コミット後、`text.wrappedValue == commitValue` となり、セッションの既存 `hasUnsavedChanges`（draft と初期値の比較）が反映後の内容で再評価される（7.3）
- 不変条件: キャンセル経路・無変更完了経路では `text` へ書き込まない（8.2, 8.3 の根拠）

**Implementation Notes**

- Integration: シート起動時に `text.wrappedValue` のスナップショットを `initialText` として渡す。シートクローズ（done/cancel とも）で `onExpandedDirtyChanged?(false)` が保証されるようにする
- Validation: 既存の editor-preview 単体テスト（`EditorPreviewModeTests` 等）がグリーンのままであることを回帰確認する
- Risks: `Binding<String>` 化により body 再評価頻度が変わる可能性 — 実測上インラインプレビューは従来と同じ読み取りのため影響は軽微。問題があれば Equatable 化で緩和

### App

#### ShellCommands 拡張

| Field | Detail |
|-------|--------|
| Intent | 「表示」メニューに「拡大して編集」（Cmd+Shift+E）を追加し、フォーカス中のコンテナへ委譲する |
| Requirements | 5.1, 5.2 |

**Contracts**: Service [x]

##### Service Interface

```swift
// ShellCommands.body 内（既存の「編集 / プレビューを切り替え」の隣に追加）
// @FocusedValue(\.editorExpand) private var editorExpand
Button("拡大して編集") {
    editorExpand?.expand()
}
.keyboardShortcut("e", modifiers: [.command, .shift])
.disabled(editorExpand == nil)
```

- 事前条件: なし（FocusedValue が nil = 編集フィールド非フォーカスのときメニュー項目が無効 — 5.2）
- 事後条件: フォーカス中のコンテナのシートが表示される（5.1）。複数編集フィールド同時表示時もフォーカス中の 1 つのみが対象
- 不変条件: Cmd+Shift+E は macOS 標準メニュー・既存コマンド（Cmd+Shift+P 等）と衝突しない

### Features（サマリーのみ — 新境界なし）

- **セッション/VM の未反映フラグ追加**（7.1, 7.2, 7.3）: `DescriptionEditSession` / `CommentComposeSession` / `CommentEditSession` / `IssueComposerViewModel` に `@Published var expandedEditorHasUnappliedChanges: Bool = false` を追加し、`hasUnsavedChanges` を「従来の draft 差分判定 **OR** 本フラグ」に拡張する。draft・`SaveState`・保存/競合ロジックは無変更（issue-editing 仕様への加法的変更）。`AppCoordinator` 側の集約ロジック（`hasAnyUnsavedChanges` / 各 `request*` ゲート）は無変更で新しい判定値を利用する
- **4 編集 View の配線**（1.1, 1.5, 2.4, 9.2）: `EditorPreviewContainer` 呼び出しを `text: $session.draft` / `expandDisabled: session.saveState.isSaving` / `onExpandedDirtyChanged: { session.expandedEditorHasUnappliedChanges = $0 }` に更新する。`IssueComposerView` は説明文フィールドのコンテナのみが対象のため、シートに題名・トラッカー等が含まれないことは構造的に成立する（2.4）。保存/送信ボタン・エラー表示・競合ダイアログは変更しない（6.3）

## Data Models

本機能は永続データ・API ペイロードを追加しない。導入する型は UI 状態の値型のみ。

- `ExpandedEditorDraftState`（struct: `originalText` / `workingText`）— シート表示中のみ存在するワーキングコピー。永続化しない
- `EditorExpandAction`（struct）— FocusedValue 経由で受け渡すアクション値
- セッション/VM の `expandedEditorHasUnappliedChanges`（Bool）— シート dirty 状態のミラー。シートクローズで必ず false へ戻る派生状態であり、真のデータは持たない

draft の所有権・保存データモデル・競合検知は issue-editing 仕様のまま変更しない。

## Error Handling

### Error Strategy

シートは下書き編集専用でありサーバー通信を行わないため、新規のエラー型・エラー UI は追加しない。

- **プレビューのレンダリング**: 失敗しない設計を維持（editor-preview と同一）。固有記法・不正記法は既存レンダラのエスケープ/フォールバックで描画する（9.5）
- **編集内容の喪失防止**: エラーではなく確認フローで扱う — シート内キャンセルは `confirmationDialog`（6.5）、シート表示中のタブクローズ/ウィンドウクローズ/アプリ終了は既存の `PendingDiscard` ゲート（7.2）
- **保存系エラー**: 従来どおりインライン側の `SaveState` + `MessageRow` が担当（シートは関与しない — 6.1, 6.3）。保存中は `expandDisabled` によりシートを開けないため、保存処理と draft 書き戻しの競合は発生しない

### Monitoring

新規のロギングは追加しない。既存方針（ドラフト本文をログへ出力しない）に従う。

## Testing Strategy

### Unit Tests（MinedockKitTests）

1. `ExpandedEditorDraftState`: `workingText == originalText` で `hasUnappliedChanges == false` / `commitValue == nil`、編集後は true / workingText、元と同一へ戻すと再び false（6.4, 6.5, 8.3）
2. 各セッション/VM: `expandedEditorHasUnappliedChanges = true` のとき draft が初期値のままでも `hasUnsavedChanges == true`、false へ戻すと従来判定へ復帰する（7.1, 7.2）
3. 完了コミット相当（draft へ新値を代入）後、`hasUnsavedChanges` が反映後の内容（初期値との差分）で判定される（7.3）
4. `EditorExpandAction` の Equatable（id 判定）と FocusedValues キーの get/set（5.1 のロジック部）
5. editor-preview 既存テスト（`EditorPreviewModeTests` / `ContentPreviewViewTests`）が `Binding` 化後もグリーンである回帰確認（1.6, 9.1）

### Integration Tests

1. セッションのシート未反映フラグのみが真の状態で `AppCoordinator.requestCloseTab` / `selectServer` / 終了判定が `pendingDiscard` を発行する（7.2 — ゲート機構無変更で新判定値が効くこと）
2. `ContentPreviewView` へ markdown / textile の text を渡した出力が閲覧・インラインプレビューと同一レンダラ経由である（9.1, 9.2 — 既存テストの流用/拡張）

### E2E/UI Tests（minedockUITests、Docker Redmine 前提）

1. 説明文編集で拡大ボタン（`editorExpandButton`）→ シート表示・内容引き継ぎ → シートで追記 → 完了 → インラインフィールドに反映され、インライン側の保存で従来どおりサーバー保存できる（1.1, 2.1, 2.2, 6.2, 6.3）
2. シートで編集 → キャンセル → 破棄確認が表示され、「破棄」でインラインは元のまま、「編集を続ける」でシートと内容が保持される（6.4–6.7）。無変更キャンセルでは確認なしで閉じる
3. 編集フィールドにフォーカスした状態で Cmd+Shift+E → シートが開く。Esc → キャンセル扱い（5.1, 5.3）。編集フィールドがない画面ではメニュー項目が無効（5.2）
4. シート内のプレビュートグルでエディタ全幅 ⇔ 2 ペインを往復し、編集内容が保持される（4.1–4.4）
5. 新規チケット作成シート内の説明文から拡大シート（ネストシート）を開き、完了で説明文のみに反映される（1.1 の Composer 経路, 2.4）
6. シートを開いて閉じたあと、インラインの「編集 / プレビュー」タブ選択状態が維持されている（8.1）。シートで編集中（draft 未変更）に Cmd+W → 破棄確認ダイアログが表示される（7.2）

## Performance & Scalability

- **プレビュー更新**: キーストローク毎の再変換を避けるため約 200ms の debounce を適用する（3.2 の体感リアルタイム性と WKWebView / MarkdownUI の再描画コストのバランス。値は実装時に調整可）
- **シート表示コスト**: シートは表示ごとに生成・破棄される軽量な View ローカル状態のみを持つ。サーバー通信・永続化は発生しない（9.3）
- 目標: 一般的な長文（数千文字）の編集で入力遅延を体感させないこと。問題が観測された場合のみプレビューの部分更新等を検討する（現段階では非採用）

## Supporting References

### 実装時に検証すべき既知の懸念（Open Questions / Risks）

1. **ネストシート**: `IssueComposerView`（自身がシート）内からの `.sheet` 提示が macOS で正しくスタックすることを実装初期に確認する。問題がある場合は Composer 経路のみ提示方法の代替（同一シート内のオーバーレイ等）を検討する — UI テスト 5 で担保
2. **モーダルシート上の破棄確認ゲート**: シート表示中に既存ゲート（`AppShellView` の `confirmationDialog`）が発火した際、ダイアログがシートより前面に表示されることを確認する — UI テスト 6 で担保
3. **Esc の経路**: シートの既定 dismiss が `.cancelAction` ボタンより先に働かないことを確認し、必要なら `interactiveDismissDisabled` を併用する
4. **シートクローズ後のフォーカス復帰**: インラインエディタへのフォーカスが自然に戻らない場合は、コンテナの `@FocusState` で明示的に再付与する（8.2 の体験補強。カーソル/スクロール位置自体は ZStack 常駐により保持される）
