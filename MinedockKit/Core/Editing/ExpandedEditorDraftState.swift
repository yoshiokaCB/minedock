import Foundation

/// 拡大編集シートのワーキングコピー。draft とは独立に保持し、判定を単体テスト可能にする。
struct ExpandedEditorDraftState: Equatable {
    /// シートを開いた時点の draft（不変のスナップショット）
    let originalText: String
    /// シート内で編集中のテキスト
    var workingText: String

    /// 元フィールドから未反映の変更が存在するか（キャンセル時の破棄確認要否）
    var hasUnappliedChanges: Bool { workingText != originalText }

    /// 完了時に書き戻すべき値。無変更なら nil（書き戻しスキップ）
    var commitValue: String? { hasUnappliedChanges ? workingText : nil }
}
