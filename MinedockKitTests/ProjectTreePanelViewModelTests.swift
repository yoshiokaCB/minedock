import XCTest
@testable import MinedockKit

/// タスク 6.3: Redmine / ローカルファイルのタブ切替（要件 2.3）。
///
/// 左ペインのタブ状態ホルダーを検証する。表示先ツリーの選択がタブで切り替わること。
@MainActor
final class ProjectTreePanelViewModelTests: XCTestCase {

    func testDefaultTabIsRedmine() {
        let vm = ProjectTreePanelViewModel()
        XCTAssertEqual(vm.selectedTab, .redmine)
    }

    func testSelectLocalFilesTab() {
        let vm = ProjectTreePanelViewModel()
        vm.select(.localFiles)
        XCTAssertEqual(vm.selectedTab, .localFiles)
    }

    func testToggleBackToRedmine() {
        let vm = ProjectTreePanelViewModel()
        vm.select(.localFiles)
        vm.select(.redmine)
        XCTAssertEqual(vm.selectedTab, .redmine)
    }

    func testTabsExposeAllCases() {
        XCTAssertEqual(ProjectTreeTab.allCases, [.redmine, .localFiles])
    }
}
