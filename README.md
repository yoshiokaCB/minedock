# minedock

Redmine 閲覧用の macOS ネイティブアプリ（SwiftUI）。VS Code 風の 2 ペイン構成で、複数の Redmine サーバーのプロジェクト・チケット・Wiki を閲覧できる。

## 主な機能

- 複数 Redmine サーバーの登録・切替（API キーは Keychain に保存）
- プロジェクトツリー（遅延取得）／ローカルファイルツリー
- チケット閲覧（詳細・複数タブ・ステータス/担当者/優先度フィルタ）
- Wiki 閲覧（本文レンダリング・ページ内リンク遷移）
- 本文は Markdown（MarkdownUI）/ Textile（WKWebView）で描画、ライト/ダーク追従

※ 閲覧専用（作成・編集・削除は対象外）。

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

詳細な要件・設計は `.kiro/specs/redmine-client/`、プロジェクト規約は `.kiro/steering/` を参照。

## 使い方

サイドバーの「サーバーを追加」から 名前・URL・API キー・記法（Markdown / Textile）を入力。保存時に接続テストが実行される。API キーは Redmine の「個人設定 → API アクセスキー」で取得できる。
