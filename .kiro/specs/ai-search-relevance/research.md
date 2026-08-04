# Research & Design Decisions: ai-search-relevance

## Summary

- **Feature**: `ai-search-relevance`
- **Discovery Scope**: Extension（既存 ai-search-discovery 検索パイプラインの改造 / Light Discovery + 外部 API 仕様の追加確認）
- **Key Findings**:
  - Redmine の `/search.json` は**結果順序を仕様として定めていない**。公式 wiki（Rest Search）にソート指定パラメータも順序保証も記載がない。したがって票数同数時のタイブレークを「サーバー返却順」に依存させると決定性（要件 11.5）が保証できない。観測順は「同一入力に対して同一応答が返る限りにおいて決定的」な二次キーとしてのみ使い、最終キーには ID を置く。
  - `/issues.json` のリスト応答は `description` を含み `RedmineMapper.issue(from:)` がマップ済みのため、要件 3.2（抜粋ではなくチケット実体）は**追加 API 呼び出しなし**で満たせる。候補 100 件・`limit=100` なら固定集合の取得は 1 リクエストで完結する。
  - `RelevanceRankingParser.parse(_:allowedIds:)` が score `0...100` 検証と `allowedIds` 検証を実装済みで、要件 3.5 / 10.3 を新規パーサーなしで満たす。**未言及候補を落とすのは呼び出し側（`RelatedIssuesSession` の `compactMap` + `score >= 30`）であり、パーサーではない**。したがって再利用可能で、検索側は「順序統合の純関数」を別に持てばよい。
  - `DefaultRedmineService` / `RedmineAPIClient` はいずれも actor だが、`URLSession` の `await` 点でアクター再入が起こるため、`withTaskGroup` による `/search.json` の fan-out は実際に HTTP が重畳する。並列化のために新たな nonisolated 層を切る必要はない。
  - `project.yml` の `sources` はディレクトリ glob のため、Swift ファイルの追加は `xcodegen generate` の再実行のみで足りる。JSON リソースを足す場合のみ `resources:` の配線が必要 → ゴールデンセットを Swift 定数にする決定（決定 6）の根拠。

## Research Log

### R3: `/search.json` の結果順序仕様

- **Context**: 票数同数時のタイブレークに「各クエリ内での順位」を使えるか（要件 2.4 / 11.5）。
- **Sources Consulted**: Redmine 公式 wiki `Rest_Search`、`rest_api`。
- **Findings**:
  - サポートされるパラメータは `q` / `offset` / `limit` / `scope` / `all_words` / `titles_only` / `open_issues` / `attachments` および種別フラグ（`issues` / `news` / `wiki_pages` ほか）。**ソート指定パラメータは存在しない**。
  - 応答フィールドは `id` / `title` / `type` / `url` / `description` / `datetime`、ルートに `total_count` / `offset` / `limit` / `type`。
  - 結果順序についての記述は**ドキュメント上に一切ない**（実装上は概ね更新日時降順だが、契約ではない）。
- **Implications**:
  - タイブレークは `票数降順 → 各クエリ内の最良順位（観測値）昇順 → チケット ID 昇順` の 3 段とし、**最終キーを ID 昇順にすることで全順序を保証**する。サーバー順序が変わっても順序が未定義になることはない。
  - `open_issues` は今回スコープ外（ステータス条件は `/issues.json` 側のフィルタで表現済み）。
  - `all_words` は展開クエリ 1 本の内部では `true`（AND）を維持し、OR 相当は複数クエリで表現する（論点 6 の決着）。`RelatedIssuesSession` が `allWords: false` を使うのは「単一の件名から広く候補を拾う」用途であり、クエリ展開がある検索では不要かつノイズ源になる。

### R1: リランキングのトークン量と `maxTokens`

- **Context**: 候補 50 件のリランキング出力が現行 `maxTokens = 1_024` に収まらない（gap-analysis 1.2）。
- **Findings（見積り）**:
  - 出力 1 件は `{"id":12345,"score":87,"reason":"..."}`。`reason` を日本語 40 字以内に制約すると 1 件あたり概ね 55〜75 トークン。50 件で **3,000〜3,800 トークン**。
  - 入力は 1 候補あたり `ID + 件名（〜60 字）+ 説明冒頭（200 字）+ ステータス + 担当者 + 更新日` ≒ 300 字。日本語を 1 字 ≒ 1 トークンで見積もると 50 件で **約 15,000 トークン**。Claude 系モデルのコンテキスト長に対して十分小さい。
- **Implications**:
  - `searchReranking` の `maxTokens` は **4,096**（出力見積りの約 1.1〜1.3 倍のヘッドルーム）。
  - `reason` の長さ制約をプロンプトで明示（40 字以内）し、出力トークンの上振れを抑える。
  - 説明冒頭は専用定数 `searchRerankDescriptionMaxCharacters = 200`（既存 `discoveryExcerptMaxCharacters = 300` とは別）。
  - 候補件数上限は `searchRerankCandidateMaxCount = 50`。実測値は実装フェーズで `AIService` のフェイク経由ではなく実 Bedrock で 1 度確認する（フォローアップ）。

### R2: `/search.json` の並列実行本数

- **Context**: 展開クエリの並列 fan-out がサーバー負荷やレート制限に触れないか。
- **Findings**: Redmine 本体にレート制限機構は標準では存在せず、逆プロキシ側の設定に依存する。実測はローカル Docker Redmine でのみ可能で、本設計時点では未検証。
- **Implications**: クエリ本数上限を **5 本**（`searchQueryCandidateMaxCount = 5`）に固定し、同時実行数もそれと同数に留める。上限の引き上げは実測後の別変更とする。部分失敗（要件 1.6）を許容する戻り値型を持つため、1 本が 429/5xx で落ちても検索は継続する。

### R4: 精度指標の定義

- **Context**: 要件 11.3 の「再現率」「上位 N 件の適合率」の算出定義。
- **Findings / 定義**:
  - `Recall = |expected ∩ results| / |expected|`（results は最終表示順序の全件）
  - `Precision@N = |expected ∩ prefix(results, N)| / min(N, |results|)`
  - N は既定 5（1 ページ目冒頭で目的に到達できるか、という要件 3 の Objective に対応）。
- **Implications**: 指標算出は**テストターゲット側の純関数**として持つ（プロダクションに出荷しない）。ゴールデンケースは「クエリ展開あり/なし × リランキングあり/なし」の 4 通りで同一ケースを回し、指標の差分を assert する。

### R5: 提示 UI（要件 1.9 / 3.7）

- **Context**: 実行クエリとスコア・理由の表示手段。
- **Findings**: `Core/DesignSystem` に `Chips`（`ChipView` / `StatusChip`）、`Card`、`MessageRow`、`LoadingRow` が既にあり、`RelatedIssuesPanel` がスコア表示の先例を持つ。
- **Implications**: 新規 UI プリミティブは作らない。実行クエリは Chip 群、スコア/理由は結果カード内の副次行、通知は `MessageRow` に集約する。

## Architecture Pattern Evaluation

| Option | Description | Strengths | Risks / Limitations | 判定 |
|--------|-------------|-----------|---------------------|------|
| A: 既存コンポーネント拡張中心 | `SearchViewModel` に展開・マージ・リランクを実装 | 新規ファイル最小 | VM が 450 行超に肥大。マージ／順序統合が private となり要件 2.4 / 3.3 / 11.5 の単体テストが書けない | 不採用 |
| B: 新規 `SearchPipeline` コンポーネント群 | パイプラインを型で表現し VM を薄くする | 要件 6 を型で表現できる | steering の `*Session` パターンから外れる新抽象。actor 境界の再設計コスト | 不採用 |
| C: ハイブリッド（純関数 / セッション / 状態機械 / Service） | 責務を Core 純関数・Features セッション・VM 状態機械・Service 取得へ分配 | アルゴリズムを純関数テストで直接検証。セッションは既存写経。Service 追加はテスト側 `extension RedmineService` の既定実装で既存フェイクに波及しない | VM の状態機械は依然として増える | **採用（ユーザー決定済み）** |

## Design Decisions

### Decision: AI 呼び出しを 2 回に統合し、プロンプトを 2 種持つ

- **Context**: 「解釈 → クエリ展開 → リランキング」で直列 3 回になるとレイテンシが体感を壊す（論点 1）。
- **Selected Approach**: 1 回目＝**統合解釈**（自然文モードはフィルタ抽出＋クエリ展開、キーワードモードはクエリ展開のみ）、2 回目＝リランキング。プロンプトは `searchPlan` の mode 分岐で 2 種。
- **Trade-offs**: 1 プロンプトの出力スキーマが `queries` + フィルタ項目の複合になり、パースの失敗粒度が粗くなる。→ `queries` とフィルタを**独立に劣化**させる（`queries` だけ壊れていればフィルタは活かす、逆も同様）ことで緩和する。
- **Follow-up**: 既存 `SearchInterpretationSession` / `AITaskKind.searchInterpretation` / `AIPromptCatalog.searchInterpretation` は統合先に吸収して削除する。`SearchInterpretation` 型と `SearchInterpretationParser` はフィルタ部分のパースに再利用する。

### Decision: 候補切り詰めは「マージ直後・フィルタ適用前」に行う

- **Context**: gap-analysis 5.1 論点 4。切り詰め位置で再現率と API 呼び出し回数がトレードオフになる。
- **Alternatives Considered**:
  1. マージ直後に 100 件へ切り詰め → `/issues.json` 1 回でフィルタ適用（要件 2.3 → 2.6 の記述順）
  2. 候補を 100 件超保持 → `/issues.json` をチャンク分割実行してフィルタ → その後に切り詰め
- **Selected Approach**: **1 を採用**。マージ結果を票数降順に並べた上で先頭 100 件（`PageRequest.maxLimit` ＝ Redmine の `issue_id` 上限）へ切り詰め、1 リクエストで `/issues.json` を叩く。
- **Rationale**:
  - 要件 2.3 / 2.6 の記述順に一致し、要件 5.1（候補集合を確定させてからリランク）を 1 往復で満たす。
  - 案 2 は API 呼び出しが候補数/100 回に増え、チャンク単位の部分失敗が「固定集合の非決定性」を生む（要件 11.5 と衝突）。
  - 切り詰めで落ちるのは**票数が最小の候補**であり、複数クエリでヒットした有望候補は必ず残る。強いフィルタで最終件数が減る副作用は、切り詰め発生を UI 通知（要件 2.8 / 5.4）で可視化することで許容する。
- **Trade-offs**: フィルタが強い場合に最終件数が想定より少なくなる。緩和は将来の別変更（フィルタ条件を `/search.json` 側へ前倒しする等）に委ねる。

### Decision: 中断意味論を 2 系統に分離し、ロールバックスナップショットを stage-1 コミットで破棄する

- **Context**: `SearchViewModel.cancelActiveRun(restoringResults: true)` が要件 4.5（リランキング中断時に表示中の結果を変更しない）と真っ向から衝突する。
- **Alternatives Considered**:
  1. 世代 ID を 2 本（`activeRunID` と `activeRerankID`）持ち、リランク中断は後者のみ無効化する
  2. 世代 ID は 1 本のまま、`resultsStateBeforeRun`（ロールバック用スナップショット）を **stage-1 の結果コミット時点で nil にする**
- **Selected Approach**: **2 を採用**。加えて `SearchRunPhase`（`idle` / `planning` / `fetching` / `reranking`）を公開し、UI の「中断」ボタンの意味をフェーズで切り替える。
- **Rationale**: スナップショットが存在しない＝巻き戻し不能、という不変条件だけで要件 4.5 が成立する。ID を 2 本持つと「rerank だけ生きている run」という中間状態の整合を別途保つ必要があり、要件 4.6（新検索が先行リランクを適用しない）の検証点も増える。1 本の `activeRunID` を新検索で更新するだけで 4.6 は自動的に満たされる。
- **Trade-offs**: `resultsStateBeforeRun` の破棄タイミングが暗黙の契約になるため、VM の単体テストで「リランク中断後も結果が残る」ケースを明示的に固定する。

### Decision: リランキング対象の選抜は票数順、順序の基準線は Redmine 返却順

- **Context**: 固定集合が最大 100 件、リランキング対象は 50 件（決定 5）。どの 50 件を選ぶか、および「元の順序」の定義。
- **Selected Approach**:
  - **基準線順（baseline order）** := `/issues.json` が返した順序（`sort=updated_on:desc`）。段階 1 の表示順であり、リランク失敗・中断時に維持される順序（要件 3.6 / 4.5 / 8.5 / 10.5 の「Redmine が返した順序」）。
  - **リランキング対象** := 固定集合のうち**票数順の上位 50 件**。更新日順の上位 50 件より関連度の事前確率が高い。
  - **最終順序** := AI が言及した候補（score 降順・同点は AI 出力順）→ 残り全件を基準線順で末尾（要件 3.3 / 3.4）。
- **Trade-offs**: 表示の基準線（更新日順）と選抜基準（票数順）が異なるため、「なぜこの 50 件か」がユーザーから見えにくい。→ 票数はデバッグ情報として保持するが UI には出さず、切り詰め通知のみ出す。

### Decision: チップ編集による再検索でのクエリ集合の扱い

- **Context**: 要件 7.3 は「再解釈のための AI リクエストを送信しない」。しかしクエリ展開も同じ AI 呼び出しに含まれるため、再展開はできない。一方で要件 7.6 はキーワード削除が検索に反映されることを期待する。
- **Selected Approach**:
  - `criteria.keywords` が**変化していない**チップ編集（プロジェクト / ステータス / 担当者 / 期間の調整）→ 保持済みの展開クエリをそのまま再利用する。フィルタは `/issues.json` 側で効くため再現率は維持される。
  - `criteria.keywords` が**変化した**チップ編集 → 展開クエリを破棄し、`criteria.keywords` を連結した**単一クエリ**へ縮退する。クエリ展開が適用されていない旨を通知する。
  - いずれの場合も検索意図（元の自然文）は保持したままリランキングを実行する（要件 7.2）。
- **Rationale**: 決定的で説明可能。AI リクエストを増やさず（7.3）、キーワード削除が確実に効く（7.6）。
- **Trade-offs**: キーワードチップを編集した瞬間だけ再現率が落ちる。通知で可視化し、新しい自然文での再検索を促す。

### Decision: ゴールデンセットは Swift 定数としてテストターゲットに埋め込む

- **Context**: `project.yml` は `sources` をディレクトリ glob で拾うが、JSON リソースは `resources:` の明示配線が必要（論点 7）。
- **Selected Approach**: `MinedockKitTests/SearchGoldenSet.swift` に `[SearchGoldenCase]` の静的配列として保持し、指標算出も同ターゲットの純関数（`SearchRelevanceMetrics`）に置く。
- **Rationale**: xcodegen の配線変更ゼロ、`Bundle` 解決の失敗モードゼロ、型検査でケースの整合が守られる。
- **Trade-offs**: 非エンジニアがケースを追加しにくい。当面ケース数は 8〜12 件を想定し、規模が増えたら JSON 化を再検討する。

## Risks & Mitigations

- **R1 の実トークン量が見積りを超える** — `maxTokens = 4_096` で不足した場合、出力が途中で切れて JSON パースに失敗する。→ パース失敗は要件 10.5 により「Redmine 順維持」へ縮退するため検索は壊れない。実装フェーズで実 Bedrock による 1 回の実測を行い、必要なら `searchRerankCandidateMaxCount` を 30 へ下げる。
- **中断意味論の変更が既存テストと衝突** — `SearchViewModelTests` の巻き戻し前提のケースが壊れる。→ 「巻き戻しは stage-1 コミット前に限る」を明示したテストへ再定義する（タスク側で既存テストの更新を明示的に計上）。
- **`SearchInterpretationSession` の削除がリグレッションを生む** — `AppCoordinator.presentSearch` / `SearchPanelView` / `AIDiscoveryCrossCuttingTests` が参照している。→ 置換先 `SearchPlanningSession` が同一の `AIResponsePhase` / `cancel()` 契約を保つことで差分を局所化する。
- **並列 fan-out がテストで非決定的になる** — `DiscoveryRedmineServiceSpy` の呼び出し順インデックス引き当てが破綻する。→ クエリ文字列キーの辞書引き当てへ拡張（要件 11.5 の前提条件）。
- **`AITaskKind` の `Hashable` 化** — テストモックのタスク種別キー引き当てに必要。`RewriteStyle` / `SearchInputMode` はいずれも `String` raw value を持つため準拠は機械的だが、将来 associated value に非 Hashable 型を足せない制約が入る。

## References

- [Rest Search - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Search) — `/search.json` のパラメータ・応答フィールド。ソート指定なし・順序保証なしの根拠（R3）
- [Rest Issues - Redmine](https://www.redmine.org/projects/redmine/wiki/Rest_Issues) — `/issues.json` の `issue_id` / `sort` / `limit` 仕様（固定集合の 1 リクエスト取得）
- [Rest api - Redmine](https://www.redmine.org/projects/redmine/wiki/rest_api) — 認証・ページネーションの共通仕様
- `.kiro/steering/ai-integration.md` — AI セッションパターン、送信前ガード、プロンプトカタログ規約
- `.kiro/specs/ai-search-relevance/gap-analysis.md` — ブラウンフィールド在庫、衝突点、Option C の推奨根拠
