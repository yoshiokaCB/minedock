# Technical Design Document

## Overview

**Purpose**: 本機能は、Issue Tab Bar のタブラベルをチケットID（`#123`）からチケットタイトル（subject）表示へ変更し、複数タブを開いた Redmine ユーザーが各タブの内容を一目で判別できるようにする。

**Users**: Minedock で複数チケットを並行して参照・編集する Redmine ユーザーが、タブ切り替え時の識別に利用する。

**Impact**: 既存の `IssueTabBarView` の表示内容とレイアウト制約を変更する。データ取得・タブ管理ロジック（`IssueViewModel`）の挙動は変更せず、`IssueTab` に表示用の導出プロパティを 1 つ追加する。

### Goals
- タブラベルにチケットタイトルを表示し、未取得・取得失敗・空タイトル時はチケットIDへフォールバックする
- 長いタイトルを 1 行・末尾省略で表示し、タブ幅を単一の最大幅（ラベル 160pt）で制御する
- 短いタイトルは内容幅にフィットさせ、省略時はツールチップで完全なタイトルを参照可能にする
- 既存のタブ操作（選択・クローズ・アクティブ強調・水平スクロール）と UI テスト識別子を維持する

### Non-Goals
- タブの並び替え・ピン留め・ドラッグ操作
- タブバー以外（チケット一覧・詳細ペイン）の表示変更
- タブのクローズ確認フロー（未保存変更ガード）の変更
- タイトル取得のための新規 API 呼び出し・キャッシュ（既存の詳細ロード結果のみを利用）

## Boundary Commitments

### This Spec Owns
- タブラベルの表示内容の決定規則（タイトル/IDフォールバック）: `IssueTab.displayTitle`
- タブラベルのレイアウト制約（1 行・末尾省略・最大幅 160pt・内容フィット）
- タブ単位の再描画経路（`IssueTabItemView` による `IssueTab` の直接観測）
- タブ選択ボタンの新規アクセシビリティ識別子 `issueTab-\(id)`

### Out of Boundary
- チケット詳細の取得タイミング・リトライ・エラー処理（既存 `IssueViewModel.loadDetail` / `retry` のまま）
- `IssueTab.detailState` のライフサイクルと `Issue` モデルの構造
- タブのクローズ確認（`onRequestCloseTab` 経由の既存フロー）と `AppCoordinator` の調停ロジック
- タブバーのスクロール実装（既存 `ScrollView(.horizontal)` を無変更で維持）

### Allowed Dependencies
- `IssueTab`（`detailState: LoadState<Issue>`）— ラベル導出の唯一の情報源
- `Issue.subject` — タイトル文字列
- SwiftUI 標準 API（`frame(maxWidth:)`, `lineLimit`, `truncationMode`, `help`）— 新規ライブラリ依存は追加しない

### Revalidation Triggers
- `IssueTab.detailState` の型・更新経路の変更（例: `applySavedIssue` が `.loaded` 再代入をやめる）
- `Issue.subject` の型変更・Optional 化
- 閉じるボタン識別子 `closeTab-\(id)` の命名変更（UI テストと本設計の前提が崩れる）
- タブバーのコンテナ構造変更（`ScrollView` + `HStack` 以外への置き換え）

## Architecture

### Existing Architecture Analysis
- `IssueTabBarView` は表示専用の View で、`IssueViewModel` を `@ObservedObject` し `openTabs` を `ForEach` で描画。選択は `viewModel.activeTabId` への代入、クローズは `onRequestCloseTab` クロージャ委譲。
- **制約（steering 確立事項）**: SwiftUI は入れ子 ObservableObject を自動監視しない。`IssueTab.detailState` は `@Published` だが、親 View が `IssueViewModel` だけを観測している現状ではその変更で再描画されない。タブ単位の状態に依存する表示は、`IssueTab` を直接 `@ObservedObject` する小さな View へ分離する必要がある（`IssueDetailView` で実績のある既存パターン）。
- 詳細ロード（`loadDetail`）と編集保存（`applySavedIssue`）はいずれも `tab.detailState = .loaded(issue)` を再代入するため、タイトルの初回表示・更新（1.1, 1.4）は同一の観測経路で伝播する。追加のデータフローは不要。

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    subgraph AppLayer
        CenterContentView
    end
    subgraph IssueViewerFeature
        IssueTabBarView
        IssueTabItemView
    end
    subgraph ViewModelLayer
        IssueViewModel
        IssueTab
    end
    CenterContentView --> IssueTabBarView
    IssueTabBarView -->|ForEach openTabs| IssueTabItemView
    IssueTabBarView -->|observes| IssueViewModel
    IssueTabItemView -->|observes displayTitle| IssueTab
    IssueTabItemView -->|onSelect onClose| IssueTabBarView
    IssueViewModel -->|detailState update| IssueTab
```

**Architecture Integration**:
- Selected pattern: タブ単位子ビュー分離（入れ子 ObservableObject の直接観測）。代替案の比較は `research.md` の Architecture Pattern Evaluation を参照
- Domain/feature boundaries: ラベル文字列の決定はモデル層（`IssueTab.displayTitle`）、レイアウト制約は View 層（`IssueTabItemView`）に分離
- Existing patterns preserved: View は表示のみ・操作は VM/クロージャ委譲、`LoadState` 単一情報源、フィーチャーファースト配置
- New components rationale: `IssueTabItemView` は再描画保証（1.1, 1.4）のために必須。`displayTitle` はフォールバック規則（1.2, 1.3, 1.5）の単体テスト可能化のために必要
- Steering compliance: `structure.md` の「入れ子 VM を直接 `@ObservedObject` する小ビューへ分離」「行アクションは `Button(.plain)`」に準拠

**依存方向**: `IssueTabItemView` → `IssueTab`（読み取りのみ）。View から VM への状態変更は既存どおりクロージャ/`activeTabId` 代入に限定し、`IssueTab` へ View から書き込まない。

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI（macOS, 既存） | ラベル描画・省略・ツールチップ | `frame(maxWidth:)` / `lineLimit(1)` / `truncationMode(.tail)` / `help(_:)` のみ使用。新規依存なし |
| ViewModel / Model | `IssueViewModel` / `IssueTab`（既存） | タイトルのデータソースと更新通知 | `displayTitle` computed property を追加するのみ |

## File Structure Plan

### Modified Files
- `MinedockKit/Features/IssueViewer/IssueTabBarView.swift` — `tabButton(_:)` を廃し、タブ 1 件を描画する `IssueTabItemView`（同ファイル内 private struct）を新設。レイアウト定数（ラベル最大幅 160pt）をここで定義
- `MinedockKit/Features/IssueViewer/IssueViewModel.swift` — `IssueTab` に `displayTitle: String` computed property を追加（`detailState` からの純粋導出のみ、状態追加なし）
- `MinedockKitTests/IssueTabDisplayTitleTests.swift` — 新規。`displayTitle` のフォールバック規則の単体テスト

> `IssueTabItemView` は Issue Tab Bar 専用の private コンポーネントのため、独立ファイルにせず `IssueTabBarView.swift` に同居させる（ファイル追加時の `xcodegen generate` はテストファイルのみ必要）。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1 | 詳細取得完了でタイトル表示 | IssueTab.displayTitle, IssueTabItemView | State（displayTitle） | ラベル更新フロー |
| 1.2 | 取得中は ID を代替表示 | IssueTab.displayTitle | State | 同上 |
| 1.3 | 取得失敗時も ID 表示を維持 | IssueTab.displayTitle | State | 同上 |
| 1.4 | タイトル変更時にラベル更新 | IssueTabItemView（IssueTab 直接観測） | State | ラベル更新フロー |
| 1.5 | 空タイトルは ID 表示 | IssueTab.displayTitle | State | — |
| 2.1 | 最大幅超過で末尾省略 | IssueTabItemView | レイアウト制約 | — |
| 2.2 | 常に 1 行表示 | IssueTabItemView | レイアウト制約 | — |
| 2.3 | 収まる場合は全体表示 | IssueTabItemView | レイアウト制約 | — |
| 2.4 | ツールチップで完全タイトル | IssueTabItemView | `help(_:)` | — |
| 3.1 | 全タブ共通の最大幅 | IssueTabBarView（定数） | TabMetrics 定数 | — |
| 3.2 | バランスを考慮した単一の最大幅 | IssueTabBarView（定数 160pt） | TabMetrics 定数 | — |
| 3.3 | 短いタイトルは内容幅 | IssueTabItemView | レイアウト制約 | — |
| 3.4 | 水平スクロール維持 | IssueTabBarView（無変更部） | 既存 ScrollView | — |
| 4.1 | ラベルクリックでアクティブ化 | IssueTabItemView → IssueTabBarView | onSelect クロージャ | — |
| 4.2 | クローズ動作の維持 | IssueTabItemView → IssueTabBarView | onClose クロージャ | — |
| 4.3 | アクティブ強調の維持 | IssueTabItemView | isActive 入力 | — |
| 4.4 | UI テスト識別子の維持 | IssueTabItemView | `closeTab-\(id)` 維持 + `issueTab-\(id)` 追加 | — |

## System Flows

### ラベル更新フロー（1.1, 1.2, 1.3, 1.4）

```mermaid
sequenceDiagram
    participant VM as IssueViewModel
    participant Tab as IssueTab
    participant Item as IssueTabItemView
    VM->>Tab: detailState = loading
    Tab-->>Item: objectWillChange
    Item->>Tab: displayTitle
    Note over Item: ID フォールバック表示
    VM->>Tab: detailState = loaded issue
    Tab-->>Item: objectWillChange
    Item->>Tab: displayTitle
    Note over Item: subject を表示し help を付与
    VM->>Tab: detailState = error
    Tab-->>Item: objectWillChange
    Note over Item: ID フォールバック表示を維持
```

編集保存（`applySavedIssue`）も `detailState = .loaded(issue)` の再代入であり、上記と同一経路でタイトル変更（1.4）が反映される。ゲート条件・リトライは既存実装のまま（本設計は表示導出のみ）。

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies (P0/P1) | Contracts |
|-----------|--------------|--------|--------------|--------------------------|-----------|
| IssueTab.displayTitle | IssueViewer / Model | ラベル文字列の導出規則 | 1.1, 1.2, 1.3, 1.5 | LoadState / Issue.subject (P0) | State |
| IssueTabItemView | IssueViewer / View | タブ 1 件の描画・省略・ツールチップ・操作委譲 | 1.1, 1.4, 2.1–2.4, 3.3, 4.1–4.4 | IssueTab (P0), IssueTabBarView (P0) | State |
| IssueTabBarView（変更） | IssueViewer / View | タブ列の描画・最大幅定数・スクロール | 3.1, 3.2, 3.4 | IssueViewModel (P0), IssueTabItemView (P0) | State |

### IssueViewer / Model

#### IssueTab.displayTitle

| Field | Detail |
|-------|--------|
| Intent | `detailState` からタブラベル文字列を導出する純粋 computed property |
| Requirements | 1.1, 1.2, 1.3, 1.5 |

**Responsibilities & Constraints**
- `detailState` が `.loaded(issue)` かつ subject の前後空白トリム結果が非空 → subject をそのまま返す
- それ以外（`.idle` / `.loading` / `.error` / 空 subject）→ `#\(id)` を返す
- 状態を持たない導出のみ。`IssueTab` に新たな `@Published` プロパティは追加しない（`detailState` 変更時の `objectWillChange` で十分）

**Dependencies**
- Inbound: `IssueTabItemView` — ラベル表示（P0）
- Outbound: `LoadState<Issue>.value` / `Issue.subject` — 導出入力（P0）

**Contracts**: State [x]

##### State Management
- State model: 入力は `detailState: LoadState<Issue>` のみ。出力は `String`（非 Optional、常に表示可能な文字列を返す）
- Persistence & consistency: なし（導出のみ）。情報源は `detailState` に一元化
- Concurrency strategy: `IssueTab` は `@MainActor`。導出も MainActor 上で同期的に行う

```swift
extension IssueTab {
    /// タブラベルに表示する文字列。
    /// - Returns: `.loaded` かつ subject（トリム後）が非空なら subject、それ以外は "#\(id)"。
    var displayTitle: String
}
```
- Preconditions: なし（全 `LoadState` ケースで定義される全域関数）
- Postconditions: 返り値は空文字列にならない
- Invariants: `detailState` 以外の状態に依存しない

**Implementation Notes**
- Integration: `IssueViewModel.swift` 内の `IssueTab` 定義（または同ファイル extension）に追加
- Validation: 単体テストで `.idle` / `.loading` / `.loaded(非空)` / `.loaded(空文字)` / `.loaded(空白のみ)` / `.error` の 6 ケースを固定
- Risks: なし（既存状態への読み取り専用アクセス）

### IssueViewer / View

#### IssueTabItemView（新規・`IssueTabBarView.swift` 内 private）

| Field | Detail |
|-------|--------|
| Intent | タブ 1 件を描画し、`IssueTab` を直接観測してラベルを最新化する |
| Requirements | 1.1, 1.4, 2.1, 2.2, 2.3, 2.4, 3.3, 4.1, 4.2, 4.3, 4.4 |

**Responsibilities & Constraints**
- `@ObservedObject var tab: IssueTab` により `detailState` 変更で確実に再描画（1.1, 1.4）
- ラベル `Text(tab.displayTitle)` に以下のレイアウト制約を適用:
  - `lineLimit(1)` + `truncationMode(.tail)` — 1 行・末尾省略（2.1, 2.2）
  - `frame(maxWidth: TabMetrics.maxLabelWidth, alignment: .leading)` — 上限 160pt。理想幅が上限未満なら内容幅のまま（2.3, 3.3）
  - `fixedSize()` は適用禁止（省略が無効化されるため）
- subject を表示している場合のみ、選択ボタンへ `help(subject全文)` を付与（2.4。省略判定は行わず常時付与 — 判断根拠は `research.md`）
- 選択・クローズはクロージャで親へ委譲し、既存挙動を変えない（4.1, 4.2）。ボタンは `.buttonStyle(.plain)` を維持
- アクティブ強調（背景ハイライト）は `isActive` 入力値で従来どおり描画（4.3）
- アクセシビリティ識別子: 閉じるボタンの `closeTab-\(tab.id)` を不変で維持し、選択ボタンに `issueTab-\(tab.id)` を追加（4.4）

**Dependencies**
- Inbound: `IssueTabBarView` — 生成・`isActive`/クロージャの注入（P0）
- Outbound: `IssueTab.displayTitle` — ラベル文字列（P0）

**Contracts**: State [x]

##### State Management
- State model（View 入力契約）:

```swift
private struct IssueTabItemView: View {
    @ObservedObject var tab: IssueTab
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
}
```
- Persistence & consistency: 自前の状態を持たない（`tab` と入力値のみで描画が決まる）
- Concurrency strategy: MainActor（SwiftUI View）

**Implementation Notes**
- Integration: `IssueTabBarView` の `ForEach(viewModel.openTabs)` から生成。`isActive = (tab.id == viewModel.activeTabId)`、`onSelect = { viewModel.activeTabId = tab.id }`、`onClose = 既存の onRequestCloseTab ?? viewModel.closeTab` 分岐を移設
- Validation: レイアウト制約（modifier の組）はコードレビュー + 実機目視で確認。フォールバック文字列は `displayTitle` 側の単体テストで担保
- Risks: `help(_:)` は XCUITest から検証しづらい → ツールチップは手動確認項目とする（Testing Strategy 参照）

#### IssueTabBarView（変更）

| Field | Detail |
|-------|--------|
| Intent | タブ列のコンテナ。最大幅定数の一元管理と既存スクロール・レイアウトの維持 |
| Requirements | 3.1, 3.2, 3.4 |

**Responsibilities & Constraints**
- レイアウト定数を private enum で一元定義し、全タブへ共通適用（3.1, 3.2）:
  - `TabMetrics.maxLabelWidth: CGFloat = 160` — ラベル最大幅。タブ全体では padding（8×2）+ spacing（4）+ 閉じるボタン（約 16pt）を加え約 196pt が上限。選定根拠（中央ペイン実効幅で 3〜5 タブの視認性）は `research.md` の Design Decisions を参照
- `ScrollView(.horizontal)` + `HStack(spacing: 4)` + `padding(.horizontal, 4)` の既存コンテナ構造を無変更で維持（3.4）
- `tabButton(_:)` の描画責務を `IssueTabItemView` へ移設。公開インターフェース（`viewModel` / `onRequestCloseTab`）は変更しない

**Dependencies**
- Inbound: `CenterContentView`（`AppShellView.swift`）— 生成・クロージャ注入（P0、変更不要）
- Outbound: `IssueViewModel.openTabs` / `activeTabId` — タブ列と選択状態（P0）

**Contracts**: State [x]（既存契約の維持のみ、新規契約なし）

**Implementation Notes**
- Integration: 呼び出し側（`AppShellView.swift`）の変更は不要
- Validation: 複数タブ（長短タイトル混在）での目視確認 + 既存 UI テスト（`closeTab-1` 経由のクローズフロー）の回帰実行
- Risks: なし（構造は既存のまま、子ビュー差し替えのみ）

## Data Models

新規の永続データ・API ペイロード・イベントは存在しない。変更は `IssueTab` への導出プロパティ 1 件のみ（Components の State Management を参照）。ドメインモデル（`Issue` / `LoadState`）は無変更。

## Error Handling

### Error Strategy
本機能は表示導出のみでエラーを発生させない。既存のエラーは `detailState = .error` として到達し、ラベルは ID フォールバックへ縮退する（グレースフルデグラデーション）。

### Error Categories and Responses
- **詳細取得失敗（既存 `.error` 状態）**: ラベルは `#\(id)` を維持（1.3）。エラー表示・再試行 UI は既存の詳細ペイン側の責務であり、タブバーでは扱わない
- **空・空白のみの subject**: `#\(id)` へフォールバック（1.5）。例外・アサーションは用いない（`displayTitle` は全域関数）

### Monitoring
追加のログ・計測は不要（既存の詳細ロードのエラーハンドリングに変更なし）。

## Testing Strategy

### Unit Tests（`MinedockKitTests/IssueTabDisplayTitleTests.swift`）
1. `.idle` / `.loading` で `displayTitle == "#\(id)"`（1.2）
2. `.loaded(subject: "バグ修正")` で `displayTitle == "バグ修正"`（1.1）
3. `.error` で `displayTitle == "#\(id)"`（1.3）
4. `.loaded(subject: "")` および空白のみで `displayTitle == "#\(id)"`（1.5）
5. `.loading → .loaded → .loaded(別subject)` の遷移で導出値が追従する（1.4 のロジック面）

> `detailState` は `fileprivate(set)` のため、テストは `IssueViewModel.openIssue` + `RedmineService` スタブ経由で状態を作る（既存 VM テストと同じ流儀）。

### Integration Tests（既存スタブサービス利用）
1. `openIssue` 完了後、対象タブの `displayTitle` が subject になる（VM 経由のエンドツーエンド導出）
2. 詳細取得失敗（スタブが `.failure` 返却）後も `displayTitle` が ID のまま
3. 説明編集保存（`applySavedIssue` 経路）で subject 変更が `displayTitle` に反映される（1.4）

### UI / Manual Tests
1. 既存 XCUITest 回帰: `closeTab-1` によるクローズフロー・タブ選択が従来どおり動作（4.1, 4.2, 4.4）
2. 手動: 長いタイトルが末尾省略・1 行で表示され、タブ幅が約 196pt を超えない（2.1, 2.2, 3.1, 3.2）
3. 手動: 短いタイトルのタブが内容幅になり、隣のタブとの間に余分な空白がない（2.3, 3.3）
4. 手動: 省略されたタブへのホバーでツールチップに完全なタイトルが表示される（2.4）。多数タブ時に水平スクロールで全タブへ到達できる（3.4）

## Supporting References
- `research.md` — 代替案比較（子ビュー分離 vs タイトル辞書集約）、最大幅 160pt の選定根拠、ツールチップ常時付与の判断、UI テスト依存調査
