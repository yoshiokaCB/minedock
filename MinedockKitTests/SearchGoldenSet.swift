@testable import MinedockKit

/// 検索改善の効果を決定的なフェイク応答で測る1ケース。
struct SearchGoldenCase: Equatable {
    let id: String
    let query: String
    let inputMode: SearchInputMode
    /// 最終結果に含まれるべきチケットID。
    let expectedIssueIDs: Set<Int>
    /// 計画AIが返す、元の検索文を含む展開クエリ。
    let plannedQueries: [String]
    /// クエリごとの `/search.json` 相当の候補。
    let candidatesByQuery: [String: [IssueSearchCandidate]]
    /// `/issues.json` 相当のチケット実体。配列順は更新日順の基準線を表す。
    let issuePool: [Issue]
    /// リランキングAIが返す関連度順の応答。
    let ranking: [RankedIssue]

    /// 設計上のID列を必要とする比較ハーネス向けの投影。
    var rankedIDs: [Int] {
        ranking.map(\.id)
    }
}

/// クエリ展開とリランキングによる改善を測る固定ゴールデンセット。
enum SearchGoldenSet {
    static let cases: [SearchGoldenCase] = [
        makeCase(
            id: "sso-sign-in",
            query: "SSOでサインインできない",
            inputMode: .naturalLanguage,
            expectedIssueIDs: [105, 106],
            plannedQueries: ["SSOでサインインできない", "シングルサインオン ログイン失敗", "SAML authentication error"],
            candidatesByQuery: [
                "SSOでサインインできない": [101, 102],
                "シングルサインオン ログイン失敗": [105],
                "SAML authentication error": [106, 103]
            ],
            issues: [
                (101, "管理画面の表示崩れ"),
                (102, "パスワード変更画面"),
                (103, "監査ログの出力"),
                (104, "通知メールの遅延"),
                (105, "シングルサインオン後にログイン画面へ戻る"),
                (106, "SAML認証で署名検証に失敗する")
            ],
            ranking: [(105, 98), (106, 95), (102, 25), (101, 15)]
        ),
        makeCase(
            id: "two-factor-authentication",
            query: "2FA reset",
            inputMode: .keyword,
            expectedIssueIDs: [205, 206],
            plannedQueries: ["2FA reset", "二要素認証 初期化", "MFA device recovery"],
            candidatesByQuery: [
                "2FA reset": [201, 202],
                "二要素認証 初期化": [205],
                "MFA device recovery": [206, 203]
            ],
            issues: [
                (201, "検索条件のリセット"),
                (202, "プロフィール画像を初期化"),
                (203, "端末一覧の表示"),
                (204, "セッションタイムアウト"),
                (205, "二要素認証を管理者が初期化できない"),
                (206, "MFA端末紛失時の復旧手順")
            ],
            ranking: [(206, 97), (205, 94), (203, 28), (201, 12)]
        ),
        makeCase(
            id: "csv-character-encoding",
            query: "CSV export mojibake",
            inputMode: .keyword,
            expectedIssueIDs: [305, 306],
            plannedQueries: ["CSV export mojibake", "CSV出力 文字化け", "export character encoding UTF-8"],
            candidatesByQuery: [
                "CSV export mojibake": [301],
                "CSV出力 文字化け": [305, 302],
                "export character encoding UTF-8": [306, 303]
            ],
            issues: [
                (301, "CSVインポートの列ずれ"),
                (302, "帳票PDFのフォント"),
                (303, "エクスポート権限"),
                (304, "一覧画面のページング"),
                (305, "CSV出力した日本語が文字化けする"),
                (306, "UTF-8 BOMなしのエクスポートに対応する")
            ],
            ranking: [(305, 99), (306, 92), (301, 31), (303, 20)]
        ),
        makeCase(
            id: "mobile-push-delay",
            query: "スマホの通知がすぐ届かない",
            inputMode: .naturalLanguage,
            expectedIssueIDs: [405, 406],
            plannedQueries: ["スマホの通知がすぐ届かない", "モバイル プッシュ通知 遅延", "APNs delivery delay"],
            candidatesByQuery: [
                "スマホの通知がすぐ届かない": [401, 402],
                "モバイル プッシュ通知 遅延": [405],
                "APNs delivery delay": [406, 403]
            ],
            issues: [
                (401, "メール通知の文面"),
                (402, "スマートフォン表示の余白"),
                (403, "端末トークンの更新"),
                (404, "通知設定画面の改善"),
                (405, "モバイルのプッシュ通知が数分遅れる"),
                (406, "APNsへの送信が再試行待ちになる")
            ],
            ranking: [(405, 96), (406, 93), (403, 35), (401, 10)]
        ),
        makeCase(
            id: "attachment-size-limit",
            query: "大きいファイルを添付できない",
            inputMode: .naturalLanguage,
            expectedIssueIDs: [505, 506],
            plannedQueries: ["大きいファイルを添付できない", "添付ファイル 容量上限", "upload payload too large"],
            candidatesByQuery: [
                "大きいファイルを添付できない": [501, 502],
                "添付ファイル 容量上限": [505],
                "upload payload too large": [506, 503]
            ],
            issues: [
                (501, "ファイル名が長いと表示が崩れる"),
                (502, "画像プレビューを拡大する"),
                (503, "アップロード進捗の表示"),
                (504, "ストレージ使用量の集計"),
                (505, "添付ファイルの最大容量を変更したい"),
                (506, "リバースプロキシが413を返す")
            ],
            ranking: [(506, 98), (505, 95), (503, 34), (501, 14)]
        ),
        makeCase(
            id: "batch-processing-timeout",
            query: "夜間ジョブが途中で止まる",
            inputMode: .naturalLanguage,
            expectedIssueIDs: [605, 606],
            plannedQueries: ["夜間ジョブが途中で止まる", "バッチ処理 タイムアウト", "scheduled task execution timeout"],
            candidatesByQuery: [
                "夜間ジョブが途中で止まる": [601],
                "バッチ処理 タイムアウト": [605, 602],
                "scheduled task execution timeout": [606, 603]
            ],
            issues: [
                (601, "ジョブ一覧の停止ボタン"),
                (602, "日次集計の開始時刻"),
                (603, "スケジューラのログローテーション"),
                (604, "バックアップ世代管理"),
                (605, "大量データの夜間バッチがタイムアウトする"),
                (606, "scheduled taskが実行上限で強制終了する")
            ],
            ranking: [(605, 97), (606, 91), (601, 24), (603, 18)]
        ),
        makeCase(
            id: "webhook-signature",
            query: "Webhook verification failed",
            inputMode: .keyword,
            expectedIssueIDs: [705, 706],
            plannedQueries: ["Webhook verification failed", "Webhook 署名検証 失敗", "callback HMAC mismatch"],
            candidatesByQuery: [
                "Webhook verification failed": [701, 702],
                "Webhook 署名検証 失敗": [705],
                "callback HMAC mismatch": [706, 703]
            ],
            issues: [
                (701, "Webhook送信履歴の画面"),
                (702, "接続テストの追加"),
                (703, "コールバックURLの編集"),
                (704, "イベント種別の追加"),
                (705, "Webhookの署名検証が失敗する"),
                (706, "HMAC secret更新後にcallbackが拒否される")
            ],
            ranking: [(705, 99), (706, 96), (703, 22), (701, 16)]
        ),
        makeCase(
            id: "database-deadlock",
            query: "DB lock contention",
            inputMode: .keyword,
            expectedIssueIDs: [805, 806],
            plannedQueries: ["DB lock contention", "データベース デッドロック", "transaction lock wait timeout"],
            candidatesByQuery: [
                "DB lock contention": [801],
                "データベース デッドロック": [805, 802],
                "transaction lock wait timeout": [806, 803]
            ],
            issues: [
                (801, "DB接続数のメトリクス"),
                (802, "インデックス再構築"),
                (803, "トランザクションログの肥大化"),
                (804, "読み取りレプリカの遅延"),
                (805, "同時更新でデッドロックが発生する"),
                (806, "lock wait timeoutで保存に失敗する")
            ],
            ranking: [(805, 98), (806, 94), (801, 29), (803, 21)]
        )
    ]

    private static func makeCase(
        id: String,
        query: String,
        inputMode: SearchInputMode,
        expectedIssueIDs: Set<Int>,
        plannedQueries: [String],
        candidatesByQuery: [String: [Int]],
        issues: [(Int, String)],
        ranking: [(Int, Int)]
    ) -> SearchGoldenCase {
        let issuePool = issues.map {
            Issue(id: $0.0, subject: $0.1, description: "ゴールデンセット用チケット \($0.0)")
        }
        let subjectsByID = Dictionary(uniqueKeysWithValues: issues)
        let candidates = candidatesByQuery.mapValues { ids in
            ids.map { id in
                IssueSearchCandidate(
                    id: id,
                    title: subjectsByID[id] ?? "チケット \(id)",
                    excerpt: "ゴールデンセット用候補 \(id)",
                    isClosed: false,
                    updatedOn: nil
                )
            }
        }
        let rankedIssues = ranking.map {
            RankedIssue(id: $0.0, score: $0.1, reason: "検索意図との一致度が高い")
        }

        return SearchGoldenCase(
            id: id,
            query: query,
            inputMode: inputMode,
            expectedIssueIDs: expectedIssueIDs,
            plannedQueries: plannedQueries,
            candidatesByQuery: candidates,
            issuePool: issuePool,
            ranking: rankedIssues
        )
    }
}
