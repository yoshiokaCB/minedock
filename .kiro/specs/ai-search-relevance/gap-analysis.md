# Gap Analysis: ai-search-relevance

本仕様は新規機能追加ではなく、ai-search-discovery（フェーズ2）で実装済みの検索パイプラインの改造である。
`SearchViewModel` → `RedmineService.searchIssues` → `RedmineAPIClient.search`/`issues` の 2 段ハイブリッド検索に、
「クエリ展開」「候補マージ」「リランキング」「ローカルページング」を差し込む。

## 1. 主要な発見

### 1.1 有利な発見（追加コストが小さい点）

- **要件 3.2（抜粋ではなくチケット実体を入力に使う）は追加 API 呼び出しなしで満たせる**。`/issues.json` のリスト応答には `description` が含まれ、`RedmineMapper.issue(from:)` が既にマップしている。`status` / `assignedTo` / `updatedOn` も同一リクエストで取得済み。候補 100 件・limit=100 なら固定集合の取得は 1 リクエストで完結する。
- `RedmineService.searchIssueCandidates(_:query:projectIdentifier:limit:allWords:)` が既に存在し、クエリ 1 本あたりの `/search.json` 実行にそのまま流用できる（`allWords` も制御可、404 は `.unsupported` へ正規化）。
- `RelevanceRankingParser.parse(_:allowedIds:)` は score 0...100 検証と `allowedIds` 検証を行っており、**要件 3.5 と 10.3 を既に満たす**。
- `AIStructuredTaskRunner.runAccumulating(_:)`、`AIService`（actor）の送信前ガードと `cancelAll()` は無改修で要件 8.1/8.2/8.3/9.5 を満たす。
- テストターゲット側 `ServerManagementTestSupport.swift` の `extension RedmineService` が既定実装を提供しているため、**`RedmineService` プロトコルにメソッドを追加しても既存フェイク 9 個は無改修で済む**。
- 検索の UI テストは存在しないため、UI 変更の破壊リスクは単体テストに限定される。

### 1.2 衝突・要注意点

- **中断意味論の衝突**: `SearchViewModel.cancelActiveRun(restoringResults: true)` は直前の結果状態へ巻き戻す。要件 4.5（リランキング中断時は表示中の Redmine 順結果を変更しない）と真っ向から衝突する。中断経路を「検索全体の中断」と「リランキングのみの中断」に分離する必要がある。
- **`queryText` は検索意図の保持先に使えない**。`@Published` で TextField に双方向バインドされており、ユーザー編集で意図が壊れる。要件 7 は独立した保持フィールドを要求する。
- **予算定数の衝突**: 候補集合上限 100 件（要件 2.3/5）に対し、既存 `AIInputBudget.discoveryCandidateMaxCount = 20`、`relatedIssuesRanking` の `maxTokens = 1_024` では 100 件のリランキング出力を収容できない。検索専用の予算定数と `maxTokens` の再設定が必須。
- **`RelatedIssuesSession` は反面教師**: `score >= 30` フィルタ＋`compactMap` で未言及候補を落とす。要件 3.3/3.4（件数不変・末尾保持）には検索専用のマージ処理が別途必要。
- **入力モードの概念がコードに存在しない**。現状 `submit()` は `settingsController.isEnabled` の真偽だけで分岐している。
- **部分成功を表す戻り値型がない**。現行 `Result<_, AppError>` は単一失敗しか表現できず、要件 1.6（一部クエリ失敗時の継続）を満たせない。
- **テストフェイクの順序依存**: `DiscoveryRedmineServiceSpy` は `candidateResults` を呼び出し順インデックスで返す。並列 fan-out では完了順が不定になるため、クエリ文字列をキーにした引き当てへの拡張が必須（要件 11.5 の決定性に直結）。`SessionAIServiceMock` も `AITaskKind` キーの応答引き当てにすると堅牢。

## 2. 要件別ギャップ種別（要約）

| 要件 | ギャップ種別 |
|---|---|
| 1.1-1.4 クエリ候補生成・並列実行 | Missing（新プロンプト・新パーサー・新予算定数・`withTaskGroup` fan-out） |
| 1.5 / 2.5 HTTP 414 回避 | ほぼ既存（`candidateSearchQueryMaxCharacters = 200`、`issueIds.prefix(100)`） |
| 1.6 部分失敗の継続 | Missing（部分成功を表す戻り値型の新設） |
| 1.8 展開失敗時の単一クエリ縮退 | 既存流用可（現行 `searchIssues` を縮退経路として温存） |
| 1.9 / 2.8 / 3.7 / 5.4 提示・通知 | Missing (UI) |
| 2.1-2.4 マージ・票数・切り詰め・タイブレーク | Missing（新規純関数） |
| 2.6 フィルタ適用 / 2.7 候補 0 件で AI 送信しない | 既存 |
| 3.1-3.2 リランキング | Missing（新プロンプト・新入力型・新セッション） |
| 3.3-3.4 未言及候補の末尾保持・件数不変 | Missing（既存実装は逆に落とす） |
| 3.5 対象外 ID 除外 | 既存（`allowedIds`） |
| 3.6 失敗時に Redmine 順維持 | Constraint（中断経路の分離が必要） |
| 4.1-4.6 2 段階表示 | Missing（リランク専用フェーズ、`isProcessing` の意味分解） |
| 5.1-5.3 候補固定＋ローカルページング | Missing（`Page<Issue>` 生成責務の移動、`loadNextPage` の 2 系統分岐） |
| 5.5 AI OFF は従来ページング | 既存（温存） |
| 6.1-6.5 統一パイプライン | Unknown（入力モードの表現方法が未決） |
| 7.1-7.6 検索意図の保持 | Missing（独立フィールド＋更新規則） |
| 8.1-8.7 縮退 | 概ね既存 + 通知の多重化 |
| 9.1-9.6 送信最小化 | Constraint（候補件数・maxTokens の予算衝突） |
| 10.1-10.5 構造化出力検証 | Missing（クエリ展開用パーサー） |
| 11.1-11.5 ゴールデンセット | Missing（資産・キー引きフェイク・指標算出・決定性） |

## 3. 実装アプローチ

### Option A: 既存コンポーネントの拡張中心
`SearchViewModel` に展開・マージ・リランクを実装し、`searchIssues` のシグネチャを拡張。
新規ファイルは最小だが、VM が 209 行 → 450 行超に肥大し、マージ／順序統合が VM の private メソッドになるため要件 2.4 / 3.3 / 11.5 のアルゴリズム単体テストが書きづらい。

### Option B: 新規パイプラインコンポーネント群
`SearchPipeline` を新設し VM を薄くする。要件 6 を型で表現できるが、責務境界と actor 境界の再設計コストが高く、既存 `*Session` パターン（steering の `ai-integration.md`）から外れる新抽象を導入することになる。

### Option C: ハイブリッド（**推奨**）
責務を「純関数（Core）／AI セッション（Features）／状態機械（VM）／Redmine 取得（Service）」へ分けて配置する。

- **Core/AI**: クエリ展開プロンプト＋パーサー、検索リランキング用プロンプト＋入力型（`DiscoveryCandidate` とは別型）、`AITaskKind` の case 2 種、検索専用の `AIInputBudget` 定数
- **Core（純関数）**: 候補の和集合マージ＋票数＋決定的タイブレーク＋切り詰め、AI 順序と Redmine 順序の安定マージ（未言及を末尾保持）→ 要件 2.4 / 3.3 / 3.4 / 11.5 を純関数テストで直接検証できる
- **Features/Search**: `SearchInterpretationSession` と同型の 2 セッション（クエリ展開・リランキング）
- **Core/Redmine**: 「複数クエリで候補集合を取得し、フィルタ適用済みの `[Issue]` を一括で返す」メソッドを 1 本追加（既存 `searchIssues` は AI OFF 経路として温存）
- **SearchViewModel**: 2 系統（AI 有効＝固定集合＋ローカルページング／AI 無効＝従来）の状態機械、世代管理、検索意図の保持のみ

**段階実装**: (1) クエリ展開＋マージ → (2) 候補固定＋ローカルページング → (3) リランキング＋2 段階表示 → (4) ゴールデンセット。各段で独立に価値が出るため途中で止めても壊れない。

## 4. 工数とリスク

| 区分 | 評価 |
|---|---|
| 総合工数 | **L（1〜2 週間）** |
| クエリ展開＋マージ | M（並列化と決定的マージがやや厄介） |
| 候補固定＋ローカルページング | M（`Page<Issue>` 生成責務の移動、既存テストの再定義） |
| リランキング＋2 段階表示 | L（世代管理・中断意味論の再設計が中心） |
| ゴールデンセット | M（フェイクのキー引き化と指標算出） |
| 総合リスク | **Medium**（技術的未知は少ない。不確実性は ①予算/トークン上限の実測未確認 ②入力モードの仕様未決 ③中断意味論の変更が既存テストと衝突 の 3 点） |
| プライバシー/送信ガード | Low（`AIService` のガードと `cancelAll()` は横断テスト済み） |
| Redmine 互換性 | Low-Medium（並列 `/search.json` は既存 API の反復。レート制限は未検証） |

## 5. 設計フェーズへの申し送り

### 5.1 先に決めるべき論点

1. **AI 呼び出し回数**: 「解釈 → クエリ展開 → リランキング」で直列 3 回にするか、解釈とクエリ展開を 1 プロンプトに統合して 2 回に抑えるか。統合する場合はプロンプトを 2 種（フィルタ込み／クエリのみ）用意する形になる。
2. **入力モードの表現方法（最重要）**: ①明示トグル UI、②入力文からの自動判定、③AI ON/OFF への読み替え。③は要件 8.1 と矛盾するため採れない。
3. **リランキング対象件数と予算**: (a) 検索専用定数（例: 候補 50 件・説明 200 字）を新設し超過分は Redmine 順のまま末尾に残す（要件 3.3 の仕組みで自然に吸収）／(b) 100 件を 2 チャンクに分けて 2 回リランクしスコア統合。`maxTokens` は現行 1_024 では不足。
4. **切り詰めのタイミング**: 「マージ直後に 100 件へ切り詰め → フィルタ適用」（要件 2.3/2.6 の記述順）だと強いフィルタで最終件数が激減する。代替は「候補を 100 件超保持 → `/issues.json` をチャンク実行してフィルタ → その後に切り詰め」（再現率は上がるが API 呼び出しが増える）。
5. **中断意味論の分離**: ①検索全体の中断（結果巻き戻し）と ②リランキングのみの中断（表示中の Redmine 順を維持＝要件 4.5）に分ける。`SearchPanelView` の「中断」ボタンの意味もフェーズによって変わる。
6. **`all_words` の扱い**: 展開クエリ 1 本の内部は AND のままで OR は複数クエリで表現するのか。`RelatedIssuesSession` は `allWords: false` を使っており方針が分岐しうる。
7. **ゴールデンセットの置き場所**: xcodegen 管理のため JSON リソース追加は `project.yml` の resources 設定が必要。Swift 定数として埋め込む方が配線コストが低い。

### 5.2 Research Needed

- **R1**: 候補 50〜100 件（件名＋説明冒頭＋ステータス＋担当者＋更新日）をリランキングへ渡した場合の実トークン量・レイテンシ・適切な `maxTokens`。チャンク分割の要否判断に必要。
- **R2**: `/search.json` を 3〜5 本並列実行した際のサーバー負荷／レート制限の実挙動（ローカル Docker Redmine で確認可能）。妥当なクエリ本数上限の根拠。
- **R3**: `/search.json` の結果順序仕様（関連度順か更新日時順か）。票数同数時のタイブレークで「各クエリ内順位」を使えるかの前提。
- **R4**: 精度指標の定義（Recall = 期待ヒット ID のうち最終結果に含まれた割合、Precision@N = 上位 N 件中の期待 ID 割合）とゴールデンセットの規模・作り方。
- **R5**: 要件 1.9（実行クエリの提示）と 3.7（スコア・理由の提示）の UI 表現。既存 `ChipView` / `Card` / `MessageRow` で足りるか、`RelatedIssuesPanel` を参考にできるか。

### 5.3 主要な改修対象ファイル

- `MinedockKit/Features/Search/SearchViewModel.swift`（状態機械・世代管理・検索意図・ローカルページング）
- `MinedockKit/Features/Search/SearchPanelView.swift`（`SearchPanelState` の分解、結果行、通知、リランク中断）
- `MinedockKit/Core/Redmine/RedmineService.swift`（146-192 行 `searchIssues`、488-493 行 `normalizedKeywords`）
- `MinedockKit/Core/AI/AIPromptCatalog.swift`（22-31 行 `AIInputBudget` 定数）
- `MinedockKit/Core/AI/AIPromptCatalogDiscovery.swift`（30-45 行 `relatedIssuesRanking` の `maxTokens`）
- `MinedockKit/Core/AI/AIDiscoveryInputs.swift`（検索専用入力型の追加）
- `MinedockKit/Core/AI/AITask.swift`（`AITaskKind` の case 追加）
- `MinedockKitTests/AIDiscoveryTestSupport.swift`（`DiscoveryRedmineServiceSpy` のキー引き化）
- `MinedockKitTests/SessionAIServiceMock.swift`（タスク種別キーの応答引き当て）
- `MinedockKitTests/ServerManagementTestSupport.swift`（63 行〜の `extension RedmineService` に新メソッド既定実装）

### 5.4 推奨

**Option C（ハイブリッド）**。理由は、①マージ・順序統合という アルゴリズム部分を純関数として切り出すことが要件 2.4 / 3.3 / 3.4 / 11.5（決定性・件数不変）の検証コストを劇的に下げる、②AI セッションは `SearchInterpretationSession` の写経で済み steering 規約に沿う、③`RedmineService` へのメソッド追加はテスト側 `extension RedmineService` の既定実装により既存フェイクへ波及しない、④4 段階の段階実装で最もリスクの高いリランキング＋2 段階表示を最後に隔離できる。
