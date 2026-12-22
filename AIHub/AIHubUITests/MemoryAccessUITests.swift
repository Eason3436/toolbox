import XCTest

/// 記憶庫分類與各 AI 權限（虛構資料）。截圖寫法跟 AIHubUITests 一樣。
final class MemoryAccessUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 失敗時留下當時的畫面（跟 AIHubUITests 同一種寫法）。
    override func tearDownWithError() throws {
        guard (testRun?.failureCount ?? 0) > 0 else { return }
        let png = MainActor.assumeIsolated { XCUIScreen.main.screenshot().pngRepresentation }
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty else { return }
        let test = name.filter { $0.isLetter || $0.isNumber }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("zz-failed-\(test).png"))
    }

    @MainActor
    private func launch(_ extra: [String] = [], tab: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AIHubUITestFixtures"] + extra
        app.launch()
        let button = app.tabBars.buttons[tab]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        button.tap()
        return app
    }

    @MainActor
    private func snapshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    @MainActor
    private func find(_ app: XCUIApplication, _ identifier: String, scrolling: Bool = false) -> XCUIElement {
        let element = app.descendants(matching: .any)[identifier].firstMatch
        if scrolling {
            for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 10), "找不到 \(identifier)")
        return element
    }

    @MainActor
    private func text(_ app: XCUIApplication, _ text: String) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "畫面上沒有出現：\(text)")
    }

    /// 從記憶庫的角度開放權限 → 確認 → 看稽核 → 檢查並啟用。
    @MainActor
    func testGrantReviewAndActivate() {
        let app = launch(tab: "設定")
        find(app, "memoryLibrariesLink", scrolling: true).tap()
        _ = find(app, "memoryAccessNotEnforced")
        snapshot("80-memory-libraries")

        find(app, "memoryLibraryRow-lib-development").tap()
        find(app, "accessPicker-muse", scrolling: true).tap()
        app.buttons["讀寫"].firstMatch.tap()
        snapshot("81-library-access")
        find(app, "saveMemoryAccessButton").tap()
        text(app, "新增權限")
        snapshot("82-access-confirm")
        app.alerts.buttons["套用"].firstMatch.tap()
        text(app, "已更新權限")

        app.navigationBars.buttons.firstMatch.tap()
        find(app, "memoryAccessActivationLink").tap()
        sleep(1)
        snapshot("83-access-activation")
        find(app, "activateMemoryAccessButton", scrolling: true).tap()
        let confirm = app.alerts.buttons["啟用"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "啟用前要確認")
        snapshot("83b-access-activation-confirm")
        confirm.tap()
        text(app, "已啟用權限限制")

        app.navigationBars.buttons.firstMatch.tap()
        _ = find(app, "memoryAccessEnforced")
        find(app, "memoryAccessAuditLink", scrolling: true).tap()
        _ = find(app, "memoryAccessAuditRow")
        snapshot("84-access-audit")
    }

    /// 從 AI 的角度看（深色）：權限模式較小時說明實際權限；409 不覆蓋。
    @MainActor
    func testAgentAccessConflictDark() {
        let app = launch(["-AIHubFixtureDark", "-AIHubFixtureScenario", "conflict"], tab: "設定")
        let group = app.descendants(matching: .any)["agentGroup-dot"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        find(app, "agentRow-dot").tap()
        find(app, "agentMemoryAccessLink", scrolling: true).tap()
        find(app, "accessPicker-lib-schoolwork").tap()
        app.buttons["讀寫"].firstMatch.tap()
        text(app, "受權限模式限制")
        snapshot("85-agent-access-dark")
        find(app, "saveMemoryAccessButton").tap()
        app.alerts.buttons["套用"].firstMatch.tap()
        text(app, "權限已在其他地方更新")
        sleep(1)
        snapshot("86-access-conflict-dark")
    }

    /// 批次移動：選取 → 看 AI 權限的改變 → 移動。
    @MainActor
    func testBatchMove() {
        let app = launch(tab: "記憶")
        app.segmentedControls.firstMatch.buttons.element(boundBy: 1).tap()
        _ = find(app, "memoryRow")
        find(app, "memoryFilterMenu").tap()
        app.buttons["選取並移動"].firstMatch.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "memoryRow")
        rows.element(boundBy: 0).tap()
        rows.element(boundBy: 1).tap()
        text(app, "移動 2 筆")
        snapshot("87-memory-select")
        find(app, "moveSelectedButton").tap()
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "開發")).firstMatch.tap()
        snapshot("88-memory-move")
        find(app, "confirmMoveButton").tap()
        text(app, "已移動 2 筆")
        snapshot("89-memory-moved")
    }

    /// 新增自訂記憶庫：預設沒有開放給任何 AI。
    @MainActor
    func testCreateLibrary() {
        let app = launch(tab: "記憶")
        find(app, "memoryFilterMenu").tap()
        app.buttons["管理記憶庫與權限"].firstMatch.tap()
        find(app, "addMemoryLibraryButton").tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Travel")
        app.alerts.buttons["新增"].firstMatch.tap()
        text(app, "已新增記憶庫")
        text(app, "Travel")
        snapshot("90-library-created")
    }

    /// 後端還沒更新：說明不支援，不顯示假的記憶庫。
    @MainActor
    func testUnsupportedBackend() {
        let app = launch(["-AIHubFixtureScenario", "noLibraries"], tab: "設定")
        find(app, "memoryLibrariesLink", scrolling: true).tap()
        text(app, "伺服器尚未支援記憶庫")
        snapshot("91-libraries-unsupported")
    }
}
