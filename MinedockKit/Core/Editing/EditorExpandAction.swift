import Foundation
import SwiftUI

/// メニューコマンド(Cmd+Shift+E)からフォーカス中のコンテナのシート表示を起動するアクション。
struct EditorExpandAction: Equatable {
    let id: UUID              // FocusedValue の等値判定用(Equatable は id で判定)
    let expand: () -> Void    // 拡大編集シートを開く

    static func == (lhs: EditorExpandAction, rhs: EditorExpandAction) -> Bool {
        lhs.id == rhs.id
    }
}

private struct EditorExpandFocusedKey: FocusedValueKey {
    typealias Value = EditorExpandAction
}

extension FocusedValues {
    /// フォーカス中の編集フィールドが公開する拡大アクション。編集フィールド非表示/非フォーカス時は nil。
    var editorExpand: EditorExpandAction? {
        get { self[EditorExpandFocusedKey.self] }
        set { self[EditorExpandFocusedKey.self] = newValue }
    }
}
