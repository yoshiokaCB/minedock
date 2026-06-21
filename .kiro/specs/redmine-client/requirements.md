# 要件定義書

## はじめに

minedock は macOS 向けのネイティブアプリケーションであり、Redmine との REST API 連携を中心機能として、複数の Redmine インスタンスへのアクセス、チケット・Wiki の閲覧、AI による文章支援を統合したデスクトップツールです。レイアウトは VS Code に近い4ペイン構成（左：プロジェクトツリー、中央：コンテンツ表示、右：AIチャット、下：ターミナル）を採用します。

## スコープ

- **対象範囲**: Redmine REST API 連携、複数サーバー管理、チケット/Wiki 閲覧、ローカルファイル閲覧
- **対象外**: Redmine サーバー自体の管理・設定変更、チケットの作成・編集・削除（将来拡張として考慮可）、AIチャット統合、ターミナル表示
- **隣接システム**: Redmine REST API サーバー

## 要件

### 要件 1: Redmine サーバー管理

**目的:** Redmine ユーザーとして、複数の Redmine サーバーを登録・切り替えたい。そうすることで、異なる組織やプロジェクトの情報に一つのアプリからアクセスできる。

#### 受け入れ基準

1. The minedock app shall allow users to register multiple Redmine server connections, each with a name, base URL, API key, and content format (Markdown / Textile).
2. When ユーザーがサーバー設定を保存したとき、the minedock app shall 入力された URL と API キーを使って接続テストを実行し、結果をユーザーに通知する。
3. When ユーザーがサーバーリストから別のサーバーを選択したとき、the minedock app shall プロジェクトツリーとコンテンツ表示を選択したサーバーのデータに切り替える。
4. If Redmine サーバーへの接続が失敗したとき、the minedock app shall エラーメッセージをユーザーに表示し、再試行の手段を提供する。
5. The minedock app shall 登録済みサーバーの接続情報を macOS のセキュアストレージ（Keychain）に保存する。
6. The minedock app shall ユーザーがサーバー登録時に選択した記法（Markdown / Textile）をサーバー定義として保持し、本文レンダリングに用いる。

---

### 要件 2: プロジェクトツリー表示

**目的:** Redmine ユーザーとして、プロジェクトの階層構造をツリー形式で閲覧したい。そうすることで、目的のプロジェクトやチケット・Wiki に素早くアクセスできる。

#### 受け入れ基準

1. When アプリ起動時またはサーバー切り替え時、the minedock app shall 選択中の Redmine サーバーからプロジェクト一覧を取得し、左ペインにツリー形式で表示する。
2. When ユーザーがツリー上のプロジェクトを展開したとき、the minedock app shall そのプロジェクト配下のチケット一覧および Wiki ページ一覧を取得して表示する。
3. The minedock app shall プロジェクトツリーにタブ切り替えを設け、「Redmine」と「ローカルファイル」を切り替えられるようにする。
4. When ユーザーが「ローカルファイル」タブを選択したとき、the minedock app shall macOS のファイルシステムをブラウズできるディレクトリツリーを表示する。
5. While データ取得中、the minedock app shall ローディングインジケーターを表示する。

---

### 要件 3: チケット閲覧

**目的:** Redmine ユーザーとして、チケットの詳細情報を中央エリアで閲覧したい。そうすることで、タスク内容や進捗を効率よく確認できる。

#### 受け入れ基準

1. When ユーザーがプロジェクトツリーのチケットを選択したとき、the minedock app shall 中央エリアにチケット詳細（題名、説明、ステータス、担当者、優先度、期日、コメント一覧）を表示する。
2. The minedock app shall チケット説明・コメントの Textile または Markdown 記法をレンダリングして表示する。
3. When ユーザーが中央エリアで複数チケットを開いたとき、the minedock app shall タブ形式で並べ、タブ間を切り替えられるようにする。
4. If チケットデータの取得に失敗したとき、the minedock app shall エラー内容を中央エリアに表示し、再読み込みボタンを提供する。
5. The minedock app shall チケット一覧をステータス・担当者・優先度でフィルタリングできる手段を提供する。

---

### 要件 4: Wiki 閲覧

**目的:** Redmine ユーザーとして、プロジェクトの Wiki ページを閲覧したい。そうすることで、プロジェクトのドキュメントや仕様書に素早くアクセスできる。

#### 受け入れ基準

1. When ユーザーがプロジェクトツリーの Wiki ページを選択したとき、the minedock app shall 中央エリアに Wiki 内容をレンダリングして表示する。
2. The minedock app shall Wiki 内のリンクをクリックすると関連ページへナビゲートできるようにする。
3. When ユーザーが Wiki ページを開いたとき、the minedock app shall ページの最終更新日時と更新者を表示する。
4. If Wiki ページの取得に失敗したとき、the minedock app shall エラーメッセージと再読み込みの手段を提供する。

---

### 要件 5: レイアウトと UI

**目的:** ユーザーとして、VS Code に近い4ペイン構成のレイアウトで作業したい。そうすることで、慣れ親しんだ操作感でツールを使えて学習コストが低い。

#### 受け入れ基準

1. The minedock app shall ウィンドウを左ペイン（プロジェクトツリー）・中央ペイン（コンテンツ）の2エリア構成で表示する。
2. The minedock app shall 各ペイン間のセパレーターをドラッグすることでペインの幅・高さをリサイズできるようにする。
3. The minedock app shall macOS のライトモード・ダークモードに追従したテーマを適用する。
4. When ユーザーがキーボードショートカットを使用したとき、the minedock app shall ペイン間のフォーカス移動およびよく使う操作を実行できるようにする。
5. The minedock app shall macOS の標準的な UX ガイドライン（HIG）に準拠したネイティブ UI コンポーネントを使用する。

---

### 要件 6: パフォーマンス

**目的:** ユーザーとして、大量のチケットや Wiki ページがあっても快適に操作したい。そうすることで、ストレスなく作業に集中できる。

#### 受け入れ基準

1. The minedock app shall チケット一覧・Wiki ページ一覧を仮想スクロール（遅延読み込み）によって大量データでもスムーズに表示する。
2. When API レスポンスを受信したとき、the minedock app shall 取得したデータをローカルキャッシュに保存し、次回以降の表示を高速化する。
3. While ネットワークリクエストが進行中のとき、the minedock app shall UI がフリーズしないよう非同期処理（Swift Concurrency）で通信を行う。
4. The minedock app shall アプリ起動からメインウィンドウ表示まで3秒以内に完了する。
