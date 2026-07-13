# Research & Design Decisions — ai-input-assist

## Summary
- **Feature**: `ai-input-assist`
- **Discovery Scope**: Extension（既存 macOS アプリへの外部サービス統合を伴う複合拡張 → フル discovery を実施）
- **Key Findings**:
  - AWS SDK for Swift（`awslabs/aws-sdk-swift`, 1.x 系・現行 1.7 系）の `AWSBedrockRuntime` モジュールが Converse / ConverseStream API を公式サポートしており、SigV4 署名・イベントストリーム（バイナリフレーミング）の自前実装を回避できる
  - 静的認証情報は `AWSSDKIdentity` の `StaticAWSCredentialIdentityResolver` で注入できるため、Keychain 由来のアクセスキーをそのまま利用可能。一方 `~/.aws` プロファイル読み取りは App Sandbox（本アプリは Sandbox + network.client のみ）と衝突するため、フェーズ1では静的キー方式に限定する
  - フェーズ1の 4 機能（校正/書換・要約・差分要約・下書き生成）はすべて「明示的なユーザーコンテンツ → プロンプトテンプレート → ストリーミングテキスト応答 → ユーザー確認による反映」という同一形状であり、単一の `AITask` → `AIService.stream` 契約へ一般化できる
  - 既存コードベースの編集セッションパターン（`*Session` + `hasUnsavedChanges` 集約 + `AppCoordinator` 破棄ゲート）と `expandedEditorHasUnappliedChanges` の dirty 集約機構は、AI 提案の未確定状態（要件 4.5）にそのまま流用できる

## Research Log

### AWS Bedrock を Swift から呼ぶ手段
- **Context**: Bedrock Converse API（ストリーミング応答）を macOS ネイティブアプリから安全に呼び出す実装方式の選定。
- **Sources Consulted**:
  - [Amazon Bedrock Runtime examples using SDK for Swift](https://docs.aws.amazon.com/sdk-for-swift/latest/developer-guide/swift_bedrock-runtime_code_examples.html)
  - [BedrockRuntimeClient.converseStream API reference](https://docs.aws.amazon.com/sdk-for-swift/latest/api/awsbedrockruntime/documentation/awsbedrockruntime/bedrockruntimeclient/conversestream(input:)/)
  - [ConverseStream - Amazon Bedrock API Reference](https://docs.aws.amazon.com/bedrock/latest/APIReference/API_runtime_ConverseStream.html)
  - [awslabs/aws-sdk-swift Releases](https://github.com/awslabs/aws-sdk-swift/releases)
- **Findings**:
  - `AWSBedrockRuntime` の `BedrockRuntimeClient` は `converse(input:)` / `converseStream(input:)` を提供。`ConverseStreamInput(inferenceConfig:messages:modelId:)` を送ると `response.stream`（`AsyncThrowingStream` 相当）から `.messagestart` / `.contentblockdelta(.text)` / `.messagestop` 等のイベントを `for try await` で逐次消費できる
  - `BedrockRuntimeClientTypes.Message(content: [.text(...)], role: .user)`、`InferenceConfiguration(maxTokens:stopSequences:temperature:topp:)`、`system` プロンプトは `ConverseInput.system: [.text(...)]` で指定可能（Converse API 共通契約）
  - クライアント生成は `BedrockRuntimeClient.BedrockRuntimeClientConfiguration(region:)`（async throws）→ `BedrockRuntimeClient(config:)`。SPM で `aws-sdk-swift` パッケージから `AWSBedrockRuntime`（+ `AWSSDKIdentity`）プロダクトのみ依存に加えればよい
  - 最新リリースは 1.7.x 系（活発にリリース継続中）
- **Implications**: SDK 採用で SigV4 署名と AWS イベントストリームのデコードを自前実装せずに済む。`BedrockClient` は SDK の薄いラッパーとしてプロトコル境界を切り、テストではモック実装に差し替える。

### 認証情報の注入と App Sandbox 制約
- **Context**: 要件 2.1「アクセスキー等またはプロファイル指定」を Keychain 保存（2.2）とどう両立させるか。
- **Sources Consulted**:
  - [Using AWS SDK for Swift credential providers](https://docs.aws.amazon.com/sdk-for-swift/latest/developer-guide/credential-providers.html)
  - [StaticAWSCredentialIdentityResolver（AWSSDKIdentity）](https://sdk.amazonaws.com/swift/api/awssdkidentity/1.0.7/documentation/awssdkidentity/staticawscredentialidentityresolver)
  - `minedock/minedock.entitlements`（App Sandbox / network.client / user-selected files のみ）
- **Findings**:
  - `AWSCredentialIdentity(accessKey:secret:sessionToken:)` → `StaticAWSCredentialIdentityResolver` → `config.awsCredentialIdentityResolver` で静的認証情報を注入できる。Keychain から復元した値をそのまま渡せる
  - プロファイル方式（`~/.aws/credentials` 読み取り）は Sandbox によりデフォルトでファイルアクセス不可。user-selected file の security-scoped bookmark を使えば技術的には可能だが、UI・永続化の複雑さが増す
- **Implications**: フェーズ1は「アクセスキー ID + シークレット（+ 任意のセッショントークン）」を Keychain に保存する静的キー方式のみをサポートする（要件 2.1 の「または」を満たす）。プロファイル指定は Non-Goal として明記。

### 疎通確認（要件 2.6）の実現方法
- **Context**: 認証情報保存時の接続テストで「認証・リージョン・モデル ID」の妥当性を検証したい。
- **Sources Consulted**: Bedrock API リファレンス（Converse / ListFoundationModels）、既存の `RedmineService.testConnection`（`/users/current.json` を叩く軽量検証）パターン。
- **Findings**:
  - `ListFoundationModels` は control-plane（`AWSBedrock` モジュール）で別プロダクト依存・別 IAM 権限（`bedrock:ListFoundationModels`）が必要。実行権限（`bedrock:InvokeModel*`）の検証にはならない
  - `maxTokens: 1` の最小 Converse リクエストなら、認証・リージョン・モデル ID・InvokeModel 権限を 1 回で同時検証できる（コストはほぼゼロ）
- **Implications**: 疎通確認は「設定中のモデルへの最小 Converse リクエスト」で実装する（`BedrockStreamingClient.verify(connection:)`）。追加モジュール依存を増やさない。

### Bedrock エラー分類と既存エラーハンドリング方針との整合
- **Context**: 要件 9.4–9.6（認証失敗・レート制限・タイムアウトの区別表示）。既存は `AppError`（discriminated union）+ `EditingErrorText` によるメッセージ変換。
- **Sources Consulted**: Bedrock Runtime API エラー仕様（AccessDeniedException / ThrottlingException / ModelTimeoutException / ValidationException / ServiceUnavailableException 等）、`MinedockKit/Core/Common/AppError.swift`。
- **Findings**:
  - Bedrock のエラーは Redmine の HTTP エラーと分類軸が異なる（モデル未対応リージョン、スロットリング、モデルタイムアウト等）。`AppError` に混ぜると Redmine 系エラー表示と文脈が混線する
- **Implications**: AI 専用の `AIError`（discriminated union）を新設し、`EditingErrorText` と同型の `AIErrorText` でメッセージ化する。既存方針（列挙型でエラー正規化 → View でメッセージ変換 → `MessageRow` 表示）はそのまま踏襲。

### 既存コードベースの統合ポイント分析
- **Context**: brownfield 統合。AI 提案の適用/破棄と未保存変更ゲートの整合（要件 4）、設定 UI の置き場所、要約表示の置き場所。
- **Sources Consulted**: `AppCoordinator.swift` / `WindowDiscardGate.swift` / `DescriptionEditSession.swift` / `CommentComposeView.swift` / `IssueComposerViewModel.swift` / `AppShellView.swift` / `ServerStore.swift` / `KeychainService.swift` / `RedmineService.swift` / `minedockApp.swift`。
- **Findings**:
  - 編集セッション（`DescriptionEditSession` 等）は `draft` / `SaveState` / `hasUnsavedChanges` を持ち、`expandedEditorHasUnappliedChanges: Bool` という「外部コンポーネントの未確定変更を集約するフラグ」を既に持つ。AI 提案の未確定状態も同型のフラグで集約でき、`AppCoordinator` の破棄ゲート（`hasAnyUnsavedChanges` → `PendingDiscard`）に自動的に乗る
  - アプリには現状 `Settings` scene が無い（`minedockApp` は `WindowGroup` + `ShellCommands` のみ）。AI 設定はアプリ全体共通なので、macOS 標準の `Settings` scene（Cmd+,）を新設するのが自然。ただし `AppCoordinator` はウィンドウ（`RootView`）ごとに生成されるため、AI 設定状態はコーディネータ外のプロセス共有オブジェクトとして保持する必要がある
  - 設定の永続化は `FileServerStore`（app-support 配下 JSON + シリアルキュー）が確立パターン。秘密情報は Keychain（`kSecClassGenericPassword`, service=bundleId, account=キー）に分離するパターンも `KeychainService` で確立済み
  - `RedmineService` はドメインモデルを `Result<_, AppError>` で返す actor ファサード。AI 層も「プロトコル + actor 実装 + Result/AsyncStream」で同型に揃える
- **Implications**: 新規レイヤは既存パターンの相似形（Store: JSON+Keychain 分離 / Service: protocol+actor / UI 状態: `*Session` ObservableObject / エラー: 列挙型+Text 変換）で設計し、学習コストと逸脱を最小化する。

## Architecture Pattern Evaluation

| Option | Description | Strengths | Risks / Limitations | Notes |
|--------|-------------|-----------|---------------------|-------|
| A. AWS SDK for Swift 採用 + プロトコル境界ラッパー | `AWSBedrockRuntime` を `BedrockStreamingClient` プロトコルで包む | SigV4/イベントストリーム実装不要、公式保守、ConverseStream 対応 | 依存グラフが大きくビルド時間増、SDK 型が境界に漏れないよう注意 | **採用** |
| B. 自前 HTTP + SigV4 署名 | URLSession で Converse REST を直叩き | 依存ゼロ、バイナリサイズ最小 | SigV4 と `application/vnd.amazon.eventstream` デコードの自前実装は高リスク・高コスト | 却下（ストリーミングのフレーミング実装が特に重い） |
| C. 機能ごとに専用サービス（校正 Service / 要約 Service…） | ユースケース単位で縦割り | 各機能が独立 | プロンプト以外は同一処理の重複。フェーズ2-3 で乗算的に増殖 | 却下（一般化 `AITask` で吸収） |

## Design Decisions

### Decision: Bedrock アクセスは AWS SDK for Swift（AWSBedrockRuntime）を採用
- **Context**: ストリーミング応答（要件 9.1）には AWS イベントストリームのデコードが必要。
- **Alternatives Considered**: 上表 A / B。
- **Selected Approach**: SPM で `aws-sdk-swift` の `AWSBedrockRuntime` + `AWSSDKIdentity` を `MinedockKit` に追加。`DefaultBedrockStreamingClient` が SDK 呼び出しを閉じ込め、上位には SDK 型を一切露出しない。
- **Rationale**: 署名・ストリーミングの正しさを公式実装に委譲。SPM 優先の steering 方針にも合致。
- **Trade-offs**: 初回ビルド時間・依存サイズの増加。SDK は 1.x で API 安定。
- **Follow-up**: 実装時に SDK の最新 1.x を固定し、`xcodegen generate` 後のビルド時間を確認する。

### Decision: 4 機能を単一の `AITask` → `AIService.stream` 契約へ一般化
- **Context**: design-synthesis の Generalization レンズ。校正・書換・要約・差分要約・下書き生成は「テキスト入力 → プロンプト → ストリーミングテキスト出力」の変種。
- **Selected Approach**: `AITaskKind`（列挙）+ `AITask`（system/user プロンプト + 推論パラメータ）を `AIPromptCatalog`（純関数）が構築し、`AIService.stream(_:)` が唯一の実行口となる。フェーズ2-3 は `AITaskKind` とカタログの追加のみで拡張できる。
- **Rationale**: インターフェースを一般化しつつ実装は現要件の範囲に留める。プロンプトが純関数になり単体テスト可能。
- **Trade-offs**: 構造化出力（下書き生成の件名/説明分離)はテキスト出力のパースで対応する必要がある（下記 Decision 参照）。

### Decision: AI 設定はプロセス共有の `AISettingsController` + `Settings` scene
- **Context**: 要件 1.2/2.5（アプリ全体で共通）。`AppCoordinator` はウィンドウごとに生成される。
- **Alternatives Considered**:
  1. `AppCoordinator` に設定状態を持たせる — 複数ウィンドウ間で不整合、Settings scene から参照不可
  2. サイドバー内のサーバー編集 UI に相乗り — サーバー単位設定と誤認される
- **Selected Approach**: `MinedockKit` にプロセス共有のコンポジションルート（`AIEnvironment.shared`：`AISettingsController` + `AIService` + 各 Store）を置き、`minedockApp` に `Settings` scene を追加して `AISettingsView` を表示。各ウィンドウの View ツリーには `environmentObject` で配布する。テストは共有インスタンスを使わず個別に構築する。
- **Rationale**: macOS 標準の設定 UI（Cmd+,）に載り、「アプリ全体共通」という設定スコープが UI 上も明確になる。
- **Trade-offs**: 共有インスタンスという静的状態が 1 点増える（DI 可能な形に限定し、`static let shared` は既定組み立てのみに使う）。

### Decision: 認証情報は専用 `AICredentialStore`（Keychain）に単一レコードで保存
- **Context**: 既存 `KeychainService` はサーバー ID をキーにした Redmine API キー専用の契約。
- **Selected Approach**: `BedrockCredential`（accessKeyId / secretAccessKey / sessionToken?）を JSON エンコードし、`kSecClassGenericPassword`（service = bundleId + ".ai", account = "aws-bedrock"）で 1 レコード保存する `AICredentialStore` プロトコルを新設。設定 JSON（`AIConfigurationStore`）には秘密情報を一切含めない。
- **Rationale**: 既存契約を汚さず、責務境界（Redmine 資格情報 vs AWS 資格情報）を明確化。アプリ全体で 1 セットという要件 2.5 に合致。
- **Trade-offs**: Keychain 実装が 2 系統になるが、実装は既存 `SystemKeychainService` の相似形で小さい。

### Decision: 疎通確認は最小 Converse リクエスト（maxTokens=1）
- **Context**: 要件 2.6。
- **Selected Approach**: 設定中の region / modelId / 認証情報で `converse` を 1 トークン上限で実行し、成功/失敗（`AIError` 分類つき）を返す。
- **Rationale**: 実際の実行権限とモデル到達性を 1 リクエストで同時検証。追加依存なし。
- **Trade-offs**: ごく僅かな課金が発生し得る（1 トークン未満）。設定画面にその旨は表示しない（無視できるコスト）。

### Decision: 下書き生成の構造化出力は「区切りマーカー形式 + パーサ」
- **Context**: 要件 7.2（件名 + 構成された説明文）。Converse の tool-use/JSON モードはモデル依存が強く、ストリーミング表示と両立しにくい。
- **Selected Approach**: プロンプトで「1 行目: `件名: ...`、区切り行 `---`、以降説明文」の固定フォーマットを指示し、ストリーミング中は生テキストをプレビュー表示、完了時に `IssueDraftProposalParser`（純関数）で `IssueDraftProposal(subject:description:)` に分解する。パース失敗時は全文を説明文として扱い件名は空（ユーザー編集前提のためフェイルソフト）。
- **Rationale**: モデル非依存・ストリーミング両立・テスト容易。
- **Trade-offs**: モデルがフォーマット指示を外す可能性 → フェイルソフトなフォールバックで吸収。

### Decision: 「前回閲覧時点」は新設 `IssueViewHistoryStore` が所有
- **Context**: 要件 6.5。既存にチケット閲覧履歴の永続化は存在しない。
- **Selected Approach**: `FileServerStore` と同型のファイル永続化 Store（serverId + issueId → lastViewedAt）を `Core/Persistence` に新設。`IssueViewModel` が詳細ロード成功時に「直前の値をタブ状態へ退避してから」更新することで、同一セッション内の差分要約起点を保つ。
- **Rationale**: キャッシュ（TTL で消える `CacheStore`）とは寿命が異なるため別 Store が必要。
- **Trade-offs**: 永続化ファイルが 1 つ増える。エントリ数は実用上小さく上限管理は初期実装では省略（肥大化時に LRU を検討）。

### Decision: プロファイル指定・属性推薦はフェーズ1実装から除外
- **Context**: 要件 2.1 の「またはプロファイル指定」、要件 7.6（Where 句・任意）。
- **Selected Approach**: 静的アクセスキー方式のみサポート（Sandbox 制約）。属性推薦は `AITaskKind` の拡張で将来対応可能な設計に留め、フェーズ1では実装しない。
- **Rationale**: Sandbox との衝突回避・スコープ制御。いずれもインターフェースレベルで拡張余地を確保済み。

## Risks & Mitigations
- **aws-sdk-swift の依存サイズ・ビルド時間増** — 必要プロダクト（AWSBedrockRuntime / AWSSDKIdentity）のみ依存に追加。CI/ローカルの初回ビルド時間を実装タスクで計測
- **モデル ID とリージョンの不整合（モデル未提供リージョン等）** — 疎通確認で事前検証し、`AIError.invalidRequest` として設定見直しを促すメッセージを表示
- **レート制限（ThrottlingException）** — `AIError.rateLimited` に分類し再試行導線を提示。自動リトライはフェーズ1では行わない（ユーザー操作起点の単発リクエストのため）
- **長大チケットの入力超過（コンテキスト長）** — `AIInputBudget` で入力文字数に上限を設け、古いジャーナルから切り詰めて「一部省略」をプロンプトに明示
- **ストリーミング中断の確実性（要件 1.7 / 9.3）** — `DefaultAIService` が進行中 Task をレジストリ管理し、`cancelAll()` / セッションの `cancel()` で Swift Concurrency のキャンセルを SDK ストリームまで伝播。単体テストでモックストリームの中断を検証
- **秘密情報の漏えい（ログ・設定ファイル）** — `BedrockCredential` は `CustomStringConvertible` でマスクし、設定 JSON へは書かない。設定画面は保存済みシークレットを再表示しない（要件 2.3）

## References
- [Amazon Bedrock Runtime examples using SDK for Swift](https://docs.aws.amazon.com/sdk-for-swift/latest/developer-guide/swift_bedrock-runtime_code_examples.html) — ConverseStream の Swift 実装例（イベント消費パターンの根拠）
- [ConverseStream - Amazon Bedrock API Reference](https://docs.aws.amazon.com/bedrock/latest/APIReference/API_runtime_ConverseStream.html) — ストリーミングイベント契約
- [Using AWS SDK for Swift credential providers](https://docs.aws.amazon.com/sdk-for-swift/latest/developer-guide/credential-providers.html) — StaticAWSCredentialIdentityResolver
- [StaticAWSCredentialIdentityResolver API](https://sdk.amazonaws.com/swift/api/awssdkidentity/1.0.7/documentation/awssdkidentity/staticawscredentialidentityresolver) — 静的認証情報注入
- [awslabs/aws-sdk-swift](https://github.com/awslabs/aws-sdk-swift) / [Releases](https://github.com/awslabs/aws-sdk-swift/releases) — バージョン確認（1.7.x 系）
- `.kiro/steering/tech.md` / `structure.md` — 既存パターン（Service actor / 編集セッション / 破棄ゲート / DesignTokens）
