import Foundation
import Combine

/// 左ペインのツリー種別（要件 2.3）。
enum ProjectTreeTab: CaseIterable, Hashable {
    case redmine
    case localFiles
}

/// 左ペインの「Redmine」/「ローカルファイル」タブ状態を保持する ViewModel（要件 2.3）。
///
/// 表示するツリーの選択のみを担う軽量な状態ホルダー。View に依存せずテスト可能。
@MainActor
final class ProjectTreePanelViewModel: ObservableObject {
    /// 現在選択中のタブ（既定は Redmine）。
    @Published private(set) var selectedTab: ProjectTreeTab = .redmine

    init() {}

    /// タブを選択し、表示するツリーを切り替える。
    func select(_ tab: ProjectTreeTab) {
        selectedTab = tab
    }
}
