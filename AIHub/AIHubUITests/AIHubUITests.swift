import XCTest

/// UI 測試只用 DEBUG 的虛構資料（啟動參數 -AIHubUITestFixtures），不連網、不用真實帳號。
/// 截圖：CI 設 TEST_RUNNER_SCREENSHOT_DIR，這裡收到的是 SCREENSHOT_DIR，PNG 直接寫到那個資料夾。
final class AIHubUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 失敗時留一張當下的截圖（zz-failed-測試名稱），方便從 artifact 看原因。
    override func tearDownWithError() throws {
        guard (testRun?.failureCount ?? 0) > 0 else { return }
        let raw = name.split(separator: " ").last.map(String.init) ?? "test"
        let testName = raw.trimmingCharacters(in: CharacterSet(charactersIn: "]"))
        // 只把 PNG 資料帶出主執行緒的閉包，不在裡面用 self（Swift 6 會擋）。
        let png = MainActor.assumeIsolated { XCUIScreen.main.screenshot().pngRepresentation }
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("zz-failed-\(testName).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url)
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AIHubUITestFixtures"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: url)
        }
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ title: String) {
        let button = app.tabBars.buttons[title]
        // 往下捲動後分頁列會縮成目前分頁的一顆圖示，點它才會展開。
        if !button.waitForExistence(timeout: 3) { app.tabBars.buttons.firstMatch.tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "找不到分頁：\(title)")
        button.tap()
    }

    /// 頂部分段控制（記憶：Graph／Library／Timeline；任務：共用／Agent／動態／最近）。
    @MainActor
    private func segment(_ app: XCUIApplication, _ index: Int) {
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 10), "找不到分段控制")
        control.buttons.element(boundBy: index).tap()
    }

    /// 任務頁的分頁列（共用／Agent／動態／最近）：自訂的固定分頁列，不是系統分段控制。
    @MainActor
    private func taskMode(_ app: XCUIApplication, _ index: Int) {
        let modes = ["shared", "agents", "stream", "recent"]
        let button = app.buttons["taskMode-\(modes[index])"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "找不到任務分頁列")
        button.tap()
    }

    @MainActor
    private func waitForText(_ app: XCUIApplication, containing text: String, timeout: TimeInterval = 10) -> XCUIElement {
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "畫面上沒有出現：\(text)")
        return element
    }

    @MainActor
    func testFiveTabs() {
        let app = launch()
        _ = waitForText(app, containing: "虛構")
        sleep(1)
        snapshot("01-overview")

        tab(app, "工作區")
        _ = waitForText(app, containing: "週末讀書計畫")
        snapshot("02-workspaces")

        tab(app, "記憶")
        XCTAssertTrue(app.descendants(matching: .any)["memoryGraphStats"].waitForExistence(timeout: 10), "記憶分頁預設是 Graph")
        sleep(2)
        snapshot("03-memories")

        tab(app, "任務")
        _ = waitForText(app, containing: "虛構任務")
        snapshot("04-tasks")

        // 原本的任務列表還在（最近任務；分段：共用、Agent、動態、最近）
        taskMode(app, 3)
        _ = waitForText(app, containing: "整理參考資料")
        snapshot("04b-recent-tasks")
        taskMode(app, 0)

        tab(app, "設定")
        _ = waitForText(app, containing: "fi•")
        snapshot("05-settings")

        // shared_account 要標明共用帳號（Agent 管理在帳號下面）
        let shared = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "共用帳號"))
            .firstMatch
        for _ in 0..<6 where !shared.exists {
            app.swipeUp()
        }
        XCTAssertTrue(shared.waitForExistence(timeout: 5), "shared_account 要標明共用帳號")
        app.swipeUp()
        snapshot("05b-settings-more")
    }

    @MainActor
    func testWorkspaceDetailAndCompare() {
        let app = launch()
        tab(app, "工作區")
        let row = waitForText(app, containing: "週末讀書計畫")
        row.tap()
        _ = waitForText(app, containing: "週末複習")
        sleep(1)
        snapshot("06-workspace-detail")

        let compare = app.descendants(matching: .any)["compareButton"]
        if compare.waitForExistence(timeout: 5) == false {
            app.swipeUp()
        }
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.tap()
        _ = waitForText(app, containing: "新增")
        sleep(1)
        snapshot("07-compare")
    }

    @MainActor
    func testDarkAppearance() {
        let app = launch(["-AIHubFixtureDark"])
        _ = waitForText(app, containing: "虛構")
        sleep(1)
        snapshot("08-overview-dark")

        tab(app, "工作區")
        waitForText(app, containing: "週末讀書計畫").tap()
        _ = waitForText(app, containing: "週末複習")
        sleep(1)
        snapshot("09-detail-dark")
    }

    @MainActor
    func testAccessibilityTextSize() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        _ = waitForText(app, containing: "虛構")
        sleep(1)
        snapshot("10-overview-large-text")

        tab(app, "任務")
        _ = waitForText(app, containing: "虛構任務")
        snapshot("11-tasks-large-text")
    }

    /// 第一次打開：還沒有後端設定 → 輸入網址和 key。secret key 會被擋，publishable key 存好後回到可登入的登入頁。
    @MainActor
    func testBackendSetup() {
        let app = launch(["-AIHubFixtureScenario", "unconfigured"])
        _ = waitForText(app, containing: "還沒設定 AI Hub 後端")
        sleep(1)
        snapshot("16-unconfigured")

        let open = app.buttons["openBackendSetup"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()

        let url = app.textFields["backendURLField"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.tap()
        url.typeText("https://example-project.supabase.co")
        let key = app.descendants(matching: .any)["backendKeyField"]
        key.tap()
        key.typeText("sb_secret_fixture")
        app.buttons["backendSaveButton"].tap()
        _ = waitForText(app, containing: "secret key")
        snapshot("17-backend-secret-rejected")

        key.tap()
        key.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
        key.typeText("sb_publishable_fixture")
        app.buttons["backendSaveButton"].tap()

        // 存好後回到登入頁：可以輸入帳密，下方顯示專案主機名稱
        XCTAssertTrue(app.textFields["emailField"].waitForExistence(timeout: 10))
        _ = waitForText(app, containing: "example-project.supabase.co")
        sleep(1)
        snapshot("18-login-configured")
    }

    @MainActor
    func testLoginFlow() {
        let app = launch(["-AIHubFixtureSignedOut"])
        let email = app.textFields["emailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        snapshot("12-login")

        email.tap()
        email.typeText("fixture.user@example.com")
        let password = app.secureTextFields["passwordField"]
        password.tap()
        password.typeText("wrong")
        app.buttons["signInButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["signInError"].waitForExistence(timeout: 10))
        snapshot("13-login-error")

        password.tap()
        password.typeText("-fixed")
        app.buttons["signInButton"].tap()
        XCTAssertTrue(app.tabBars.buttons["總覽"].waitForExistence(timeout: 10))
    }

    /// 讀取中顯示骨架（只有色塊、沒有數字），資料到了換成真正的內容。
    @MainActor
    func testLoadingSkeletonThenData() {
        let app = launch(["-AIHubFixtureScenario", "slow"])
        _ = waitForText(app, containing: "正在讀取總覽", timeout: 5)
        snapshot("14-loading")
        _ = waitForText(app, containing: "虛構", timeout: 15)
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "正在讀取總覽")).firstMatch.exists)
    }

    /// 伺服器錯誤：顯示原因與「重試」；按了真的再送一次，成功就顯示資料。
    @MainActor
    func testServerErrorThenRetry() {
        let app = launch(["-AIHubFixtureScenario", "flaky"])
        _ = waitForText(app, containing: "伺服器暫時無法回應")
        sleep(2)
        snapshot("14b-server-error")
        let retry = app.buttons["retryButton"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        _ = waitForText(app, containing: "週末讀書計畫")
        snapshot("14c-after-retry")
    }

    /// 登入逾期：回登入頁、說明原因、email 先帶好。
    @MainActor
    func testSessionExpiredReturnsToLogin() {
        let app = launch(["-AIHubFixtureScenario", "expired"])
        _ = waitForText(app, containing: "登入已逾期")
        let email = app.textFields["emailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        XCTAssertEqual(email.value as? String, "fixture.user@example.com")
        XCTAssertFalse(app.tabBars.buttons["總覽"].exists, "逾期後不能再看到資料")
        snapshot("14d-session-expired")
    }

    // MARK: - Agent 管理

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String, scrollingUp: Bool = true) -> XCUIElement {
        let element = app.descendants(matching: .any)[identifier]
        for _ in 0..<6 where !element.exists || !element.isHittable {
            if scrollingUp { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5), "找不到：\(identifier)")
        return element
    }

    /// 等元素消失（移除時有轉場動畫，馬上檢查可能還在）。
    @MainActor
    private func waitUntilGone(_ element: XCUIElement, _ message: String) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: 5)
        XCTAssertFalse(element.exists, message)
    }

    @MainActor
    private func openAgent(_ app: XCUIApplication, _ id: String) {
        tab(app, "設定")
        let row = app.descendants(matching: .any)["agentRow-\(id)"]
        // 同品牌有多個連線時收在群組裡（Agent Registry），先展開。
        let group = app.descendants(matching: .any)["agentGroup-\(id)"].firstMatch
        if !row.waitForExistence(timeout: 5), group.exists {
            group.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "設定頁要列出 Agent \(id)")
        row.tap()
    }

    /// 可管理的 Agent：改權限模式＋延長期限 → 確認視窗 → 套用 → 重新讀取後顯示新設定。
    @MainActor
    func testAgentManagement() {
        let app = launch()
        tab(app, "設定")
        _ = waitForText(app, containing: "Agent 管理")
        sleep(1)
        snapshot("19-settings-agents")

        openAgent(app, "muse")
        _ = waitForText(app, containing: "權限模式")
        sleep(1)
        snapshot("20-agent-detail")

        element(app, "profile-read_only").tap()
        let renew = element(app, "renewToggle")
        renew.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        _ = element(app, "renewStepper")
        sleep(1)
        snapshot("21-agent-editing")

        let save = app.buttons["saveAgentButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "寫入前要確認")
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "唯讀")).firstMatch.exists)
        snapshot("22-agent-confirm")
        alert.buttons["套用"].firstMatch.tap()

        _ = waitForText(app, containing: "重新讀取後的最新設定")
        waitUntilGone(app.buttons["saveAgentButton"], "成功後草稿改成伺服器的新設定")
        sleep(1)
        snapshot("23-agent-saved")
    }

    /// 409：不覆蓋，重新載入，告訴使用者剛才想改什麼。
    @MainActor
    func testAgentConflictReloads() {
        let app = launch(["-AIHubFixtureScenario", "conflict"])
        openAgent(app, "muse")
        _ = waitForText(app, containing: "權限模式")
        element(app, "profile-read_only").tap()
        let save = app.buttons["saveAgentButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["套用"].firstMatch.tap()

        _ = waitForText(app, containing: "設定已被其他地方更新")
        _ = waitForText(app, containing: "你剛才想改的")
        waitUntilGone(app.buttons["saveAgentButton"], "衝突後不能拿舊版本再送")
        sleep(1)
        snapshot("24-agent-conflict")
    }

    /// manageable 是 false：只能檢視，沒有任何編輯控制。
    @MainActor
    func testAgentNotManageableIsReadOnly() {
        let app = launch()
        openAgent(app, "claude")
        _ = waitForText(app, containing: "只能檢視")
        XCTAssertFalse(app.switches["agentEnabledToggle"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["profile-read_only"].exists)
        XCTAssertFalse(app.buttons["saveAgentButton"].exists)
        sleep(1)
        snapshot("25-agent-readonly")
    }

    @MainActor
    func testAgentAuditLog() {
        let app = launch()
        tab(app, "設定")
        let link = app.descendants(matching: .any)["auditLogLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        _ = waitForText(app, containing: "更新設定")
        _ = waitForText(app, containing: "操作者")
        sleep(1)
        snapshot("26-agent-audit")
    }

    @MainActor
    func testForbiddenIsNotShownAsEmpty() {
        let app = launch(["-AIHubFixtureScenario", "forbidden"])
        _ = waitForText(app, containing: "權限")
        snapshot("15-forbidden")

        let again = app.buttons["signInAgainButton"]
        XCTAssertTrue(again.waitForExistence(timeout: 5), "403 要提供重新登入")
        again.tap()
        _ = waitForText(app, containing: "請重新登入")
        XCTAssertEqual(app.textFields["emailField"].value as? String, "fixture.user@example.com")
    }

    // MARK: - 記憶管理

    /// 有識別碼就用識別碼，選單裡的按鍵有時只認得文字。
    @MainActor
    private func button(_ app: XCUIApplication, _ identifier: String, label: String) -> XCUIElement {
        // 確認視窗的按鍵在 iOS 26 起的模擬器上可能出現兩份，取第一個。
        let byID = app.buttons.matching(identifier: identifier).firstMatch
        if byID.waitForExistence(timeout: 3) { return byID }
        let byLabel = app.buttons[label].firstMatch
        XCTAssertTrue(byLabel.waitForExistence(timeout: 5), "找不到按鍵：\(label)")
        return byLabel
    }

    /// 往下捲到這段文字出現（列表懶載入，畫面外的列不存在）。
    /// `inSheet`：半高 sheet 裡用座標從 sheet 下半部往上拖（先把 sheet 拉到全高，再捲列表），
    /// 對元素 swipeUp 在 sheet 裡不一定會捲動。
    @MainActor
    @discardableResult
    private func scrollToText(_ app: XCUIApplication, containing text: String, inSheet: Bool = false) -> XCUIElement {
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
        if !element.waitForExistence(timeout: 3) {
            for _ in 0..<6 where !element.exists {
                if inSheet {
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                    start.press(forDuration: 0.05, thenDragTo: end)
                } else {
                    app.swipeUp()
                }
                _ = element.waitForExistence(timeout: 1)
            }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5), "捲到底也沒有出現：\(text)")
        return element
    }

    /// 捲到看得到這段文字的列再點。
    @MainActor
    private func tapRow(_ app: XCUIApplication, containing text: String) {
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
        // 列表是懶載入：還沒捲到的列不存在，先往下捲到出現。
        if !row.waitForExistence(timeout: 5) {
            for _ in 0..<8 where !row.exists {
                app.swipeUp()
            }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "畫面上沒有出現：\(text)")
        for _ in 0..<6 where !row.isHittable {
            app.swipeUp()
        }
        row.tap()
    }

    @MainActor
    private func openLibraryMemory(_ app: XCUIApplication, _ title: String) {
        tab(app, "記憶")
        segment(app, 1)
        XCTAssertTrue(app.descendants(matching: .any)["memoryRow"].firstMatch.waitForExistence(timeout: 10))
        tapRow(app, containing: title)
        XCTAssertTrue(app.descendants(matching: .any)["memoryDetailTitle"].waitForExistence(timeout: 10))
    }

    /// Graph（預設、私人隱藏）→ 節點清單 → 記憶詳情 Sheet；Timeline 依更新時間。
    @MainActor
    func testMemoryGraphAndTimeline() {
        let app = launch()
        tab(app, "記憶")
        XCTAssertTrue(app.descendants(matching: .any)["memoryGraphStats"].waitForExistence(timeout: 10))
        _ = waitForText(app, containing: "私人已隱藏")
        sleep(2)
        snapshot("27-memory-graph")

        app.buttons["graphNodeListButton"].tap()
        let row = app.descendants(matching: .any)["graphNodeRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "私人日記")).firstMatch.exists, "私人記憶預設隱藏")
        snapshot("28-graph-node-list")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["memoryDetailTitle"].waitForExistence(timeout: 10), "點節點要開記憶詳情")
        sleep(1)
        snapshot("29-graph-memory-sheet")
        app.buttons["closeMemorySheet"].tap()

        segment(app, 2)
        _ = waitForText(app, containing: "週末讀書節奏")
        sleep(1)
        snapshot("30-memory-timeline")
    }

    /// Library → 詳情（Markdown 正文）→ 編輯並儲存 → 歷史版本 → 還原舊版（先確認）。
    @MainActor
    func testMemoryEditAndRestore() {
        let app = launch()
        tab(app, "記憶")
        segment(app, 1)
        XCTAssertTrue(app.descendants(matching: .any)["memoryRow"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("31-memory-library")

        tapRow(app, containing: "週末讀書節奏")
        XCTAssertTrue(app.descendants(matching: .any)["memoryDetailTitle"].waitForExistence(timeout: 10))
        _ = waitForText(app, containing: "複習")
        sleep(1)
        snapshot("32-memory-detail")

        app.buttons["memoryActionsMenu"].tap()
        button(app, "editMemoryButton", label: "編輯").tap()
        let title = app.descendants(matching: .any)["memoryTitleField"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(" edited")
        snapshot("33-memory-editor")
        app.buttons["saveMemoryButton"].tap()
        _ = waitForText(app, containing: "已儲存")
        _ = waitForText(app, containing: "edited")
        sleep(1)
        snapshot("34-memory-saved")

        app.buttons["memoryActionsMenu"].tap()
        button(app, "showVersionsButton", label: "歷史版本").tap()
        let versions = app.descendants(matching: .any).matching(identifier: "memoryVersionRow")
        XCTAssertTrue(versions.firstMatch.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(versions.count, 4, "原本 3 版＋剛才存的 1 版")
        snapshot("35-memory-versions")
        versions.element(boundBy: versions.count - 1).tap()

        let restore = app.buttons["restoreVersionButton"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("36-memory-version")
        restore.tap()
        button(app, "confirmRestoreButton", label: "還原").tap()
        _ = waitForText(app, containing: "已還原成第 1 版的內容")
        sleep(1)
        snapshot("37-memory-restored")
    }

    /// 409：不覆蓋，讀回最新版，讓使用者選要用最新版還是保留自己的修改。
    @MainActor
    func testMemoryConflictDoesNotOverwrite() {
        let app = launch(["-AIHubFixtureScenario", "conflict"])
        openLibraryMemory(app, "週末讀書節奏")
        app.buttons["memoryActionsMenu"].tap()
        button(app, "editMemoryButton", label: "編輯").tap()
        let title = app.descendants(matching: .any)["memoryTitleField"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(" conflict")
        app.buttons["saveMemoryButton"].tap()

        _ = waitForText(app, containing: "記憶已在其他地方更新")
        XCTAssertTrue(app.buttons["adoptLatestButton"].waitForExistence(timeout: 10), "要讓使用者選擇，不直接覆蓋")
        XCTAssertTrue(app.buttons["keepMineButton"].exists)
        sleep(1)
        snapshot("38-memory-conflict")
    }

    /// 新增記憶：只能選個人或私人。
    @MainActor
    func testCreateMemory() {
        let app = launch()
        tab(app, "記憶")
        app.buttons["newMemoryButton"].tap()
        let title = app.descendants(matching: .any)["memoryTitleField"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("UITest memory")
        let body = app.descendants(matching: .any)["memoryContentEditor"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.tap()
        body.typeText("first line")
        XCTAssertFalse(app.buttons["共用"].exists, "不能新增共用記憶")
        snapshot("39-memory-create")
        app.buttons["saveMemoryButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["memoryDetailTitle"].waitForExistence(timeout: 10), "新增後打開新的記憶")
        _ = waitForText(app, containing: "UITest memory")
    }

    /// 封存前要確認，不提供永久刪除。
    @MainActor
    func testArchiveNeedsConfirmation() {
        let app = launch()
        openLibraryMemory(app, "作文先寫大綱")
        app.buttons["memoryActionsMenu"].tap()
        XCTAssertFalse(app.buttons["刪除"].exists, "不能有永久刪除")
        button(app, "archiveMemoryButton", label: "封存").tap()
        let confirm = button(app, "confirmArchiveButton", label: "封存")
        snapshot("40-memory-archive-confirm")
        confirm.tap()
        _ = waitForText(app, containing: "已封存")
    }

    // MARK: - 共用任務中心

    @MainActor
    func testSharedTaskDetail() {
        let app = launch()
        tab(app, "任務")
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("41-task-center")

        tapRow(app, containing: "整理第二週讀書筆記")
        XCTAssertTrue(app.descendants(matching: .any)["taskDetailTitle"].waitForExistence(timeout: 10))
        sleep(1)
        snapshot("42-task-detail")
        _ = element(app, "taskOutcomeCard")
        snapshot("43-task-detail-outcome")
        _ = element(app, "taskTimelineCard")
        snapshot("44-task-detail-timeline")
        XCTAssertFalse(app.buttons["requeueTaskButton"].exists, "進行中的任務不能重新開放")
    }

    /// 等待確認的任務：確認後重新開放，伺服器回傳後狀態變成待認領。
    @MainActor
    func testRequeueWaitingTask() {
        let app = launch()
        tab(app, "任務")
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10))
        tapRow(app, containing: "英文作文第一段")
        let requeue = app.buttons["requeueTaskButton"]
        XCTAssertTrue(requeue.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("45-task-waiting")
        requeue.tap()
        button(app, "confirmRequeueButton", label: "重新開放").tap()
        _ = waitForText(app, containing: "已重新開放")
        waitUntilGone(requeue, "重新開放後不再是等待中")
        _ = waitForText(app, containing: "待處理")
        sleep(1)
        snapshot("46-task-requeued")
    }

    // MARK: - Agent 協作元件（原生）

    /// 共用任務列表⇄看板（iPhone 一次一欄），Agent 看板（啟用≠在線、未登記、待接手的交接、跳到該 Agent 的任務）。
    @MainActor
    func testTaskBoardAndAgentBoard() {
        let app = launch()
        tab(app, "任務")
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["taskLayoutToggle"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["boardCard"].firstMatch.waitForExistence(timeout: 10), "看板要有任務卡")
        sleep(1)
        snapshot("47-task-board")
        app.swipeLeft()
        sleep(1)
        snapshot("48-task-board-next-column")
        app.buttons["taskLayoutToggle"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10), "切回列表")

        taskMode(app, 1)
        XCTAssertTrue(app.descendants(matching: .any)["agentBoardRow-claude"].waitForExistence(timeout: 10))
        _ = waitForText(app, containing: "不代表 Agent 現在在線")
        _ = waitForText(app, containing: "沒有心跳紀錄")
        sleep(1)
        snapshot("49-agent-board")
        _ = element(app, "agentBoardRow-gemini")
        _ = waitForText(app, containing: "未登記")
        _ = waitForText(app, containing: "待接手的交接")
        snapshot("50-agent-board-handoff")

        app.swipeDown()
        app.swipeDown()
        let showClaude = app.buttons["agentShowTasks-claude"]
        for _ in 0..<4 where !showClaude.isHittable { app.swipeUp() }
        showClaude.tap()
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10), "回到共用任務")
        _ = waitForText(app, containing: "整理第二週讀書筆記")
        // 只看共用任務列：Agent 看板留在背後（不重建、已隱藏），它自己的任務清單不算。
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "sharedTaskRow", "查週末天氣")).firstMatch.exists,
            "只列 Claude 的任務")
    }

    /// 協作動態：通訊中心未開放的說明＋任務時間軸與交接紀錄組成的動態，不顯示假訊息。
    @MainActor
    func testCollaborationStream() {
        let app = launch()
        tab(app, "任務")
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10))
        taskMode(app, 2)
        _ = waitForText(app, containing: "AI 之間的訊息尚未開放")
        XCTAssertTrue(app.descendants(matching: .any)["streamEvent"].firstMatch.waitForExistence(timeout: 10), "要有時間軸事件")
        _ = waitForText(app, containing: "等你確認")
        sleep(1)
        snapshot("51-collaboration-stream")
        app.buttons["streamAgentFilter"].tap()
        let codex = app.buttons["Codex"].firstMatch
        XCTAssertTrue(codex.waitForExistence(timeout: 5))
        codex.tap()
        _ = waitForText(app, containing: "第一段完成")
        sleep(1)
        snapshot("52-collaboration-stream-codex")
    }

    /// 交接：接力、傳遞資料（依種類）、遺失項目、交接當時的存檔點；沒附資料的交接要明說。存檔點有歷史才比較差異。
    @MainActor
    func testHandoffAndCheckpoints() {
        let app = launch()
        tab(app, "任務")
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10))
        tapRow(app, containing: "整理第二週讀書筆記")
        XCTAssertTrue(app.descendants(matching: .any)["taskDetailTitle"].waitForExistence(timeout: 10))

        let checkpointRow = element(app, "checkpointRow-3")
        _ = waitForText(app, containing: "完成 +1")
        snapshot("53-task-checkpoints")
        checkpointRow.tap()
        _ = waitForText(app, containing: "跟第 2 版比較")
        _ = waitForText(app, containing: "只能查看")
        sleep(1)
        snapshot("54-checkpoint-diff")
        app.buttons["checkpointDoneButton"].tap()

        let handoff = element(app, "handoffRow-h1-1")
        _ = waitForText(app, containing: "遺失 1 項")
        snapshot("55-task-handoffs")
        handoff.tap()
        // 交接詳情是半高 sheet：在 sheet 裡的元素上滑，先展開再往下捲。
        _ = waitForText(app, containing: "第二章前半筆記")
        sleep(1)
        snapshot("56-handoff-detail")
        scrollToText(app, containing: "沒有傳過去", inSheet: true)
        sleep(1)
        snapshot("57-handoff-lost-items")
        scrollToText(app, containing: "交接當時的存檔點", inSheet: true)
        snapshot("57b-handoff-checkpoint")
        app.buttons["handoffDoneButton"].tap()

        // 沒附資料的交接、沒有存檔歷史的任務
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapRow(app, containing: "英文作文第一段")
        XCTAssertTrue(app.descendants(matching: .any)["taskDetailTitle"].waitForExistence(timeout: 10))
        _ = element(app, "checkpointLatest")
        _ = waitForText(app, containing: "伺服器只提供最新的存檔點")
        element(app, "handoffRow-h3-1").tap()
        _ = waitForText(app, containing: "交出")
        scrollToText(app, containing: "這筆交接紀錄沒有附傳遞資料", inSheet: true)
        sleep(1)
        snapshot("58-handoff-no-payload")
        scrollToText(app, containing: "不是交接當時的", inSheet: true)
    }

    /// 工作區版本線：第 3 版接在第 1 版後面，第 2 版畫成分支；只能查看與比較。
    @MainActor
    func testWorkspaceBranchTimeline() {
        let app = launch()
        tab(app, "工作區")
        tapRow(app, containing: "英文作文草稿")
        _ = element(app, "revisionRow-2")
        _ = waitForText(app, containing: "分支")
        _ = waitForText(app, containing: "沒有提供還原版本的功能")
        sleep(1)
        snapshot("59-workspace-branches")
    }

    /// 核准要求：只顯示伺服器回傳的，沒有核准／拒絕鍵；分頁上顯示等待中的數量。
    @MainActor
    func testPermissionRequestsReadOnly() {
        let app = launch()
        _ = waitForText(app, containing: "虛構")
        tab(app, "設定")
        let request = element(app, "permissionRequest-fx-perm-1")
        _ = waitForText(app, containing: "等待核准")
        sleep(1)
        snapshot("60-permission-requests")
        request.tap()
        XCTAssertTrue(app.descendants(matching: .any)["permissionRequestDetail"].firstMatch.waitForExistence(timeout: 10)
            || app.navigationBars["核准要求"].waitForExistence(timeout: 5), "要推進核准要求詳情")
        sleep(1)
        snapshot("61-permission-detail")
        scrollToText(app, containing: "App 不能核准或拒絕這個要求")
        XCTAssertFalse(app.buttons["核准"].exists, "不能有本機核准")
        XCTAssertFalse(app.buttons["拒絕"].exists, "不能有本機拒絕")
        sleep(1)
        snapshot("61b-permission-read-only-note")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["permissionRequest-fx-perm-1"].waitForExistence(timeout: 5))
    }

    /// 記憶面板：分類標籤（伺服器筆數）、依分類分組、滑動封存要先確認。圖譜有關聯篩選與縮放比例。
    @MainActor
    func testMemoryPanelAndGraphControls() {
        let app = launch()
        tab(app, "記憶")
        XCTAssertTrue(app.descendants(matching: .any)["memoryGraphStats"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["graphZoomLabel"].waitForExistence(timeout: 10))
        app.buttons["graphRelationFilter"].tap()
        let dashed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "顯示分類虛線"))
            .firstMatch
        XCTAssertTrue(dashed.waitForExistence(timeout: 5), "關聯篩選選單要能關掉分類虛線")
        sleep(1)
        snapshot("62-graph-relation-filter")
        dashed.tap()

        segment(app, 1)
        XCTAssertTrue(app.descendants(matching: .any)["memoryRow"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["memoryScopeChip-all"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("63-memory-panel")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "作文先寫大綱"))
            .firstMatch
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.swipeLeft()
        button(app, "swipeArchiveButton", label: "封存").tap()
        let confirm = button(app, "confirmArchiveButton", label: "封存")
        snapshot("64-memory-panel-archive-confirm")
        confirm.tap()
        _ = waitForText(app, containing: "已封存")
    }

    // MARK: - 0.6.0

    /// 任務頁分頁列：四頁來回、快速連點，分頁列的位置與大小都不變（之前共用頁靠左、其他頁置中）。
    @MainActor
    func testTaskModeBarStaysPut() {
        let app = launch()
        tab(app, "任務")
        let shared = app.buttons["taskMode-shared"]
        XCTAssertTrue(shared.waitForExistence(timeout: 10))
        let origin = shared.frame
        for index in [1, 2, 3, 0, 2, 1, 3, 0] {
            taskMode(app, index)
            XCTAssertEqual(shared.frame.minX, origin.minX, accuracy: 0.5, "分頁列不能跳位置")
            XCTAssertEqual(shared.frame.height, origin.height, accuracy: 0.5, "分頁列高度不變")
        }
        // 快速連點
        for _ in 0..<3 {
            app.buttons["taskMode-stream"].tap()
            app.buttons["taskMode-recent"].tap()
            app.buttons["taskMode-shared"].tap()
        }
        XCTAssertEqual(shared.frame.minX, origin.minX, accuracy: 0.5)
        XCTAssertTrue(app.buttons["taskLayoutToggle"].waitForExistence(timeout: 5), "回到共用頁，右上角按鈕要回來")
        snapshot("70-task-mode-bar-shared")
        taskMode(app, 2)
        XCTAssertFalse(app.buttons["taskLayoutToggle"].exists, "其他頁不放共用頁的按鈕")
        sleep(1)
        snapshot("71-task-mode-bar-stream")
    }

    /// Agent 管理依品牌分組：Claude 一列，展開看到 claude／claude_code／duet 各自的狀態；dot_cloud_oauth_read 顯示 Dot。
    @MainActor
    func testAgentGroupsExpand() {
        let app = launch()
        tab(app, "設定")
        let group = app.descendants(matching: .any)["agentGroup-claude"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), "Claude 家族要收成一列")
        XCTAssertFalse(app.descendants(matching: .any)["agentRow-claude_code"].exists, "收起時看不到子連線")
        snapshot("72-agent-groups")
        group.tap()
        XCTAssertTrue(app.descendants(matching: .any)["agentRow-claude_code"].waitForExistence(timeout: 5), "展開看到 Claude Code 連線")
        XCTAssertTrue(app.descendants(matching: .any)["agentRow-duet"].exists)
        sleep(1)
        snapshot("73-agent-group-expanded")
        XCTAssertTrue(app.descendants(matching: .any)["agentGroup-dot"].exists, "dot_cloud_oauth_read 跟 dot 同一組")
    }

    /// 任務詳情時間軸：事件、版本、展開完整紀錄；工作區的續作卡與相關任務；深色。
    @MainActor
    func testTimelineAndContinuationDark() {
        let app = launch(["-AIHubFixtureDark"])
        tab(app, "任務")
        XCTAssertTrue(app.descendants(matching: .any)["sharedTaskRow"].firstMatch.waitForExistence(timeout: 10))
        tapRow(app, containing: "整理第二週讀書筆記")
        let timeline = element(app, "taskTimelineCard")
        timeline.swipeUp()
        sleep(1)
        snapshot("74-timeline-dark")
        let expand = app.buttons["timelineExpandButton"]
        if expand.waitForExistence(timeout: 3) {
            expand.tap()
            sleep(1)
            snapshot("75-timeline-expanded-dark")
        }

        tab(app, "工作區")
        waitForText(app, containing: "週末讀書計畫").tap()
        XCTAssertTrue(app.descendants(matching: .any)["workspaceContinuationCard"].waitForExistence(timeout: 10), "最新版要有續作卡")
        XCTAssertTrue(app.buttons["copyResumePrompt"].exists)
        sleep(1)
        snapshot("76-workspace-continuation-dark")
    }
}
