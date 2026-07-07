# Requirements Document

## Project Description (Input)
チケットをメイン領域に表示した際、タブ部分に現在はチケットIDが表示されているが、これをチケットのタイトル表示に変更する。タブの幅に収まるようにタイトルを省略(truncate)し、タブの最大幅は全体のバランスを考慮して適切に決定・調整する。

## Introduction
Minedock のメイン領域では、開いたチケットがタブ（Issue Tab Bar）として並び、現在は各タブにチケットID（例: `#123`）のみが表示されている。本機能では、タブラベルをチケットのタイトル（subject）表示に変更し、複数タブを開いた際にどのチケットかを一目で判別できるようにする。長いタイトルはタブ幅に収まるよう省略表示し、タブの最大幅はタブバー全体のレイアウトバランスを損なわない値に制御する。

## Boundary Context (Optional)
- **In scope**: チケットタブのラベル表示内容（タイトル表示・フォールバック表示）、タイトルの省略表示、タブの最大幅・最小幅の制御、省略時の完全なタイトルの参照手段
- **Out of scope**: タブの並び替え・ピン留め・ドラッグ操作、タブバー以外（チケット一覧・詳細ペイン）の表示変更、タブのクローズ確認フロー（未保存変更ガード）の変更
- **Adjacent expectations**: チケットのタイトルは既存のチケット詳細取得（`IssueViewModel` によるタブ単位の詳細ロード）で得られる情報を利用する。タブの選択・クローズ操作の既存挙動は変更しない。

## Requirements

### Requirement 1: タブラベルへのチケットタイトル表示
**Objective:** As a Redmine ユーザー, I want タブにチケットIDではなくチケットのタイトルが表示されること, so that 複数のチケットを開いた際に各タブがどのチケットかを一目で判別できる

#### Acceptance Criteria
1. When チケットタブのチケット詳細取得が完了した, the Issue Tab Bar shall 当該タブのラベルにチケットのタイトル（subject）を表示する
2. While チケット詳細を取得中でタイトルが未取得の間, the Issue Tab Bar shall 当該タブのラベルにチケットID（例: `#123`）を代替表示する
3. If チケット詳細の取得に失敗した, the Issue Tab Bar shall 当該タブのラベルにチケットIDの代替表示を維持する
4. When チケットの編集・再取得によりタイトルが変更された, the Issue Tab Bar shall 当該タブのラベルを変更後のタイトルに更新する
5. If チケットのタイトルが空文字列である, the Issue Tab Bar shall 当該タブのラベルにチケットIDを表示する

### Requirement 2: タイトルの省略表示
**Objective:** As a Redmine ユーザー, I want 長いタイトルがタブ幅に収まるように省略されること, so that タイトルの長さに関わらずタブバーのレイアウトが崩れない

#### Acceptance Criteria
1. If タイトルの表示幅がタブの最大幅を超える, the Issue Tab Bar shall タイトルを末尾省略記号（…）付きで切り詰めて表示する
2. The Issue Tab Bar shall タブラベルのタイトルを常に 1 行で表示する（折り返しを行わない）
3. If タイトルがタブの最大幅に収まる, the Issue Tab Bar shall タイトル全体を省略せずに表示する
4. When 省略表示されているタブにポインタを重ねた, the Issue Tab Bar shall ツールチップで完全なタイトルを参照可能にする

### Requirement 3: タブ幅の制御と全体バランス
**Objective:** As a Redmine ユーザー, I want 各タブの幅が適切な上限内に制御されること, so that 1 つの長いタイトルがタブバーを占有せず、複数タブを扱いやすい

#### Acceptance Criteria
1. The Issue Tab Bar shall すべてのチケットタブに共通の最大幅を適用する
2. The Issue Tab Bar shall タブバー全体のレイアウトバランス（閉じるボタン・パディングを含むタブ構成要素、および複数タブ表示時の視認性）を考慮して定めた単一の最大幅の値を用いる
3. While タイトルが短い場合, the Issue Tab Bar shall タブ幅を内容に応じた幅（最大幅未満）とし、余分な空白でタブを引き伸ばさない
4. While 開いているタブの合計幅がタブバーの表示領域を超えている, the Issue Tab Bar shall 既存の水平スクロールによりすべてのタブへアクセス可能な状態を維持する

### Requirement 4: 既存タブ操作の維持
**Objective:** As a Redmine ユーザー, I want ラベル表示の変更後もタブの操作が従来どおり機能すること, so that 表示変更によって既存のワークフローが損なわれない

#### Acceptance Criteria
1. When タブのラベル部分をクリックした, the Issue Tab Bar shall 当該タブをアクティブタブとして表示を切り替える
2. When タブの閉じるボタンをクリックした, the Issue Tab Bar shall 既存のクローズ動作（隣接タブへのアクティブ移動を含む）を維持する
3. The Issue Tab Bar shall アクティブタブの強調表示（背景ハイライト）を維持する
4. The Issue Tab Bar shall 既存の UI テストが依存するタブ操作要素の識別性（閉じるボタンのアクセシビリティ識別子など）を維持する
