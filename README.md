# minedock

Redmine クライアントの macOS ネイティブアプリ（SwiftUI）。VS Code 風の 2 ペイン構成で、複数の Redmine サーバーのプロジェクト・チケット・Wiki を扱える。閲覧を中心に、チケットの作成・編集にも対応。

## 主な機能

- 複数 Redmine サーバーの登録・切替（API キーは Keychain に保存）
- プロジェクトツリー（遅延取得）／ローカルファイルツリー
- チケット閲覧（詳細・複数タブ・ステータス/担当者/優先度フィルタ、TTL キャッシュ）
- チケット編集・作成（説明文の編集、コメントの追加・編集、新規起票）
  - 楽観的競合検知（他ユーザーの更新を検出して上書き確認）
  - 未保存変更の破棄確認（タブ切替・ウィンドウクローズ・アプリ終了をゲート）
- Wiki 閲覧（本文レンダリング・ページ内リンク遷移）
- 本文は Markdown（MarkdownUI）/ Textile（WKWebView）で描画、ライト/ダーク追従
- デザイントークンベースの統一 UI（ダークモード対応）

※ チケットの削除・ステータス変更等のフィールド更新は現状対象外。

## 必要環境

- macOS / Xcode（フル。Command Line Tools のみは不可）
- [xcodegen](https://github.com/yonsm/XcodeGen)（`brew install xcodegen`）

## セットアップ・実行

```bash
# .xcodeproj を生成（ソース追加・削除のたびに実行）
xcodegen generate

# 単体・統合テスト（アプリ起動不要・高速）
xcodebuild test -project minedock.xcodeproj -scheme MinedockKit -destination 'platform=macOS'

# アプリをビルド
xcodebuild build -project minedock.xcodeproj -scheme minedock -destination 'platform=macOS'

# Xcode で開く場合
open minedock.xcodeproj
```

`.xcodeproj` は `project.yml` からの生成物のため git 管理しない。

## 構成

2 ターゲット構成（テスト容易性のためロジック・View を framework 側に集約）。

- `MinedockKit/` — framework。実装の大半（`Core/`・`Features/`・`App/`）
- `minedock/` — 薄い `@main` アプリシェル
- `MinedockKitTests/` — 単体・統合テスト / `minedockUITests/` — UI テスト

機能ごとの要件・設計・タスクは `.kiro/specs/`（redmine-client / issue-editing / tab-title-display / ui-modernization）、プロジェクト規約は `.kiro/steering/` を参照。

## 使い方

サイドバーの「サーバーを追加」から 名前・URL・API キー・記法（Markdown / Textile）を入力。保存時に接続テストが実行される。API キーは Redmine の「個人設定 → API アクセスキー」で取得できる。

## 開発の進め方

cc-sdd による Kiro 流のスペック駆動開発（詳細は `CLAUDE.md`）。steering（`.kiro/steering/`）をプロジェクトの Source of Truth とし、機能追加はスペック（`.kiro/specs/{feature}/`）単位で進める。

### 機能追加のフロー

1. **steering との整合確認**: 機能アイディアを AI に伝え、steering（product / tech / structure）との矛盾を確認する。生成エージェントは steering を「正」として要件を steering 側に寄せてしまうため、矛盾検出は spec 生成前にこのステップで行う
2. **方針レベルの矛盾は steering を先に修正**: 製品前提や技術方針の意図的な転換（例: 閲覧専用 → 編集対応）は、spec-init の前に steering を修正しレビュー・コミットする。実装パターンレベルの内容は先回りして書かず、実装後の同期に任せる（未実装の内容を steering に書くと実装完了まで steering が実態と乖離するため）
3. **スペック作成**: `/kiro:spec-init` →（方針転換がある場合は説明文に明記）→ `/kiro:spec-requirements` → `/kiro:spec-design` → `/kiro:spec-tasks`。各フェーズで人間がレビュー・承認する（3 フェーズ承認）
4. **実装**: `/kiro:spec-impl` で TDD 実装。必要に応じて `/kiro:validate-impl` で検証
5. **完了時の後始末**:
   - `tasks.md` の全タスクがチェック済みであることを確認し、`spec.json` の `phase` を `"implemented"` に更新
   - `/kiro:steering` で steering を同期（新しい実装パターン・技術決定を取り込む）
   - README 等の周辺ドキュメントと実態の乖離がないか確認

### 原則

- **Golden Rule**: 既存パターンに従うだけの新規コードは steering 更新を必要としない。steering を変えたくなったら、それは単なる機能追加ではなくアーキテクチャ判断のシグナル — 人間のレビューを通す
- 機能ローカルな例外・逸脱は steering を触らず `design.md` に理由を明記する。後に標準化されたら同期時に steering へ昇格させる
- 進捗確認は `/kiro:spec-status {feature}` でいつでも可能
