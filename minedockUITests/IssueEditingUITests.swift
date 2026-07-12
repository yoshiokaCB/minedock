import XCTest

/// タスク 7.3 / editor-sheet タスク 6.2:
/// 受け入れ基準の操作系列を検証する UI テスト（要件 1.1, 1.2, 1.5, 5.1 ほか）。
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
        let editor = beginDescriptionEdit()
        // 末尾へ移動して追記（既存本文は保持）。
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText(text)
    }

    /// 説明の編集を開始し、説明エディタを返す。
    private func beginDescriptionEdit() -> XCUIElement {
        app.buttons["editDescription"].firstMatch.click()
        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "説明エディタ")
        editor.click()
        return editor
    }

    /// プロジェクトを選択し（新規チケット作成ボタンの活性化に必要）、
    /// ツールバーの「新規チケット作成」から作成シートを開く。
    private func openComposer(project: String) {
        let projectLabel = app.staticTexts[project]
        XCTAssertTrue(projectLabel.waitForExistence(timeout: 20), "プロジェクト行")
        projectLabel.click()

        let newIssueButton = app.buttons["toolbarNewIssue"]
        XCTAssertTrue(newIssueButton.waitForExistence(timeout: 10), "新規チケット作成ボタン")
        let enabled = NSPredicate(format: "enabled == true")
        expectation(for: enabled, evaluatedWith: newIssueButton)
        waitForExpectations(timeout: 10)
        newIssueButton.click()
    }

    /// "editorPreviewTabs" のセグメンテッドコントロール（Picker）自体を返す。
    /// macOS のセグメンテッドコントロールは radioGroup/segmentedControl として露出することが
    /// あるため、role を限定せず `descendants(matching: .any)` で検索する。
    private func editorPreviewTabsContainer() -> XCUIElement {
        app.descendants(matching: .any)["editorPreviewTabs"].firstMatch
    }

    /// セグメント内の指定ラベルの要素を返す。macOS では NSSegmentedControl のセグメントが
    /// radioButton / button のどちらで露出するか環境により揺れるため、型を順に試す。
    private func tabSegment(_ label: String) -> XCUIElement {
        let container = editorPreviewTabsContainer()
        _ = container.waitForExistence(timeout: 5)
        let radio = container.radioButtons[label].firstMatch
        if radio.exists { return radio }
        let button = container.buttons[label].firstMatch
        if button.exists { return button }
        return container.descendants(matching: .any)[label].firstMatch
    }

    /// セグメント内の「編集」または「プレビュー」ボタンをクリックしてタブを切り替える。
    private func selectTab(_ label: String) {
        let segment = tabSegment(label)
        XCTAssertTrue(segment.waitForExistence(timeout: 5), "セグメント: \(label)")
        segment.click()
    }

    /// セグメント内の指定ラベルのボタンが選択状態かどうかを返す。
    /// isSelected のほか、要素の value（NSSegmentedControl は選択セグメントを
    /// value 1/true で露出することがある）もフォールバックとして解釈する。
    private func isTabSelected(_ label: String) -> Bool {
        let segment = tabSegment(label)
        guard segment.waitForExistence(timeout: 5) else {
            print("editorPreviewTabs tree: \(editorPreviewTabsContainer().debugDescription)")
            return false
        }
        if segment.isSelected { return true }
        if let intValue = segment.value as? Int { return intValue == 1 }
        if let boolValue = segment.value as? Bool { return boolValue }
        print("editorPreviewTabs tree: \(editorPreviewTabsContainer().debugDescription)")
        return false
    }

    /// 指定テキストを含むレンダリング済み本文を返す。
    private func renderedText(containing text: String) -> XCUIElement {
        app.staticTexts.containing(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", text, text)
        ).firstMatch
    }

    /// 表示メニュー内の「拡大して編集」を返す。
    private func expandedEditorMenuItem() -> XCUIElement {
        let viewMenu = app.menuBars.menuBarItems["表示"]
        XCTAssertTrue(viewMenu.waitForExistence(timeout: 10), "「表示」メニュー")
        viewMenu.click()

        let menuItem = app.menuBars.menuItems["拡大して編集"]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "「拡大して編集」メニュー項目")
        return menuItem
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

    // MARK: - editor-sheet 6.2: 拡大 → 編集 → 完了 → インライン保存

    func testExpandedDescriptionEditorDoneReflectsInlineAndSaves() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        let inlineEditor = beginDescriptionEdit()
        let originalText = inlineEditor.value as? String ?? ""
        attachScreenshot("6.2-1-inline-before-expanded-editor")

        let expandedEditor = openExpandedEditorSheet(in: app)
        let expandedInitialText = expandedEditor.value as? String ?? ""
        XCTAssertEqual(expandedInitialText, originalText, "拡大シートにインラインの本文が引き継がれる")

        let marker = "拡大保存検証-\(Int(Date().timeIntervalSince1970))"
        expandedEditor.click()
        // 末尾へ移動して追記（シート側のワーキングコピーを編集）。
        expandedEditor.typeKey(.downArrow, modifierFlags: .command)
        expandedEditor.typeText(" \(marker)")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.2-2-expanded-editor-appended")

        let doneButton = expandedEditorDoneButton(in: app)
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "拡大シートの完了ボタン")
        doneButton.click()

        // 完了でシートが閉じ、インラインの説明エディタへ反映される。
        let sheetClosed = NSPredicate(format: "exists == false")
        expectation(for: sheetClosed, evaluatedWith: expandedEditor)
        waitForExpectations(timeout: 10)

        let reflectedEditor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(reflectedEditor.waitForExistence(timeout: 10), "インラインの説明エディタ")
        waitForTextViewValue(reflectedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.2-3-inline-reflected")

        let saveButton = app.buttons["descriptionSave"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5), "説明の保存ボタン")
        let saveEnabled = NSPredicate(format: "enabled == true")
        expectation(for: saveEnabled, evaluatedWith: saveButton)
        waitForExpectations(timeout: 5)
        saveButton.click()

        // 保存完了でエディタが閉じ、サーバーから再取得された本文にマーカーが表示される。
        let editorClosed = NSPredicate(format: "exists == false")
        expectation(for: editorClosed, evaluatedWith: reflectedEditor)
        waitForExpectations(timeout: 20)

        let rendered = app.staticTexts.containing(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", marker, marker)
        ).firstMatch
        XCTAssertTrue(rendered.waitForExistence(timeout: 10), "拡大シート経由の更新後本文が表示される")
        attachScreenshot("6.2-4-rendered-after-save")
    }

    // MARK: - editor-sheet 6.3: キャンセル・破棄確認・ゲート整合

    func testExpandedDescriptionEditorCancelConfirmationKeepsOrDiscardsDraft() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        let inlineEditor = beginDescriptionEdit()
        let originalText = inlineEditor.value as? String ?? ""

        let expandedEditor = openExpandedEditorSheet(in: app)
        let marker = "拡大キャンセル検証-\(Int(Date().timeIntervalSince1970))"
        expandedEditor.click()
        expandedEditor.typeKey(.downArrow, modifierFlags: .command)
        expandedEditor.typeText(" \(marker)")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.3-1-expanded-editor-dirty-before-cancel")

        // 変更ありキャンセルではシート側の破棄確認が表示される。
        expandedEditorCancelButton(in: app).click()
        let window = app.windows.firstMatch
        let sheetDiscardMessage = app.staticTexts["シートの編集内容を破棄しますか？"]
        XCTAssertTrue(sheetDiscardMessage.waitForExistence(timeout: 5), "シートの破棄確認が表示される")
        let continueButton = window.buttons["継続"].firstMatch
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5), "継続ボタン")
        attachScreenshot("6.3-2-expanded-editor-discard-confirmation")

        // 継続でシートと編集中の内容が保持される。
        continueButton.click()
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        XCTAssertTrue(expandedEditorCancelButton(in: app).waitForExistence(timeout: 5), "継続後もシートが表示される")
        attachScreenshot("6.3-3-expanded-editor-continued")

        // 破棄でシートが閉じ、インラインの説明文は開いた時点のままになる。
        expandedEditorCancelButton(in: app).click()
        let discardButton = window.buttons["破棄"].firstMatch
        XCTAssertTrue(discardButton.waitForExistence(timeout: 5), "破棄ボタン")
        discardButton.click()

        waitForElementToDisappear(expandedEditor, timeout: 10, message: "破棄後に拡大シートが閉じる")
        let reflectedEditor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(reflectedEditor.waitForExistence(timeout: 5), "インラインの説明エディタ")
        let reflectedText = reflectedEditor.value as? String ?? ""
        XCTAssertEqual(reflectedText, originalText, "破棄後もインラインの本文は元のまま")
        XCTAssertFalse(reflectedText.contains(marker), "破棄したシート内の追記はインラインへ反映されない")
        attachScreenshot("6.3-4-inline-unchanged-after-discard")
    }

    func testExpandedDescriptionEditorUnchangedCancelPreservesPreviewTab() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        _ = beginDescriptionEdit()
        selectTab("プレビュー")
        XCTAssertTrue(isTabSelected("プレビュー"), "拡大シート表示前はプレビュータブが選択されている")
        attachScreenshot("6.3-5-inline-preview-before-expanded-editor")

        let expandedEditor = openExpandedEditorSheet(in: app)
        expandedEditorCancelButton(in: app).click()

        // 無変更キャンセルでは破棄確認なしで閉じ、元のタブ選択状態が維持される。
        waitForElementToDisappear(expandedEditor, timeout: 10, message: "無変更キャンセルで拡大シートが閉じる")
        XCTAssertFalse(app.staticTexts["シートの編集内容を破棄しますか？"].exists, "無変更キャンセルでは破棄確認を表示しない")
        XCTAssertTrue(isTabSelected("プレビュー"), "拡大シートを閉じてもプレビュータブの選択状態が維持される")
        XCTAssertFalse(isTabSelected("編集"), "編集タブは選択されていない")

        selectTab("編集")
        XCTAssertTrue(app.textViews["descriptionEditorField"].waitForExistence(timeout: 5), "編集タブへ戻れる")
        attachScreenshot("6.3-6-preview-tab-preserved-after-expanded-editor")
    }

    func testExpandedDescriptionEditorDirtyStateBlocksCommandWBeforeSheet() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        _ = beginDescriptionEdit()
        let expandedEditor = openExpandedEditorSheet(in: app)
        let marker = "拡大ゲート検証-\(Int(Date().timeIntervalSince1970))"
        expandedEditor.click()
        expandedEditor.typeKey(.downArrow, modifierFlags: .command)
        expandedEditor.typeText(" \(marker)")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)

        // シート表示中もメニューの「タブを閉じる」が有効であること（focusedSceneValue の生存確認）。
        let closeTabMenuItem = app.menuBars.menuItems["タブを閉じる"]
        XCTAssertTrue(closeTabMenuItem.waitForExistence(timeout: 5), "「タブを閉じる」メニュー項目が存在する")
        XCTAssertTrue(closeTabMenuItem.isEnabled, "シート表示中も「タブを閉じる」メニューが有効")

        // インライン draft 未変更でも、シート内未反映変更でタブクローズの破棄確認が前面に出る。
        // Cmd+W キーはファイルメニュー標準の「閉じる」（シートに対して no-op）が先に消費するため、
        // シート表示中に到達可能なゲート経路であるメニュー項目クリックで発火させる。
        app.menuBarItems["表示"].click()
        closeTabMenuItem.click()
        let gateMessage = app.staticTexts.containing(
            NSPredicate(
                format: "(value CONTAINS %@ OR label CONTAINS %@) AND (value CONTAINS %@ OR label CONTAINS %@)",
                "破棄して",
                "破棄して",
                "閉じますか",
                "閉じますか"
            )
        ).firstMatch
        XCTAssertTrue(gateMessage.waitForExistence(timeout: 5), "Cmd+W で破棄確認ダイアログが表示される")
        let gateDiscardButton = app.buttons["破棄"].firstMatch
        XCTAssertTrue(gateDiscardButton.waitForExistence(timeout: 5), "Cmd+W で破棄確認ダイアログの破棄ボタンが表示される")
        XCTAssertTrue(expandedEditor.exists, "破棄確認の背後に拡大シートが残っている")
        attachScreenshot("6.3-7-command-w-discard-dialog-over-sheet")

        // Esc が前面の破棄確認を閉じ、シートと内容が保持されることで前面表示を確認する。
        app.typeKey(.escape, modifierFlags: [])
        waitForElementToDisappear(gateMessage, timeout: 5, message: "前面の破棄確認が閉じる")
        XCTAssertTrue(expandedEditor.waitForExistence(timeout: 5), "破棄確認キャンセル後も拡大シートが表示される")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.3-8-expanded-editor-after-command-w-cancel")
    }

    // MARK: - editor-sheet 6.4: ショートカット・トグル・新規作成経路

    func testExpandedEditorShortcutOpensFromFocusedFieldEscapeCancelsAndMenuItemDisabledWithoutEditor() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        // 編集フィールドがない状態ではメニュー項目が無効で、ショートカットでもシートは開かない。
        let disabledMenuItem = expandedEditorMenuItem()
        XCTAssertFalse(disabledMenuItem.isEnabled, "編集フィールド非表示時は「拡大して編集」メニュー項目が無効")
        attachScreenshot("6.4-1-expanded-editor-menu-disabled")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertFalse(expandedEditorField(in: app).waitForExistence(timeout: 1), "編集フィールド非表示時はショートカットでシートが開かない")

        let inlineEditor = beginDescriptionEdit()
        inlineEditor.click()

        app.typeKey("e", modifierFlags: [.command, .shift])
        let expandedEditor = expandedEditorField(in: app)
        XCTAssertTrue(expandedEditor.waitForExistence(timeout: 10), "Cmd+Shift+E で拡大シートが開く")

        let marker = "拡大ショートカット検証-\(Int(Date().timeIntervalSince1970))"
        expandedEditor.click()
        expandedEditor.typeKey(.downArrow, modifierFlags: .command)
        expandedEditor.typeText(" \(marker)")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.4-2-expanded-editor-opened-by-shortcut")

        // Esc はキャンセル扱い。変更ありのため破棄確認を経由し、破棄でインラインへ反映されない。
        app.typeKey(.escape, modifierFlags: [])
        let window = app.windows.firstMatch
        let discardButton = window.buttons["破棄"].firstMatch
        XCTAssertTrue(discardButton.waitForExistence(timeout: 5), "Esc キャンセルで破棄確認が表示される")
        discardButton.click()
        waitForElementToDisappear(expandedEditor, timeout: 10, message: "Esc キャンセルの破棄後に拡大シートが閉じる")

        let reflectedEditor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(reflectedEditor.waitForExistence(timeout: 5), "インラインの説明エディタ")
        let reflectedText = reflectedEditor.value as? String ?? ""
        XCTAssertFalse(reflectedText.contains(marker), "Esc キャンセルでシート内の追記は反映されない")
        attachScreenshot("6.4-3-shortcut-escape-discarded")
    }

    func testExpandedEditorPreviewTogglePreservesWorkingText() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        _ = beginDescriptionEdit()
        let expandedEditor = openExpandedEditorSheet(in: app)
        let marker = "拡大トグル検証-\(Int(Date().timeIntervalSince1970))"
        expandedEditor.click()
        expandedEditor.typeKey(.downArrow, modifierFlags: .command)
        expandedEditor.typeText(" \(marker)")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)

        let renderedMarker = renderedText(containing: marker)
        XCTAssertTrue(renderedMarker.waitForExistence(timeout: 10), "2 ペイン表示のプレビューに編集内容が表示される")
        let toggle = expandedEditorPreviewToggle(in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "プレビュートグル")
        attachScreenshot("6.4-4-expanded-editor-two-pane")

        // プレビュー非表示でエディタ全幅表示へ切り替えても、シート内の編集内容は保持される。
        toggle.click()
        XCTAssertTrue(
            waitForButton(toggle, toHaveLabel: "プレビューを表示", timeout: 5),
            "プレビュー非表示状態のアクセシビリティラベル"
        )
        waitForElementToDisappear(renderedMarker, timeout: 5, message: "プレビュー非表示でレンダリング済み本文が消える")
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.4-5-expanded-editor-full-width")

        // 再表示して 2 ペインへ戻しても、同じ編集内容がエディタとプレビューに残る。
        toggle.click()
        XCTAssertTrue(
            waitForButton(toggle, toHaveLabel: "プレビューを非表示", timeout: 5),
            "プレビュー表示状態のアクセシビリティラベル"
        )
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        XCTAssertTrue(renderedText(containing: marker).waitForExistence(timeout: 10), "再表示後のプレビューに編集内容が残る")
        attachScreenshot("6.4-6-expanded-editor-two-pane-restored")
    }

    func testComposerDescriptionExpandedEditorCommitsOnlyDescription() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openComposer(project: "Sandbox")
        let composerSheet = app.sheets.firstMatch
        XCTAssertTrue(composerSheet.waitForExistence(timeout: 10), "新規チケット作成シート")

        let subjectField = app.textFields["題名"].firstMatch
        XCTAssertTrue(subjectField.waitForExistence(timeout: 10), "新規チケット作成の題名フィールド")
        let subject = "新規拡大題名-\(Int(Date().timeIntervalSince1970))"
        subjectField.click()
        subjectField.typeText(subject)

        // 新規チケット作成シートの説明文フィールド。題名入力後の Form 再レンダリングで
        // クリック時に AX 要素が無効化されるため、クリック（フォーカス移動）はせず値の読み取りのみ行う。
        // 拡大シートは editorExpandButton から開くためフォーカスは不要。
        let descriptionEditor = app.textViews["composerDescriptionField"]
        XCTAssertTrue(descriptionEditor.waitForExistence(timeout: 10), "新規チケット作成の説明文フィールド")
        let initialDescription = descriptionEditor.value as? String ?? ""

        let expandedEditor = openExpandedEditorSheet(in: app)
        XCTAssertEqual(expandedEditor.value as? String ?? "", initialDescription, "Composer の説明文が拡大シートへ引き継がれる")

        let marker = "新規作成拡大検証-\(Int(Date().timeIntervalSince1970))"
        expandedEditor.click()
        expandedEditor.typeText(marker)
        waitForTextViewValue(expandedEditor, containing: marker, timeout: 5)
        attachScreenshot("6.4-7-composer-nested-expanded-editor")

        let doneButton = expandedEditorDoneButton(in: app)
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "拡大シートの完了ボタン")
        doneButton.click()
        waitForElementToDisappear(expandedEditor, timeout: 10, message: "Composer 内の拡大シートが閉じる")

        let reflectedDescriptionEditor = app.textViews["composerDescriptionField"]
        XCTAssertTrue(reflectedDescriptionEditor.waitForExistence(timeout: 10), "Composer の説明文フィールド")
        waitForTextViewValue(reflectedDescriptionEditor, containing: marker, timeout: 5)
        let subjectValue = subjectField.value as? String ?? ""
        XCTAssertEqual(subjectValue, subject, "拡大シート完了後も題名は変更されない")
        XCTAssertFalse(subjectValue.contains(marker), "拡大シートの内容は題名へ反映されない")
        attachScreenshot("6.4-8-composer-description-reflected")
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

extension XCTestCase {
    /// 拡大編集シートを開き、シート内エディタを返す。
    @discardableResult
    func openExpandedEditorSheet(in app: XCUIApplication, timeout: TimeInterval = 10) -> XCUIElement {
        let expandButton = app.buttons["editorExpandButton"].firstMatch
        XCTAssertTrue(expandButton.waitForExistence(timeout: 5), "拡大ボタン")
        XCTAssertTrue(expandButton.isEnabled, "拡大ボタンが有効")
        expandButton.click()

        let editor = expandedEditorField(in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: timeout), "拡大シートのエディタ")
        return editor
    }

    /// 拡大編集シート内のエディタを返す。
    func expandedEditorField(in app: XCUIApplication) -> XCUIElement {
        app.textViews["expandedEditorField"].firstMatch
    }

    /// 拡大編集シート内の完了ボタンを返す。
    func expandedEditorDoneButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["expandedEditorDone"].firstMatch
    }

    /// 拡大編集シート内のキャンセルボタンを返す。
    func expandedEditorCancelButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["expandedEditorCancel"].firstMatch
    }

    /// 拡大編集シート内のプレビュートグルを返す。
    func expandedEditorPreviewToggle(in app: XCUIApplication) -> XCUIElement {
        app.buttons["expandedEditorPreviewToggle"].firstMatch
    }

    /// TextEditor の値に指定文字列が反映されるまで待つ。
    func waitForTextViewValue(_ textView: XCUIElement, containing expectedText: String, timeout: TimeInterval) {
        let containsText = NSPredicate(format: "value CONTAINS %@", expectedText)
        expectation(for: containsText, evaluatedWith: textView)
        waitForExpectations(timeout: timeout)

        let value = textView.value as? String ?? ""
        XCTAssertTrue(value.contains(expectedText), "TextEditor に \(expectedText) が反映される")
    }

    /// 指定要素がアクセシビリティツリーから消えるまで待つ。
    func waitForElementToDisappear(_ element: XCUIElement, timeout: TimeInterval, message: String) {
        let disappeared = NSPredicate(format: "exists == false")
        expectation(for: disappeared, evaluatedWith: element)
        waitForExpectations(timeout: timeout)
        XCTAssertFalse(element.exists, message)
    }

    /// ボタンのアクセシビリティラベルが指定値になるまで待つ。
    func waitForButton(_ button: XCUIElement, toHaveLabel expectedLabel: String, timeout: TimeInterval) -> Bool {
        let hasLabel = NSPredicate(format: "label == %@", expectedLabel)
        let expectation = XCTNSPredicateExpectation(predicate: hasLabel, object: button)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        return result == .completed
    }
}
