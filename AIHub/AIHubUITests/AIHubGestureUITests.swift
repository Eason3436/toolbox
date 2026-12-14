import XCTest

/// 手勢與動畫測試（共用框架的 gesture 這一輪，整輪錄影）。
/// 只驗證「操作後與中斷後的畫面狀態正確」；流暢度、掉幀要看實機，模擬器錄影不能代表實機效能。
/// 每個關鍵動作前後用 ToolboxUITestKit.mark 留時間標記，框架會在那個時間點從影片取畫面。
final class AIHubGestureUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        guard (testRun?.failureCount ?? 0) > 0 else { return }
        let raw = name.split(separator: " ").last.map(String.init) ?? "test"
        let testName = raw.trimmingCharacters(in: CharacterSet(charactersIn: "]"))
        MainActor.assumeIsolated { ToolboxUITestKit.saveFailure(testName: testName) }
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AIHubUITestFixtures"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func shot(_ name: String) {
        ToolboxUITestKit.capture("g-\(name)")
    }

    @MainActor
    private func mark(_ label: String) {
        ToolboxUITestKit.mark(label)
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ title: String) {
        let button = app.tabBars.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "找不到分頁：\(title)")
        button.tap()
    }

    @MainActor
    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 5, _ message: String) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: timeout)
        XCTAssertFalse(element.exists, message)
    }

    @MainActor
    private func drag(_ app: XCUIApplication, from: CGVector, to: CGVector, hold: TimeInterval = 0.05) {
        let start = app.coordinate(withNormalizedOffset: from)
        start.press(forDuration: hold, thenDragTo: app.coordinate(withNormalizedOffset: to))
    }

    /// 記憶圖譜：捏合放大、拖曳平移、捏合縮小途中切到別的分頁再回來（中斷），圖譜要還在、可以再操作。
    @MainActor
    func testGraphPinchDragAndInterrupt() {
        let app = launch()
        tab(app, "記憶")
        let canvas = app.descendants(matching: .any)["memoryGraphCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "記憶分頁預設是圖譜")
        let stats = app.descendants(matching: .any)["memoryGraphStats"]
        XCTAssertTrue(stats.waitForExistence(timeout: 10))
        sleep(2)   // 力導向佈局收斂
        shot("graph-initial")

        mark("捏合放大")
        canvas.pinch(withScale: 1.8, velocity: 1.5)
        shot("graph-pinched-in")

        mark("拖曳平移")
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
        from.press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.55)))
        shot("graph-panned")

        mark("縮小鍵")
        let zoomOut = app.buttons["縮小"]
        if zoomOut.waitForExistence(timeout: 3) {
            zoomOut.tap()
            zoomOut.tap()
        }

        mark("捏合途中切分頁（中斷）")
        canvas.pinch(withScale: 0.6, velocity: -2)
        tab(app, "任務")
        tab(app, "記憶")
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "中斷後回來，圖譜要還在")
        XCTAssertTrue(stats.waitForExistence(timeout: 5), "中斷後回來，統計列要還在")
        XCTAssertTrue(canvas.isHittable, "中斷後圖譜要能再操作")
        mark("中斷後狀態")
        shot("graph-after-interrupt")
    }

    /// 底部面板：節點清單以中等高度出現，往上拖到大，往下滑關掉；關掉後馬上再打開，內容正確。
    @MainActor
    func testSheetDetentsAndDismiss() {
        let app = launch()
        tab(app, "記憶")
        let listButton = app.buttons["graphNodeListButton"]
        XCTAssertTrue(listButton.waitForExistence(timeout: 10))
        sleep(1)

        mark("打開面板")
        listButton.tap()
        let row = app.descendants(matching: .any)["graphNodeRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "面板裡要有節點清單")
        let mediumTop = row.frame.minY
        shot("sheet-medium")

        mark("往上拖到大")
        drag(app, from: CGVector(dx: 0.5, dy: 0.58), to: CGVector(dx: 0.5, dy: 0.12))
        sleep(1)
        XCTAssertTrue(row.exists)
        XCTAssertLessThan(row.frame.minY, mediumTop, "往上拖後面板應該變高（清單往上移）")
        shot("sheet-large")

        mark("往下滑關掉")
        for _ in 0..<3 where row.exists {
            drag(app, from: CGVector(dx: 0.5, dy: 0.2), to: CGVector(dx: 0.5, dy: 0.98))
            sleep(1)
        }
        waitUntilGone(row, "往下滑要能關掉面板")
        XCTAssertTrue(listButton.isHittable, "面板關掉後下面的圖譜要能操作")
        shot("sheet-dismissed")

        mark("馬上再打開")
        listButton.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "再打開時內容要正確")
        shot("sheet-reopened")
    }

    /// 鍵盤：點欄位時鍵盤出現、欄位不被擋住；按 return 換到密碼欄；在內容上往下拖（interactively）收鍵盤。
    @MainActor
    func testKeyboardShowAndInteractiveDismiss() {
        let app = launch(["-AIHubFixtureSignedOut"])
        let email = app.textFields["emailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))

        mark("點 email 欄")
        email.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "點輸入欄要出現軟體鍵盤（模擬器的硬體鍵盤要關）")
        sleep(1)
        XCTAssertLessThanOrEqual(email.frame.maxY, keyboard.frame.minY + 1, "email 欄被鍵盤擋住")
        shot("keyboard-email")

        mark("return 換到密碼欄")
        email.typeText("fixture.user@example.com\n")
        let password = app.secureTextFields["passwordField"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(keyboard.exists, "換欄位時鍵盤不應該收起來")
        XCTAssertLessThanOrEqual(password.frame.maxY, keyboard.frame.minY + 1, "密碼欄被鍵盤擋住")
        shot("keyboard-password")

        mark("往下拖收鍵盤")
        for _ in 0..<2 where keyboard.exists {
            drag(app, from: CGVector(dx: 0.5, dy: 0.3), to: CGVector(dx: 0.5, dy: 0.97), hold: 0.1)
            sleep(1)
        }
        waitUntilGone(keyboard, "登入頁設了 scrollDismissesKeyboard(.interactively)，往下拖要能收鍵盤")
        XCTAssertEqual(email.value as? String, "fixture.user@example.com", "收鍵盤不能清掉已輸入的內容")
        shot("keyboard-dismissed")
    }

    /// 捲動：記憶 Library 往下捲、點進詳情再返回，捲動位置要保留（同一列在同一個位置）。
    @MainActor
    func testScrollPositionPreservedAfterNavigation() {
        let app = launch()
        tab(app, "記憶")
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 10))
        control.buttons.element(boundBy: 1).tap()
        let rows = app.descendants(matching: .any).matching(identifier: "memoryRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let firstTopBefore = rows.firstMatch.frame.minY
        shot("scroll-top")

        mark("往下捲")
        app.swipeUp()
        sleep(1)
        var target: XCUIElement?
        for i in 0..<rows.count {
            let r = rows.element(boundBy: i)
            if r.exists, r.isHittable, r.frame.minY > 200 {
                target = r
                break
            }
        }
        guard let target else {
            XCTFail("捲動後找不到可以點的列")
            return
        }
        let label = target.label
        let yBefore = target.frame.minY
        XCTAssertNotEqual(rows.firstMatch.frame.minY, firstTopBefore, "往上滑後內容要移動")
        shot("scroll-scrolled")

        mark("進詳情")
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)["memoryDetailTitle"].waitForExistence(timeout: 10))
        shot("scroll-detail")

        mark("返回")
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        let same = app.descendants(matching: .any).matching(identifier: "memoryRow")
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(same.waitForExistence(timeout: 5), "返回後原本那一列要還在")
        sleep(1)
        XCTAssertEqual(same.frame.minY, yBefore, accuracy: 3, "返回後捲動位置要保留")
        shot("scroll-returned")
    }

    /// 快速連點分頁（轉場還沒結束就換下一個），最後停在最後點的分頁，內容正確。
    @MainActor
    func testRapidTabSwitchingSettlesOnLastTab() {
        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["總覽"].waitForExistence(timeout: 10))
        mark("快速連點分頁")
        for title in ["工作區", "記憶", "任務", "設定", "記憶", "總覽"] {
            app.tabBars.buttons[title].tap()
        }
        XCTAssertTrue(app.tabBars.buttons["總覽"].isSelected, "最後點的是總覽")
        let fixture = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "虛構")).firstMatch
        XCTAssertTrue(fixture.waitForExistence(timeout: 10), "總覽內容要正確顯示")
        shot("tabs-settled")

        mark("長按分頁（不應觸發其他動作）")
        app.tabBars.buttons["任務"].press(forDuration: 1.2)
        XCTAssertTrue(app.tabBars.buttons["任務"].isSelected, "長按也要切到該分頁")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        shot("tabs-long-press")
    }
}
