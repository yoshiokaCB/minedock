# Research & Design Decisions — ui-modernization

## Summary
- **Feature**: `ui-modernization`
- **Discovery Scope**: Extension（既存システムの視覚的リデザイン。Light Discovery + 追加技術調査）
- **Key Findings**:
  - WKWebView の背景透過は macOS では公式 API がなく、KVC の `drawsBackground=false` が事実上の標準手法。CSS 側でも `background-color: transparent` を併用する二段構えが必要
  - macOS 14 では `.windowStyle(.hiddenTitleBar)` + `NavigationSplitView` + `.toolbar` の組み合わせで「タイトルバー透過 + フルハイトサイドバー + 統合ツールバー」を SwiftUI のみで実現できる（macOS 15 専用 API は不要）
  - `NavigationSplitView` のサイドバー列は macOS では既定で NSVisualEffectView のサイドバーマテリアル（vibrancy）が適用される。子ビューに不透明背景を敷かない限り、明示的な `Material` 指定は不要
  - デザイントークンのライト/ダーク対応はアセットカタログなしで `NSColor(name:dynamicProvider:)` → `Color(nsColor:)` により実現できる。同一トークンから Textile 用 CSS のカラーパレット（hex 文字列）も導出することで SwiftUI / WebView の配色を単一定義に統一できる

## Research Log

### ウィンドウクローム: タイトルバー透過 + フルハイトサイドバー + 統合ツールバー（macOS 14）
- **Context**: 要件 1.1-1.3。deployment target が macOS 14.0 のため、macOS 15+ の `containerBackground(for: .window)` / `toolbarBackgroundVisibility` / `toolbarVisibility` は使用不可。
- **Sources Consulted**:
  - [macOS full height sidebar window (Medium)](https://medium.com/@bancarel.paul/macos-full-height-sidebar-window-62a214309a80)
  - [How to hide toolbar in macOS App's window in SwiftUI (Ardent Swift)](https://ardentswift.com/posts/macos-hide-toolbar/)
- **Findings**:
  - `NavigationSplitView` は macOS では既定でサイドバーの `allowsFullHeightLayout` 相当が有効になり、サイドバーがウィンドウ上端（タイトルバー領域）まで到達する
  - `.windowStyle(.hiddenTitleBar)`（macOS 11+）でタイトルテキストを消しタイトルバーをコンテンツと一体化できる。トラフィックライト（閉じる/最小化/拡大）は残る
  - `.toolbar { ToolbarItem(...) }` を detail 側コンテンツへ付与すると統合ツールバー（unified toolbar）にアクションが載る。サイドバー開閉トグルは `NavigationSplitView` が自動で提供する
  - AppKit へ降りる方法（`titlebarAppearsTransparent` 等）もあるが、SwiftUI 宣言のみで要件を満たせるため不要
- **Implications**: `minedockApp.swift` の `.windowStyle(.titleBar)` → `.hiddenTitleBar` 変更と、`AppShellView` への `.toolbar` 追加のみでシェル要件を実現する。`WindowDiscardGate`（NSWindowDelegate プロキシ）はウィンドウスタイル変更の影響を受けない（delegate 機構は styleMask と独立）が、実装後に破棄確認ダイアログの回帰確認を行う。

### WKWebView の背景透過（カード内 Textile 描画）
- **Context**: 要件 7.2 / 9.1。チケット詳細・Wiki の Textile 本文をカード上に載せる際、WKWebView の白背景（ダークモードでは特に目立つ）がカード背景と衝突する。
- **Sources Consulted**:
  - [Change the default white background color of osx appkit wkwebview to transparent (Medium)](https://medium.com/@clyapp/transparentchange-the-default-white-background-color-of-mac-wkwebview-to-transparent-b059b7f48f8f)
  - [FB7539179: WKWebView should have a setting to not draw its background (feedback-assistant)](https://github.com/feedback-assistant/reports/issues/81)
  - [WkWebView always comes up with white background? (Apple Developer Forums)](https://developer.apple.com/forums/thread/121139)
- **Findings**:
  - macOS の WKWebView には背景を描画しない公式 API がない（Apple も FB7539179 で認識済み）。KVC `webView.setValue(false, forKey: "drawsBackground")` がコミュニティ標準の回避策で、macOS 10.12 以降長期に安定
  - `underPageBackgroundColor`（macOS 12+）は「ページ下のオーバースクロール領域」の色であり、ページ本体（body）の背景は塗られたままになるため単独では不十分
  - KVC で描画を止めても、HTML 側の `body { background-color: ... }` が指定されていればその色で塗られる。完全透過には CSS 側を `transparent` にする必要がある
- **Implications**: `TextileWebView.makeNSView` で KVC により `drawsBackground=false` を設定（`responds(to:)` 相当の防御は不要だが、キー変更に備え将来の macOS で無害に失敗するよう `setValue` のみで副作用を閉じる）。`TextileRenderer` の CSS は `body { background-color: transparent }` とし、文字色・リンク色をデザイントークン由来の hex で注入する。フォールバック: 透過が効かない環境ではトークンのカード背景色 hex を明示指定する退避パスを用意する（実装時に目視検証）。

### NavigationSplitView サイドバーの Material / vibrancy（macOS 14）
- **Context**: 要件 2.1。サイドバーに半透明マテリアルを適用したい。
- **Sources Consulted**: Apple HIG（sidebar）、既存コード（`ProjectTreeView` は `List(.sidebar)` 使用、`AppShellView` の sidebar は `VStack` コンテナ）
- **Findings**:
  - macOS の `NavigationSplitView` サイドバー列には既定で NSVisualEffectView によるサイドバーマテリアルが適用される。`List(.sidebar)` の行背景は透明で、マテリアルが透ける
  - サイドバー内の子ビュー（`VStack`、セグメントピッカー、`ServerSidebarView` の `List`）が不透明背景を持たなければ追加指定は不要。明示的に `.background(Material...)` を重ねると二重乗算で濁るため避ける
- **Implications**: サイドバーのリデザインでは「不透明背景を敷かない」ことを制約として明文化する。`ServerSidebarView` の `List` は `.scrollContentBackground(.hidden)` で背景を抜き、マテリアルを透過させる。

### デザイントークンのライト/ダーク対応（アセットカタログなし）
- **Context**: 要件 3.4 / 2.4。プロジェクトにアセットカタログが存在せず、xcodegen 構成へ新規追加するより Swift コードで完結させたい。
- **Sources Consulted**: AppKit `NSColor(name:dynamicProvider:)` 公式ドキュメント、SwiftUI `Color(nsColor:)`
- **Findings**:
  - `NSColor(name:dynamicProvider:)` は現在の `NSAppearance` に応じて解決される動的カラーを生成でき、`Color(nsColor:)` で SwiftUI へ橋渡しできる。外観切替時は AppKit が自動で再解決するため、SwiftUI 側の再描画（`colorScheme` 変更）と整合する
  - セマンティックカラー（`.primary`、`.secondary`、`NSColor.textBackgroundColor` 等）を基底に、差分のみ dynamicProvider で定義すれば追従漏れを最小化できる
  - Textile CSS 用には動的カラーをそのまま使えないため、`AppTheme`（light/dark）を引数に取る hex パレット関数をトークン側に併設し、単一ソースから両系統へ供給する
- **Implications**: `DesignTokens.Colors` は `Color`（動的）を、`DesignTokens.webPalette(for: AppTheme)` は hex 文字列を返す 2 面構成とする。既存のテーマファンアウト（`AppCoordinator.applyTheme` → Issue/Wiki VM 再レンダリング）はそのまま CSS 再注入経路として機能する。

### MarkdownUI テーマとの整合
- **Context**: 要件 7.5 / 9.2。Markdown 描画は swift-markdown-ui の既定テーマが `colorScheme` に自動追従している。
- **Findings**:
  - MarkdownUI の既定テーマ（`.basic`）はシステムセマンティックカラーを使用しており、トークンのセマンティックカラー方針と整合する。カスタムテーマ注入は可能だが、既定で要件（外観追従・判読性）を満たす
- **Implications**: MarkdownUI には手を入れず、周囲のレイアウト（カード・余白）のみトークン化する。Markdown と Textile の見た目差異が問題になった場合のみ `markdownTheme` カスタマイズを後続改善とする（本スペックのスコープ外）。

### grouped Form の TextField 右寄せ問題（既知）
- **Context**: 要件 8.3 / 10.1。macOS の `.formStyle(.grouped)` はラベル付き `TextField` の値を強制右寄せする。
- **Findings**: プロジェクト実装メモより確立済み。`labelsHidden()` + `prompt` 指定でのみ左寄せにできる（`IssueComposerView` で適用済み）。
- **Implications**: コンポーザー・サーバー編集フォームのリデザインでもこのワークアラウンドを維持する。ラベルを視覚的に出したい場合はセクションヘッダーまたは独立 `Text` で表現する。

### 選択中プロジェクトの追跡（機能例外）
- **Context**: 要件 1.5-1.7。ツールバーの新規チケット作成は対象プロジェクトが必要だが、現状 `AppCoordinator.presentIssueComposer(project:)` はプロジェクトツリーのコンテキストメニューからのみ呼ばれ、「選択中プロジェクト」という状態が存在しない。
- **Findings**: `ProjectTreeViewModel` / `ProjectTreePanelView` に選択状態はない（コード検索で確認）。`ProjectNodeRow` の操作起点は DisclosureGroup の展開/折りたたみとコンテキストメニューのみ。
- **Implications**: `AppCoordinator` に `@Published selectedProject: Project?` を追加し、プロジェクト行の操作（展開/折りたたみ・行クリック）で更新する。「選択中」の定義は「ユーザーが最後に操作したプロジェクト行」とする。サーバー切替時は必ず `nil` へリセットする（別サーバーのプロジェクトを対象にした作成を防ぐ不変条件）。

## Architecture Pattern Evaluation

| Option | Description | Strengths | Risks / Limitations | Notes |
|--------|-------------|-----------|---------------------|-------|
| A: 画面ごとに直接スタイル修正 | 各 View のハードコード値をその場で調整 | 変更が小さい | 一貫性が保てず要件 3.2/4.4 を満たせない | 不採用 |
| B: 完全なテーマエンジン導入 | Environment 注入型の Theme プロトコル + カスタム MarkdownUI テーマ | 拡張性最大 | 過剰設計。見た目のみの刷新に対し変更面積とリスクが大きい | 不採用 |
| C: トークン + コンポーネント基盤 → シェル → 画面順次適用（採用） | `Core/DesignSystem/` に静的トークンと小さな再利用コンポーネントを整備し、シェル→画面の順で file-by-file 適用 | 単一定義で一貫性担保、各ステップで UITest グリーンを維持できる、変更が局所化 | トークン設計を誤ると後続画面で手戻り | ユーザー承認済み（Option C ハイブリッド） |

## Design Decisions

### Decision: ウィンドウスタイルは `.hiddenTitleBar` + SwiftUI `.toolbar` のみで実現する
- **Context**: 要件 1.1-1.3 を macOS 14 API 範囲で満たす必要がある。
- **Alternatives Considered**:
  1. AppKit 直接操作（`titlebarAppearsTransparent` / `styleMask` 変更）— `WindowDiscardGate` と同様の NSWindow フックを追加
  2. `.windowStyle(.hiddenTitleBar)` + `.toolbar`（SwiftUI 宣言のみ）
- **Selected Approach**: 2。`minedockApp.swift` のシーン修飾子変更と `AppShellView` の `.toolbar` 追加で完結させる。
- **Rationale**: AppKit フックはウィンドウ復元・`WindowDiscardGate` との相互作用リスクがあり、SwiftUI 宣言で要件を満たせる以上不要。
- **Trade-offs**: タイトルテキストが消える（本アプリはタブラベルで文脈提示しており問題なし）。
- **Follow-up**: トラフィックライトとサイドバー先頭コンテンツの重なりを実装時に目視確認。`WindowDiscardGate` の破棄確認、`-ApplePersistenceIgnoreState` 下の UITest 起動を回帰確認。

### Decision: トークンは静的プロパティの名前空間 enum、色は dynamicProvider ベース
- **Context**: 要件 3.1-3.4。アセットカタログなし・macOS 14・internal アクセスレベル。
- **Alternatives Considered**:
  1. アセットカタログ + `Color("token")` — xcodegen へのリソース追加とタイプセーフ性喪失
  2. EnvironmentKey 注入型 Theme struct — 動的テーマ切替が要件にない中で過剰
  3. `enum DesignTokens`（caseless）+ `NSColor(name:dynamicProvider:)`（採用）
- **Selected Approach**: 3。コンパイル時参照・型安全・ライト/ダーク自動解決。Web 用 hex パレットも同 enum から供給。
- **Rationale**: 見た目のみの刷新に必要十分。View からの参照が `DesignTokens.Spacing.md` のように自己文書化される。
- **Trade-offs**: ユーザー定義テーマ等の将来拡張には Environment 化のリファクタが必要（Non-Goal）。
- **Follow-up**: 単体テストで light/dark の hex パレット差分とトークン参照の網羅を検証。

### Decision: チップ配色は名前/isClosed ベースのマッピング + 未知値フォールバック
- **Context**: 要件 4.1/4.2/4.4。Redmine API の `IssueStatus(id,name,isClosed)` / `priorityName: String?` は色情報を持たない。ステータス名・優先度名はサーバー管理者が自由に定義できる。
- **Alternatives Considered**:
  1. ステータス ID の固定マップ — サーバーごとに ID が異なり破綻
  2. 名前の正規化マッチング（日英の代表名）+ `isClosed` + フォールバック（採用）
- **Selected Approach**: 2。`isClosed == true` → 中立（グレー）を最優先。優先度は代表名（低/Low, 通常/Normal, 高/High, 急いで/Urgent, 今すぐ/Immediate）をトーンへ写像し、未知値は中立トーン。
- **Rationale**: どのサーバーでも判読可能な表示を保証しつつ、代表的な構成では意味色が付く。
- **Trade-offs**: カスタム名のステータス/優先度は中立表示になる（安全側）。
- **Follow-up**: マッピングは純粋関数として単体テストで検証。

### Decision: Textile CSS はトークン由来パレットで生成し、body 背景は透過
- **Context**: 要件 9.2/9.3/7.5、2.4。CSS ハードコード色（#ffffff/#1e1e1e 等）がトークンと二重管理になる。
- **Selected Approach**: `TextileRenderer.css(for:)` を `DesignTokens.webPalette(for:)` から生成する形へ変更し、`background-color: transparent` + KVC `drawsBackground=false` で下地（カード/ウィンドウ背景）を透過させる。
- **Rationale**: 配色の単一定義化（3.3）とカード埋め込み表示（7.2）の両立。テーマ切替は既存の `applyTheme` ファンアウト → HTML 再生成の経路をそのまま使う（9.3）。
- **Trade-offs**: KVC は非公開プロパティ依存。将来 macOS で無効化された場合は白背景に戻るのみ（機能退行なし）で、その際はパレットの背景 hex 明示にフォールバックする。
- **Follow-up**: ライト/ダーク双方でカード上の Textile 表示を目視検証。`TextileRenderer` の CSS 生成は単体テストで hex 注入を検証。

### Decision: 「選択中プロジェクト」は AppCoordinator が所有し、サーバー切替でリセット
- **Context**: 要件 1.5-1.7（承認済みの機能例外）。
- **Selected Approach**: `AppCoordinator.selectedProject: Project?`（`@Published private(set)`）。更新経路は `ProjectTreeView` の行操作コールバック → `coordinator.selectProject(_:)` のみ。`selectServerNow` で `nil` リセット。ツールバーボタンは `selectedProject != nil && activeContext != nil` で活性化。
- **Rationale**: 調停は AppCoordinator 経由という steering の配線規約に準拠。ViewModel のビジネスロジック（11.4）には触れない。
- **Trade-offs**: 「選択」はハイライト付きの正式な選択状態ではなく「最後に操作した行」の追跡（視覚的な選択表示はリスト標準ハイライトに委ねる）。
- **Follow-up**: コーディネータ単体テスト（選択追跡・サーバー切替リセット・未選択時の無効化）を追加。

## Risks & Mitigations
- `.hiddenTitleBar` によるウィンドウ挙動の副作用（復元・破棄確認ゲート・XCUITest のウィンドウ参照）— シェル変更を独立ステップとし、その時点で UITest 全件を実行して切り分ける
- WKWebView 透過 KVC が将来 OS で無効化 — 退行は「白背景」のみ。パレット背景 hex 明示のフォールバックパスを CSS 生成に残す
- サイドバーへの Material 明示追加による二重乗算・vibrancy 喪失 — 「不透明背景を敷かない」制約を実装ノートに明記し、目視レビュー項目とする
- XCUITest がラベル文字列・要素型（textViews / secureTextFields / disclosureTriangles）に依存 — 設計で「維持必須インベントリ」を明文化し、各画面ステップの完了条件に UITest グリーンを含める
- チップ・カード導入による `staticTexts` 解決の変化（例: 「説明」見出し）— 見出しは `Text` のまま維持し、装飾はコンテナ側に付与する

## References
- [macOS full height sidebar window (Medium)](https://medium.com/@bancarel.paul/macos-full-height-sidebar-window-62a214309a80) — hiddenTitleBar + フルハイトサイドバー構成
- [How to hide toolbar in macOS App's window in SwiftUI (Ardent Swift)](https://ardentswift.com/posts/macos-hide-toolbar/) — macOS 14/15 のツールバー可視性 API の差異
- [WKWebView 透過の回避策 (Medium)](https://medium.com/@clyapp/transparentchange-the-default-white-background-color-of-mac-wkwebview-to-transparent-b059b7f48f8f) — drawsBackground KVC
- [FB7539179 (feedback-assistant/reports #81)](https://github.com/feedback-assistant/reports/issues/81) — 公式 API 不在の裏付け
- [Apple Developer Forums thread 121139](https://developer.apple.com/forums/thread/121139) — WKWebView 白背景問題
