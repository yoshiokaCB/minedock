import Foundation
import SwiftUI

/// 編集/プレビューの表示モード。
enum EditorPreviewMode: Equatable {
    case edit
    case preview

    /// 編集 ⇔ プレビューの相互反転。
    mutating func toggle() {
        switch self {
        case .edit:
            self = .preview
        case .preview:
            self = .edit
        }
    }
}

extension EditorPreviewMode: Hashable {}

/// メニューコマンド(Cmd+Shift+P)からフォーカス中のコンテナの切替を起動するアクション。
struct EditorPreviewToggleAction: Equatable {
    let id: UUID              // FocusedValue の等値判定用(Equatable は id で判定)
    let toggle: () -> Void    // mode.toggle() を呼ぶ

    static func == (lhs: EditorPreviewToggleAction, rhs: EditorPreviewToggleAction) -> Bool {
        lhs.id == rhs.id
    }
}

private struct EditorPreviewToggleFocusedKey: FocusedValueKey {
    typealias Value = EditorPreviewToggleAction
}

extension FocusedValues {
    /// フォーカス中の編集フィールドが公開する切替アクション。編集フィールド非表示/非フォーカス時は nil。
    var editorPreviewToggle: EditorPreviewToggleAction? {
        get { self[EditorPreviewToggleFocusedKey.self] }
        set { self[EditorPreviewToggleFocusedKey.self] = newValue }
    }
}
