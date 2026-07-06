# タスク 7.2: 実サーバー API 検証レポート

- 実施日: 2026-07-06
- 検証環境: Docker(ローカル・使い捨て)
  - Redmine 6.0(`redmine:6`、http://localhost:3060)
  - Redmine 4.2(`redmine:4.2`、http://localhost:3042)= ジャーナル編集 API 非対応世代
- 検証ユーザー: admin(全権限)/ bob(view_issues, add_issues, add_issue_notes, edit_own_issue_notes のみの限定ロール)

## 検証結果サマリ

| # | 検証項目 | 結果 | 実装への影響 |
|---|---|---|---|
| 1 | チケット作成(POST /issues) | 201 + issue JSON。`updated_on` は ISO8601 秒精度(`2026-07-06T10:08:20Z`) | なし(想定どおり) |
| 2 | コメント追加(PUT /issues)| 204 No Content。ジャーナルに `updated_on` が含まれ、繰り返し取得で値が安定 | なし。秒精度の等値比較で競合検知が成立 |
| 3 | 他者によるジャーナル編集 | PUT /journals → 204。対象ジャーナルの `updated_on` のみ進む(`created_on` 不変) | なし。スナップショット比較の前提が成立 |
| 4 | 権限エラー(bob が他者コメントを編集) | **403** Forbidden | なし。403 → `unauthorized`(「権限がありません。」)の既存マップで正しい。404/405/406 → unsupported の再マップに 403 を含めない設計が実サーバーで裏付けられた |
| 5 | Redmine 4.2 でのジャーナル編集 | PUT /journals/{id}.json → **404**(ルート不在) | なし。404 → `unsupported`(「この Redmine サーバーはコメント編集に対応していません」)の再マップが実挙動と一致 |

## 補足所見

- **前方互換**: Redmine 4.2 のジャーナル JSON には `updated_on` キー自体が存在しない
  (keys: created_on, details, id, notes, private_notes, user)。`Journal.updatedOn` を
  オプショナルにした設計どおり、旧サーバーでは競合事前チェックがスキップされ従来動作になる。
- **404 再マップの誤発火リスク**: 新サーバーで「削除済みジャーナル」への PUT も 404 を返すが、
  新サーバーではジャーナルに `updated_on` があるため、保存前の競合チェック(詳細再取得)が
  先にジャーナル欠落を検知して `notFound` を返す。したがって 404 → unsupported の再マップが
  実際に発火するのは旧サーバー(ルート不在)経路に限られる。調整不要。
- bob 自身のコメント編集(edit_own_issue_notes)は 204 で成功。権限モデルとの整合も確認。

## 結論

再マップ・競合比較ロジックの**調整は不要**。全ユニット・統合テスト(198 件)成功を確認済み。
