import XCTest

/// タスク 7.2 / 7.3 / 7.4: editor-preview 仕様の状態保持・ゲート整合・E2E を検証する UI テスト
/// （要件 1.2, 1.3, 2.1, 2.2, 2.3, 4.1, 4.2, 4.3, 5.2, 5.3）。
///
/// ローカル Docker の Redmine（http://localhost:3060 = Redmine 6）を相手に、実アプリの UI を
/// 駆動して検証する。実行前提: コンテナが起動していること（`IssueEditingUITests` と同一）。
///
/// `MINEDOCK_UITEST_STORE_DIR` により、ユーザーの実サーバー登録・Keychain には触れない。
///
/// 3 メソッドとも同一の Docker Redmine 上の「Sandbox / 検証チケット」を参照する（ただし本ファイルの
/// どのテストも保存・作成を確定させないため、サーバー側の状態は変化しない）。`IssueEditingUITests`
/// と同様、Xcode の並列テスト実行（`-parallel-testing-enabled YES` 等の複数 Simulator/App 同時起動）
/// は行わないこと。7.3 は 7.2 と、7.4 は 7.2/7.3 と同一の UI テスト基盤・アプリ起動フローを前提に
/// 実装されているため、7.2 → 7.3 → 7.4 の順に着手する。
final class EditorPreviewUITests: XCTestCase {

    private let redmine6URL = "http://localhost:3060"
    private let redmine6Key = "3a698697a4133653ae725409b18f8bdea993ca36"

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

    // MARK: - 補助（IssueEditingUITests のヘルパーパターンを踏襲）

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

        // 保存完了でシートが閉じ、サーバー行が現れる。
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

    // MARK: - 7.2: タブ切替と編集状態保持（要件 1.2, 1.3, 4.1, 4.2, 4.3）

    func testTabSwitchPreservesEditingStateAndReflectsSelectedTab() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        let marker1 = "プレビュー保持検証-\(Int(Date().timeIntervalSince1970))"
        beginDescriptionEditAppending(" \(marker1)")

        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "説明エディタ")
        let textBeforePreview = editor.value as? String ?? ""
        XCTAssertTrue(textBeforePreview.contains(marker1), "追記したテキストが編集フィールドに反映されている")
        // 初期状態は編集タブが選択済み（要件 1.4 相当の前提確認）。
        XCTAssertTrue(isTabSelected("編集"), "初期状態は編集タブが選択されている")
        attachScreenshot("7.2-1-editing-before-preview")

        // プレビュータブへ切替。
        selectTab("プレビュー")

        // エディタ(descriptionEditorField)は操作不能/非表示になる。
        XCTAssertFalse(editor.exists, "プレビュー中は編集フィールドがアクセシビリティツリーから隠される")
        XCTAssertTrue(isTabSelected("プレビュー"), "セグメントの選択状態がプレビューと一致する")
        XCTAssertFalse(isTabSelected("編集"), "編集タブは選択されていない")

        // プレビューにレンダリング結果（追記したマーカーを含む文章）が表示される。
        let renderedMarker = app.staticTexts.containing(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", marker1, marker1)
        ).firstMatch
        XCTAssertTrue(renderedMarker.waitForExistence(timeout: 10), "プレビューにレンダリング結果が表示される")
        attachScreenshot("7.2-2-preview-shown")

        // 編集タブへ戻る。
        selectTab("編集")

        let editorAgain = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editorAgain.waitForExistence(timeout: 10), "編集タブへ戻ると入力領域が再表示される")
        XCTAssertTrue(isTabSelected("編集"), "セグメントの選択状態が編集と一致する")
        XCTAssertFalse(isTabSelected("プレビュー"), "プレビュータブは選択されていない")

        let textAfterReturn = editorAgain.value as? String ?? ""
        XCTAssertTrue(textAfterReturn.contains(marker1), "プレビュー往復後も追記したテキストが保持される")

        // カーソル位置が保持され、続けて編集できることを確認する（末尾へ移動せず直接追記）。
        editorAgain.click()
        let marker2 = "続行検証-\(Int(Date().timeIntervalSince1970))"
        editorAgain.typeText(" \(marker2)")

        let textAfterContinuedEdit = editorAgain.value as? String ?? ""
        XCTAssertTrue(
            textAfterContinuedEdit.contains(marker1) && textAfterContinuedEdit.contains(marker2),
            "プレビュー往復後も編集を継続でき、両方の追記内容が反映される"
        )
        attachScreenshot("7.2-3-continue-editing-after-return")
    }

    // MARK: - 7.3: ショートカット切替（7.2 と直列実行前提。要件 2.1, 2.2, 2.3）

    func testShortcutTogglesPreviewAndMenuItemDisabledWithoutEditor() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        // 編集フィールドを表示していない状態（チケットを開いただけ）ではメニュー項目が無効。
        let viewMenu = app.menuBars.menuBarItems["表示"]
        XCTAssertTrue(viewMenu.waitForExistence(timeout: 10), "「表示」メニュー")
        viewMenu.click()
        let toggleMenuItem = app.menuBars.menuItems["編集 / プレビューを切り替え"]
        XCTAssertTrue(toggleMenuItem.waitForExistence(timeout: 5), "「編集 / プレビューを切り替え」メニュー項目")
        XCTAssertFalse(toggleMenuItem.isEnabled, "編集フィールド非表示時はメニュー項目が無効")
        attachScreenshot("7.3-1-menu-item-disabled")
        // メニューを閉じる。
        app.typeKey(.escape, modifierFlags: [])

        // 編集を開始するとフィールドにフォーカスが乗る。
        let marker = "ショートカット検証-\(Int(Date().timeIntervalSince1970))"
        beginDescriptionEditAppending(" \(marker)")
        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "説明エディタ")
        XCTAssertTrue(isTabSelected("編集"), "編集開始直後は編集タブが選択されている")

        // Cmd+Shift+P でプレビューへ切替。
        app.typeKey("p", modifierFlags: [.command, .shift])
        XCTAssertFalse(editor.exists, "ショートカットでプレビューへ切り替わり編集フィールドが隠れる")
        XCTAssertTrue(isTabSelected("プレビュー"), "セグメントの選択状態がプレビューと一致する")
        XCTAssertFalse(isTabSelected("編集"), "編集タブは選択されていない")
        attachScreenshot("7.3-2-shortcut-to-preview")

        // 再度 Cmd+Shift+P で編集へ戻る。
        app.typeKey("p", modifierFlags: [.command, .shift])
        let editorAgain = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editorAgain.waitForExistence(timeout: 10), "ショートカットで編集タブへ戻る")
        XCTAssertTrue(isTabSelected("編集"), "セグメントの選択状態が編集と一致する")
        XCTAssertFalse(isTabSelected("プレビュー"), "プレビュータブは選択されていない")
        attachScreenshot("7.3-3-shortcut-back-to-edit")
    }

    // MARK: - 7.4: 破棄確認ゲートと新規作成経路（7.2/7.3 と直列実行前提。要件 1.1, 5.2, 5.3）

    func testDiscardDialogCancelPreservesPreviewStateAndContent() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openIssue(project: "Sandbox", subject: "検証チケット")

        let marker = "破棄ダイアログ検証-\(Int(Date().timeIntervalSince1970))"
        beginDescriptionEditAppending(" \(marker)")

        selectTab("プレビュー")
        let renderedMarker = app.staticTexts.containing(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", marker, marker)
        ).firstMatch
        XCTAssertTrue(renderedMarker.waitForExistence(timeout: 10), "プレビュー表示中であることを確認")
        attachScreenshot("7.4-1-preview-before-close")

        // タブの × をクリック → 破棄確認ダイアログ（未保存変更あり）。
        app.buttons["closeTab-1"].firstMatch.click()

        // Touch Bar 上の同名要素を拾わないよう、ウィンドウ配下にスコープする。
        let window = app.windows.firstMatch
        let discardButton = window.buttons["破棄"].firstMatch
        XCTAssertTrue(discardButton.waitForExistence(timeout: 5), "破棄確認ダイアログが表示される")
        attachScreenshot("7.4-2-discard-dialog-from-preview")

        // キャンセルでプレビュー表示状態・編集内容が保持されたまま元の画面に留まる。
        window.buttons["キャンセル"].firstMatch.click()

        XCTAssertTrue(isTabSelected("プレビュー"), "キャンセル後もプレビューの選択状態が保持される")
        XCTAssertTrue(renderedMarker.waitForExistence(timeout: 5), "キャンセル後もプレビュー内容が保持される")

        // 編集タブへ戻ってテキストも保持されていることを確認する。
        selectTab("編集")
        let editor = app.textViews["descriptionEditorField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "編集タブへ戻れる")
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.contains(marker), "キャンセル後も編集内容が保持される")
        attachScreenshot("7.4-3-preserved-after-cancel")
    }

    func testComposerDescriptionPreviewRendersContent() throws {
        registerAndSelectServer(name: "Local6", url: redmine6URL, apiKey: redmine6Key)
        openComposer(project: "Sandbox")

        // 新規チケット作成シートの説明文フィールド（識別子なし。シート内で唯一の TextEditor）。
        let descriptionEditor = app.textViews.firstMatch
        XCTAssertTrue(descriptionEditor.waitForExistence(timeout: 10), "新規チケット作成の説明文フィールド")
        descriptionEditor.click()

        let marker = "新規作成プレビュー検証-\(Int(Date().timeIntervalSince1970))"
        descriptionEditor.typeText(marker)
        attachScreenshot("7.4-4-composer-editing")

        selectTab("プレビュー")

        let renderedMarker = app.staticTexts.containing(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", marker, marker)
        ).firstMatch
        XCTAssertTrue(renderedMarker.waitForExistence(timeout: 10), "新規チケット作成のプレビューにレンダリング結果が表示される")
        attachScreenshot("7.4-5-composer-preview")
    }
}
