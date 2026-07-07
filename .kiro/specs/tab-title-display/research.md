# Research & Design Decisions

## Summary
- **Feature**: `tab-title-display`
- **Discovery Scope**: Extension（既存 Issue Tab Bar の表示拡張。新規依存なし）
- **Key Findings**:
  - タブラベルの更新には **タブ単位の Observable 監視**が必須。`IssueTabBarView` は `IssueViewModel` のみを観測しており、`IssueTab.detailState`（入れ子 ObservableObject）の変更では再描画されない（steering `structure.md` の既知の教訓と一致）
  - タイトルは既存の `IssueTab.detailState: LoadState<Issue>` の `.loaded(issue).subject` から取得でき、追加のデータ取得・API 変更は不要。編集保存（`applySavedIssue`）も `detailState = .loaded(issue)` を再代入するため、同じ経路でタイトル更新が伝播する
  - UI テストが依存するタブ操作要素は閉じるボタンの `closeTab-\(id)` のみ。タブ選択ボタンのラベル文字列（現在 `#\(id)`）に依存するテストは存在しない

## Research Log

### タブラベルの再描画経路（入れ子 ObservableObject 問題）
- **Context**: 要件 1.1 / 1.4 は「詳細取得完了・タイトル変更時にラベルが更新される」ことを求める。現行 `IssueTabBarView` は `@ObservedObject var viewModel: IssueViewModel` のみで、`IssueTab` の `@Published detailState` を直接観測していない。
- **Sources Consulted**: `MinedockKit/Features/IssueViewer/IssueTabBarView.swift`, `IssueViewModel.swift`, `.kiro/steering/structure.md`（統合配線規約）
- **Findings**:
  - `IssueTab` は `@MainActor final class IssueTab: Identifiable, ObservableObject` で `detailState` が `@Published`。
  - steering に「SwiftUI は入れ子 ObservableObject を自動監視しない。入れ子 VM の状態に依存するビューはその VM を直接 `@ObservedObject` する小さなビューへ分離する」という確立済みパターンがある（`CenterContentView` / `IssueDetailView` で実績あり）。
- **Implications**: タブ 1 件分を描画する子ビュー（`IssueTabItemView`）を切り出し、`@ObservedObject var tab: IssueTab` で直接観測する構成とする。

### タイトルのデータソースと更新イベント
- **Context**: 要件 1.1〜1.5（タイトル表示・フォールバック・更新）。
- **Sources Consulted**: `IssueViewModel.swift`（`loadDetail` / `applySavedIssue`）, `MinedockKit/Core/Models/Issue.swift`
- **Findings**:
  - `Issue.subject: String` が既に存在。詳細ロード成功時 `tab.detailState = .loaded(issue)`、失敗時 `.error`、取得中 `.loading`、初期 `.idle`。
  - 説明編集・コメント保存後は `applySavedIssue` が `detailState = .loaded(issue)` を再代入 → subject 変更も同経路で反映される（要件 1.4 は追加実装不要で成立）。
- **Implications**: ラベル導出は `detailState` のみを入力とする純粋な導出ロジックにでき、`IssueTab` の computed property として単体テスト可能。

### SwiftUI での「上限付き・内容フィット」のタブ幅と末尾省略
- **Context**: 要件 2.1〜2.3, 3.1〜3.3（1 行末尾省略、最大幅、短いタイトルは内容幅）。
- **Sources Consulted**: SwiftUI 標準 API（`frame(maxWidth:)` / `lineLimit` / `truncationMode`）の既知挙動。新規ライブラリなし。
- **Findings**:
  - 横方向 `ScrollView` 内の `HStack` では子に理想幅が問い合わされるため、`Text.frame(maxWidth: N)` は「テキストの理想幅が N 未満なら内容幅、N 以上なら N にキャップ」となる。短いタイトルのハギング（要件 3.3）と上限（3.1〜3.2）を単一の modifier で両立できる。
  - `lineLimit(1)` + `truncationMode(.tail)` で 1 行・末尾省略記号（2.1, 2.2）。`fixedSize()` を適用すると省略が無効化されるため使用禁止。
- **Implications**: レイアウトは標準 modifier のみで実現。最大幅は定数として一元管理する。

### ツールチップ（完全なタイトルの参照手段）
- **Context**: 要件 2.4。「省略表示されている場合」の判定を SwiftUI で行うにはテキスト実測が必要になる。
- **Sources Consulted**: SwiftUI `help(_:)`（macOS ツールチップ）。
- **Findings**:
  - SwiftUI には「Text が実際に truncate されたか」を直接知る API がなく、判定には `GeometryReader` + テキスト実測（`NSAttributedString` 計測など）が必要で、コストと複雑さに見合わない。
  - `help(_:)` はタイトルを表示している間、常時付与しても UX 上の害はない（省略時は完全なタイトルの参照手段になり、非省略時は同一内容の確認になるだけ）。
- **Implications**: 「タイトルを表示しているタブには常に `help(完全なタイトル)` を付与する」方式を採用。要件 2.4（省略時に参照可能）を上位互換で満たす。

### UI テスト・アクセシビリティ識別子の依存関係
- **Context**: 要件 4.4（既存 UI テストが依存する識別性の維持）。
- **Sources Consulted**: `minedockUITests/IssueEditingUITests.swift`, `minedockUITests/MinedockUITests.swift`
- **Findings**:
  - タブ関連で参照されているのは `app.buttons["closeTab-1"]` のみ。タブ選択ボタンはラベル文字列（`#1` 等）でも識別子でも参照されていない。
  - ラベルがタイトル（可変文字列）になると、今後 UI テストでタブ選択ボタンを安定参照できなくなる。
- **Implications**: `closeTab-\(id)` は不変で維持。加えてタブ選択ボタンに `issueTab-\(id)` の accessibilityIdentifier を新設し、将来のテストの安定参照点を確保する（既存識別子の変更ではなく追加のみ）。

## Architecture Pattern Evaluation

| Option | Description | Strengths | Risks / Limitations | Notes |
|--------|-------------|-----------|---------------------|-------|
| A. `IssueTabBarView` 内で `tab.detailState` を直接参照 | 現行ビューの `tabButton(_:)` にタイトル取得を追記 | 変更最小 | 入れ子 ObservableObject の変更で再描画されず、要件 1.1 / 1.4 を満たせない | 不採用（steering の既知の落とし穴） |
| B. タブ単位の子ビュー分離（`IssueTabItemView` が `IssueTab` を `@ObservedObject`） | タブ 1 件の描画を子ビューへ切り出す | 再描画が確実、既存パターン（`IssueDetailView`）と一貫、View 責務が局所化 | ファイル内の構造変更が発生 | **採用** |
| C. `IssueViewModel` にタイトル辞書（`[Int: String]`）を集約 | VM が `objectWillChange` を中継 | 親観測のままで済む | 状態の二重管理・同期漏れリスク、既存の `detailState` 単一情報源を崩す | 不採用 |

## Design Decisions

### Decision: ラベル導出ロジックを `IssueTab.displayTitle` に置く
- **Context**: タイトル表示とフォールバック（1.1〜1.5）の判定を View に散らすとテスト不能になる。
- **Alternatives Considered**:
  1. View 内の private 関数で導出 — 単体テストに ViewInspector 等が必要
  2. `IssueTab` の computed property — `detailState` を唯一の入力とする純粋導出
- **Selected Approach**: `IssueTab` に `displayTitle: String` を追加。`.loaded` かつ subject（前後空白トリム後）が非空ならタイトル、それ以外は `#\(id)` を返す。
- **Rationale**: steering「View は表示ロジックのみ、ロジックは VM/モデルへ」に整合。既存の `MinedockKitTests` の流儀（VM 単体テスト）でそのままテスト可能。
- **Trade-offs**: モデルクラスに表示文字列の知識が入るが、フォールバック規則は仕様の一部（要件 1.2/1.3/1.5）でありドメイン知識として妥当。
- **Follow-up**: 空白のみの subject を空扱いにするトリム挙動をテストで固定する。

### Decision: タイトル最大幅は 160pt の単一定数
- **Context**: 要件 3.1〜3.2 は「閉じるボタン・パディング含む全体バランスを考慮した単一の最大幅」を求める。
- **Alternatives Considered**:
  1. 120pt — 省略が頻発しタイトルの判別性が下がる
  2. 160pt — タブ全体幅 ≈ 196pt。幅 1000pt 超の中央ペインで 5 タブ程度が省略なしに近い形で並ぶ
  3. 240pt — ブラウザ相当だが、サイドバー併存レイアウトでは 3〜4 タブでスクロールが発生
- **Selected Approach**: ラベル `Text` の `maxWidth = 160pt`（タブ全体は padding 8×2 + spacing 4 + 閉じるボタン ≈ 16pt を加えて約 196pt が上限）。`IssueTabBarView` 内の private 定数として一元管理。
- **Rationale**: Minedock はサイドバー＋中央ペイン構成であり、中央ペイン実効幅（目安 700〜1100pt）で 3〜5 タブを省略少なく表示できるバランス点。
- **Trade-offs**: 非常に長いタイトルは早めに省略されるが、ツールチップで補完する。
- **Follow-up**: 実機確認で違和感があれば定数 1 箇所の変更で調整可能。

### Decision: ツールチップは「タイトル表示中は常時付与」
- **Context**: 要件 2.4。省略判定の実測は複雑さに見合わない（Research Log 参照）。
- **Selected Approach**: subject を表示しているタブの選択ボタンに `help(subject全文)` を常時付与。ID フォールバック表示中は付与しない。
- **Rationale**: 省略時に完全なタイトルを参照可能という要件を確実に満たし、非省略時にも害がない。実装・テストが単純。
- **Trade-offs**: 「省略時のみ表示」より厳密性は劣るが、要件は「省略時に参照可能」であり過剰表示は許容範囲。

### Decision: タブ選択ボタンへ `issueTab-\(id)` 識別子を追加
- **Context**: ラベルが可変文字列（タイトル）になると、UI テストからタブ選択ボタンをラベルで安定参照できなくなる。
- **Selected Approach**: 既存 `closeTab-\(id)` は不変。選択ボタンに `accessibilityIdentifier("issueTab-\(id)")` を追加。
- **Rationale**: 要件 4.4（既存識別性の維持）を守りつつ、命名規約（`closeTab-` と同型）に沿った参照点を先回りで用意。

## Risks & Mitigations
- 入れ子 ObservableObject の監視漏れによりラベルが更新されない — `IssueTabItemView` で `IssueTab` を直接 `@ObservedObject` し、単体テストで `detailState` 遷移ごとの `displayTitle` を固定
- `fixedSize()` 等の誤用で省略が効かない/短タイトルでタブが引き伸ばされる — レイアウト方針（`frame(maxWidth:)` + `lineLimit(1)` + `truncationMode(.tail)` のみ）を design.md に明記
- 既存 UI テスト（`closeTab-1`）の破壊 — 識別子は変更せず追加のみ。UI テストの回帰実行で確認

## References
- `.kiro/steering/structure.md` — 入れ子 ObservableObject の監視規約、View/VM 責務分離
- `MinedockKit/Features/IssueViewer/IssueTabBarView.swift` — 現行タブバー実装
- `MinedockKit/Features/IssueViewer/IssueViewModel.swift` — `IssueTab` / `loadDetail` / `applySavedIssue`
- `minedockUITests/IssueEditingUITests.swift` — `closeTab-1` 依存箇所
