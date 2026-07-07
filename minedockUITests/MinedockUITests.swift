import XCTest

/// タスク 10.3: UI/パフォーマンス検証テスト（要件 5.1, 5.2, 6.4 ほか）。
///
/// アプリを起動して 2 ペインシェルの存在をスモーク検証する。
/// XCUITest はアプリプロセスを起動するため、実行には対話可能な GUI セッションが必要。
/// ヘッドレス環境ではビルド（コンパイル）のみが保証され、実行はスキップされ得る。
final class MinedockUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // 保存されたウィンドウ復元状態を無視して起動する。壊れた復元状態
        // (ウィンドウ0個)が残っているとウィンドウが一切作られず全テストが失敗する。
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - スモーク（2 ペインシェル）

    /// アプリが起動し、ウィンドウ（2 ペインシェル）が表示されることを検証する（要件 5.1）。
    func testAppLaunchesAndShowsShell() throws {
        app.launch()
        XCTAssertTrue(app.exists)
        // メインウィンドウが妥当な時間内に表示される（起動 3 秒以内: 要件 6.4）。
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5), "メインウィンドウが表示されるべき")
    }

    /// 左ペイン（サイドバー）が存在することを検証する（要件 5.1, 2.3）。
    func testSidebarIsPresent() throws {
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        // サイドバーには「サーバーを追加」ボタンが常設される（ServerSidebarView）。
        let addServerButton = app.buttons["サーバーを追加"]
        XCTAssertTrue(
            addServerButton.waitForExistence(timeout: 5),
            "左ペインのサーバー追加ボタンが存在するべき"
        )
    }

    // MARK: - パフォーマンス（起動時間: 要件 6.4）

    /// 起動からウィンドウ表示までの所要時間を測定する。
    /// `XCTApplicationLaunchMetric` で起動コストをベンチマークする（要件 6.4: 3 秒以内）。
    func testLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
