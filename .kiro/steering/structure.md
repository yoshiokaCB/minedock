# Project Structure

## Organization Philosophy

機能ドメインごとにグループ化するフィーチャーファースト構成を基本とする。Xcode プロジェクト内では、役割（Model / View / ViewModel など）よりもドメイン単位でファイルをまとめることで、機能ごとの変更が局所化されるようにする。

## Target Topology

テスト容易性のため **2 ターゲット構成**を採用する。アプリ本体を起動・署名せずに大半のロジック・View を単体テストできるよう、コードは原則フレームワーク側に置く。

- **`MinedockKit`（framework）**: ドメインモデル・Service・ViewModel・SwiftUI View など実装の大半を保持。`@testable import MinedockKit` で単体テスト対象になる。型は原則 `internal`、アプリが直接呼ぶ最上位のみ `public`（例: `RootView`、`ShellCommands`）。
- **`minedock`（application）**: 薄い `@main` アプリシェル。`MinedockKit` を import し `RootView()` を表示するのみ。エントリーポイントと entitlements（App Sandbox / network.client / user-selected files）を持つ。
- **`MinedockKitTests`（unit-test）**: `MinedockKit` にリンクしアプリをホストしない高速な単体・統合テスト。
- **`minedockUITests`（ui-testing）**: `minedock` アプリを起動する XCUITest（実行には GUI セッションが必要）。

### プロジェクト生成（xcodegen）
**Location**: `project.yml`（git 管理） → `*.xcodeproj` は **生成物**（gitignore 済み）。  
**Purpose**: `.xcodeproj` は `xcodegen generate` で生成する。**ソースファイルを追加・削除したら必ず `xcodegen generate` を再実行**してからビルド/テストする。  
**SPM 依存**: `project.yml` の `packages:` に定義（例: swift-markdown-ui）。

## Directory Patterns

### アプリケーションシェル
**Location**: `/minedock/`  
**Purpose**: アプリターゲット。`@main` エントリーポイントと entitlements を含む。  
**Example**: `minedockApp.swift`, `minedock.entitlements`

### フレームワークルート / 共有コンポーネント
**Location**: `/MinedockKit/`（`App/`, `Core/` 配下に `Models/` `Common/` `Redmine/` `Security/` `Persistence/` `Rendering/` など）  
**Purpose**: 複数機能にまたがる共通ロジック・Service・横断的 UI、アプリ統合（`App/`）。  
**Example**: `MinedockKit/Core/Redmine/RedmineService.swift`, `MinedockKit/App/AppShellView.swift`

### 機能モジュール
**Location**: `/MinedockKit/Features/<FeatureName>/`  
**Purpose**: 各機能に関連する View / ViewModel をまとめる（フィーチャーファースト）。  
**Example**: `/MinedockKit/Features/IssueViewer/IssueViewModel.swift`, `IssueDetailView.swift`

### テスト
**Location**: `/MinedockKitTests/`（単体・統合）, `/minedockUITests/`（UI）  
**Purpose**: XCTest による単体・統合・UI テスト。プロダクションターゲットとは分離。

## Naming Conventions

- **ファイル名**: 型名と一致させる（UpperCamelCase）。例: `DashboardView.swift`
- **型（struct / class / enum / protocol）**: UpperCamelCase
- **変数・関数**: lowerCamelCase
- **テストファイル**: 対象ファイル名に `Tests` を付与。例: `DashboardViewModelTests.swift`

## Code Organization Principles

- View は表示ロジックのみを持ち、ビジネスロジックは ViewModel / Service に委譲する
- ViewModel は View に依存しない（テスト可能であること）
- 外部依存（ネットワーク、永続化など）はプロトコル経由で抽象化し、差し替え可能にする
- SwiftUI を優先し、AppKit は macOS 固有の API が必要な場合のみ使用する

---
_Document patterns, not file trees. New files following patterns shouldn't require updates_
