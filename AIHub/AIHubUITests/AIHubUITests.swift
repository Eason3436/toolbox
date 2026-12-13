import XCTest

/// UI 測試只用 DEBUG 的虛構資料（啟動參數 -AIHubUITestFixtures），不連網、不用真實帳號。
/// 截圖：CI 設 TEST_RUNNER_SCREENSHOT_DIR，這裡收到的是 SCREENSHOT_DIR，PNG 直接寫到那個資料夾。
final class AIHubUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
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
        XCTAssertTrue(button.waitForExistence(timeout: 10), "找不到分頁：\(title)")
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
        _ = waitForText(app, containing: "128")
        snapshot("03-memories")

        tab(app, "任務")
        _ = waitForText(app, containing: "整理參考資料")
        snapshot("04-tasks")

        tab(app, "設定")
        _ = waitForText(app, containing: "fi•")
        snapshot("05-settings")

        // Agent 區在偏好下面：List 只建立看得到的列，要捲下去才找得到
        let shared = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "共用帳號"))
            .firstMatch
        for _ in 0..<6 where !shared.exists {
            app.swipeUp()
        }
        XCTAssertTrue(shared.waitForExistence(timeout: 5), "shared_account 要標明共用帳號")
        snapshot("05b-settings-agents")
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
        _ = waitForText(app, containing: "整理參考資料")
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
        sleep(1)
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
}
