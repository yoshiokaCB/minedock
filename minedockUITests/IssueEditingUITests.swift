import XCTest

/// タスク 7.3: 受け入れ基準の操作系列を検証する UI テスト（要件 1.1, 1.2, 1.5, 5.1）。
///
/// ローカル Docker の Redmine（http://localhost:3060 = Redmine 6 /
/// http://localhost:3042 = Redmine 4.2 / http://localhost:3070 = 3060 への
/// 遅延プロキシ +2.5s）を相手に、実アプリの UI を駆動して検証する。
/// 実行前提: 上記コンテナとプロキシが起動していること（validation-7.2.md 参照）。
///
/// `MINEDOCK_UITEST_STORE_DIR` により、ユーザーの実サーバー登録・Keychain には触れない。
final class IssueEditingUITests: XCTestCase {

    private let redmine6URL = "http://localhost:3060"
    private let redmine6Key = "3a698697a4133653ae725409b18f8bdea993ca36"
    private let redmine42URL = "http://localhost:3042"
    private let redmine42Key = "db5dbf10a3b077225d347bbc59ecd1f0eaea96a1"
    private let delayedURL = "http://localhost:3070"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // 保存されたウィンドウ復元状態を無視して起動する。壊れた復元状態
        // (ウィンドウ0個)が残っているとウィンドウが一切作られず全テストが失敗する。
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MINEDOCK_UITEST_STORE_DIR"] =
            NSTemporaryDirectory() + "minedock-uitest-\(UUID().uuidString)"
        app.launch()
    }

    override func tearDownWithError() throws {
        app.terminate()
        app = nil
    }

    // MARK: - 補助

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// サーバーを UI から登録し、行をクリックしてアクティブ化する。
    private func registerAndSelectServer(name: String, url: String, apiKey: String) {
        let addButton = app.buttons["サーバーを追加"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10), "サーバー追加ボタン")
        addButton.click()

        let nameField = app.textFields["serverNameField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "名前フィールド")
        nameField.click()
        nameField.typeText(name)

        let urlField = app.textFields["serverURLField"]
        urlField.click()
        urlField.typeText(url)

        let keyField = app.secureTextFields["serverAPIKeyField"]
        keyField.click()
        keyField.typeText(apiKey)

        app.buttons["serverSaveButton"].click()

        // 保存完了でシートが閉じ、サーバー行が現れる（遅延プロキシ経由も考慮して長め）。
        let row = app.staticTexts[name]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "登録済みサーバー行")
        row.click()
    }

    /// プロジェクトを展開してチケットを開き、詳細の見出しが表示されるまで待つ。
    private func openIssue(project: String, subject: String) {
        let projectLabel = app.staticTexts[project]
        XCTAssertTrue(projectLabel.waitForExistence(timeout: 20), "プロジェクト行")

        // DisclosureGroup の展開: 三角があれば三角、なければラベルをクリック。
        let triangle = app.disclosureTriangles.firstMatch
        if triangle.exists {
            triangle.click()
        } else {
            projectLabel.click()
        }

        let issueButton = app.buttons[subject].firstMatch
        XCTAssertTrue(issueButton.waitForExistence(timeout: 20), "チケット行: \(subject)")
        issueButton.click()

        XCTAssertTrue(
            app.staticTexts["説明"].waitForExistence(timeout: 20),
            "チケット詳細（説明見出し）が表示される"
        )
    }

    /// 説明の編集を開始し、末尾に文字列を追記する。
    private func beginDescriptionEditAppending(_ text: String) {
        app.buttons["editDescription"].firstMatch.click()
        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "説明エディタ")
        editor.click()
        // 末尾へ移動して追記（既存本文は保持）。
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText(text)
    }

    // MARK: - 要件 1.1/1.2: 説明の編集開始 → 保存 → 更新後の本文がレンダリングされる

    func testEditDescriptionSaveRendersUpdatedBody() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        let marker = "UI検証-\(Int(Date().timeIntervalSince1970))"
        beginDescriptionEditAppending(" \(marker)")
        attachScreenshot("1-editing-description")

        app.buttons["descriptionSave"].click()

        // 保存完了でエディタが閉じ、更新後の本文（マーカー入り）がレンダリングされる。
        let editor = app.textViews["descriptionEditorField"]
        let closed = NSPredicate(format: "exists == false")
        expectation(for: closed, evaluatedWith: editor)
        waitForExpectations(timeout: 20)

        let rendered = app.staticTexts.containing(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", marker, marker)
        ).firstMatch
        XCTAssertTrue(rendered.waitForExistence(timeout: 10), "更新後の説明本文が表示される")
        attachScreenshot("1-rendered-updated-body")
    }

    // MARK: - 要件 1.5: 保存中の保存ボタン無効化とインジケータ表示

    func testSavingDisablesSaveButtonAndShowsIndicator() throws {
        // 遅延プロキシ（+2.5s）経由で保存中状態を観測可能にする。
        registerAndSelectServer(name: "Slow6", url: delayedURL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        beginDescriptionEditAppending(" 保存中検証")
        let saveButton = app.buttons["descriptionSave"]
        saveButton.click()

        // 保存中: 保存ボタンが無効化され、インジケータが表示される。
        // （ProgressView の AX 要素型は環境で揺れるため any で識別子検索する）
        let disabled = NSPredicate(format: "enabled == false")
        expectation(for: disabled, evaluatedWith: saveButton)
        waitForExpectations(timeout: 3)
        let indicator = app.descendants(matching: .any)["descriptionSavingIndicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 3), "保存中インジケータが表示される")
        attachScreenshot("2-saving-indicator")

        // 保存完了でエディタが閉じる（競合チェックの再取得 + PUT + 再取得 × 遅延を考慮）。
        let editor = app.textViews["descriptionEditorField"]
        let closed = NSPredicate(format: "exists == false")
        expectation(for: closed, evaluatedWith: editor)
        waitForExpectations(timeout: 30)
    }

    // MARK: - 要件 5.1: 未保存編集があるタブを閉じる操作で確認ダイアログが表示される

    func testCloseTabWithUnsavedEditShowsDiscardDialog() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        beginDescriptionEditAppending(" 未保存の変更")

        // タブの × をクリック → 破棄確認ダイアログ。
        app.buttons["closeTab-1"].firstMatch.click()

        // Touch Bar 上の同名要素を拾わないよう、ウィンドウ配下にスコープする。
        let window = app.windows.firstMatch
        let discardButton = window.buttons["破棄"].firstMatch
        XCTAssertTrue(discardButton.waitForExistence(timeout: 5), "破棄確認ダイアログが表示される")
        attachScreenshot("3-discard-dialog")

        // キャンセルでタブと編集内容が残る。
        window.buttons["キャンセル"].firstMatch.click()
        XCTAssertTrue(
            app.textViews["descriptionEditorField"].waitForExistence(timeout: 5),
            "キャンセル後も編集セッションが保持される"
        )
    }

    // MARK: - 補足: 旧サーバー（Redmine 4.2）でコメント編集が非対応表示になる

    func testCommentEditOnLegacyServerShowsUnsupportedMessage() throws {
        registerAndSelectServer(name: "Legacy42", url: redmine42URL, apiKey: redmine42Key)
        openIssue(project: "Sandbox", subject: "旧サーバー検証")

        let editComment = app.buttons["editComment-1"].firstMatch
        XCTAssertTrue(editComment.waitForExistence(timeout: 10), "コメント編集ボタン")
        editComment.click()

        // コメントエディタ（編集中の TextEditor）へ追記して保存。
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText(" 編集テスト")
        app.buttons["保存"].firstMatch.click()

        let message = app.staticTexts["この Redmine サーバーはコメント編集に対応していません"]
        XCTAssertTrue(message.waitForExistence(timeout: 15), "非対応の UI 文言が表示される")
        attachScreenshot("4-unsupported-message")
    }
}
