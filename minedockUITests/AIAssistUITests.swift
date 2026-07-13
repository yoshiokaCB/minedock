import XCTest

/// ai-input-assist タスク 8.2: AI 入力支援の受け入れフローを UI テストで検証する
/// （要件 1.4, 1.5, 2.3, 4.5）。
///
/// ローカル Docker の Redmine（http://localhost:3060 = Redmine 6）を相手に
/// 実アプリの UI を駆動する。実 Bedrock には接続せず、フェイククライアント
/// （MINEDOCK_UITEST_FAKE_AI_STREAM）を注入して AI 応答を再現する。
///
/// `MINEDOCK_UITEST_STORE_DIR` により、ユーザーの実サーバー登録・Keychain には触れない。
final class AIAssistUITests: XCTestCase {

    private let redmine6URL = "http://localhost:3060"
    private let redmine6Key = "3a698697a4133653ae725409b18f8bdea993ca36"
    private let fakeResponse = "AI校正済みテキスト-UITEST"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    /// fakeAI: true でフェイク認証情報の事前投入（AI 有効化済み）とフェイククライアント注入を行う。
    private func launch(fakeAI: Bool) {
        app = XCUIApplication()
        // 壊れたウィンドウ復元状態で全テストが失敗する事例への対策。
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MINEDOCK_UITEST_STORE_DIR"] =
            NSTemporaryDirectory() + "minedock-uitest-\(UUID().uuidString)"
        if fakeAI {
            app.launchEnvironment["MINEDOCK_UITEST_FAKE_AI_CREDENTIAL"] = "1"
            app.launchEnvironment["MINEDOCK_UITEST_FAKE_AI_STREAM"] = fakeResponse
        }
        app.launch()
    }

    // MARK: - 補助（IssueEditingUITests と同型）

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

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

        let row = app.staticTexts[name]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "登録済みサーバー行")
        row.click()
    }

    private func openIssue(project: String, subject: String) {
        let projectLabel = app.staticTexts[project]
        XCTAssertTrue(projectLabel.waitForExistence(timeout: 20), "プロジェクト行")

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

    private func beginDescriptionEdit() -> XCUIElement {
        app.buttons["editDescription"].firstMatch.click()
        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "説明エディタ")
        return editor
    }

    /// identifier 指定の要素をロール横断で探す（Toggle は checkbox/switch 等に露出が揺れるため）。
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    // MARK: - 1.5: AI OFF 時は AI アクション・要約パネルが表示されない

    func testAIControlsHiddenWhenDisabled() throws {
        launch(fakeAI: false)
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        // 要約パネルが存在しない。
        XCTAssertFalse(element("aiSummaryPanel").exists, "AI OFF 時は要約パネル非表示")

        // 説明編集を開いても AI 支援メニューが存在しない。
        _ = beginDescriptionEdit()
        XCTAssertFalse(element("aiAssistMenuButton").exists, "AI OFF 時は AI 支援メニュー非表示")
        attachScreenshot("8.2-1-ai-off-no-controls")
    }

    // MARK: - 1.4 / 2.3: 設定画面のトグル拒否とシークレット非表示

    func testSettingsRejectsEnableWithoutCredentialAndHidesSecret() throws {
        launch(fakeAI: false)

        // Cmd+, で Settings scene を開く。
        app.typeKey(",", modifierFlags: .command)

        let toggle = element("aiSettingsEnabledToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "AI 有効化トグル")
        toggle.click()

        // 認証情報未設定の ON は拒否理由が表示される（1.4）。
        let feedback = element("aiSettingsFeedbackMessage")
        XCTAssertTrue(feedback.waitForExistence(timeout: 5), "トグル ON 拒否メッセージ")
        attachScreenshot("8.2-2-toggle-rejected")

        // シークレットはセキュア入力欄で、平文の textField としては存在しない（2.3）。
        XCTAssertTrue(
            app.secureTextFields["aiSettingsSecretAccessKeyField"].exists,
            "シークレットは SecureField"
        )
        XCTAssertFalse(
            app.textFields["aiSettingsSecretAccessKeyField"].exists,
            "シークレットが平文 TextField で露出しない"
        )
    }

    // MARK: - 4.5: 校正提案の表示 → 適用 → 未保存変更ゲート発動

    func testProofreadProposalApplyTriggersDiscardGate() throws {
        launch(fakeAI: true)
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        _ = beginDescriptionEdit()

        // AI 支援メニュー → 校正を実行。
        let menuButton = element("aiAssistMenuButton")
        XCTAssertTrue(menuButton.waitForExistence(timeout: 10), "AI 支援メニュー（AI ON で表示）")
        menuButton.click()

        let proofreadItem = app.menuItems["aiAssistProofreadAction"].firstMatch
        if proofreadItem.waitForExistence(timeout: 5) {
            proofreadItem.click()
        } else {
            // Menu の露出がボタンになる環境向けのフォールバック。
            element("aiAssistProofreadAction").click()
        }

        // レビューシートにフェイク応答が逐次表示され、完了で適用が可能になる。
        let proposedText = element("aiProposalProposedText")
        XCTAssertTrue(proposedText.waitForExistence(timeout: 10), "提案テキスト表示")

        let applyButton = element("aiProposalApplyButton")
        XCTAssertTrue(applyButton.waitForExistence(timeout: 10), "適用ボタン")
        // ストリーミング完了（適用ボタン活性化）を待つ。
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: applyButton)
        waitForExpectations(timeout: 15)
        attachScreenshot("8.2-3-proposal-ready")

        applyButton.click()

        // 適用後の下書きが未保存変更になり、タブを閉じると既存の破棄確認が発動する（4.5）。
        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "シートが閉じて編集欄へ戻る")
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.contains(fakeResponse), "提案が下書きへ適用されている")

        app.buttons["closeTab-1"].firstMatch.click()

        let window = app.windows.firstMatch
        let discardButton = window.buttons["破棄"].firstMatch
        XCTAssertTrue(discardButton.waitForExistence(timeout: 5), "破棄確認ダイアログが表示される")
        attachScreenshot("8.2-4-discard-gate")

        // キャンセルで編集内容が保持されることまで確認して終了。
        window.buttons["キャンセル"].firstMatch.click()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "キャンセル後も編集欄が残る")
    }
}
