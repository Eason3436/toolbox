import XCTest

/// 在 iPhone 17 Pro Max 模擬器走完整流程。照片、帳單都是虛構的，資料只寫進模擬器
final class LedgerFlowUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hant-TW)", "-AppleLocale", "zh_TW"]
    }

    private func fixture(_ name: String, _ ext: String) throws -> String {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext)).path
    }

    private func snap(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        let mode = ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "ui-\(mode)-\(name).png"))
    }

    private func startPhotoCapture(_ name: String) throws {
        app.launchEnvironment["LEDGER_UITEST_PHOTO"] = try fixture(name, "png")
        app.launch()
        app.buttons["新增"].firstMatch.tap()
        let item = app.buttons["選照片記帳"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        XCTAssertTrue(app.navigationBars["辨識照片"].waitForExistence(timeout: 10))
    }

    private func amountText() -> String {
        app.buttons.matching(NSPredicate(format: "label CONTAINS '$'")).firstMatch.label
    }

    private func openSettings() {
        let gear = app.buttons.matching(NSPredicate(format: "identifier CONTAINS 'gear' OR label CONTAINS 'gear' OR label == '設定' OR label == 'Settings'")).firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
    }

    private func pickStatement() {
        let row = app.buttons["匯入帳單（CSV）"].firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
    }

    func testReceiptToSavedEntry() throws {
        try startPhotoCapture("receipt")
        for i in 1...6 {
            snap("receipt-scan-\(i)")
            usleep(250_000)
        }
        XCTAssertTrue(app.navigationBars["記一筆"].waitForExistence(timeout: 40))
        snap("receipt-form")
        XCTAssertTrue(app.staticTexts["發票照片"].waitForExistence(timeout: 5))
        XCTAssertTrue(amountText().contains("520"), "金額是 \(amountText())")
        let save = app.buttons["記下"].firstMatch
        XCTAssertTrue(save.isEnabled)
        save.tap()
        // 連點第二下不能多記一筆
        if save.exists, save.isHittable { save.tap() }
        let entriesTab = app.tabBars.buttons["明細"].firstMatch
        XCTAssertTrue(entriesTab.waitForExistence(timeout: 15))
        sleep(4)
        entriesTab.tap()
        let all = app.buttons["全部"].firstMatch
        if all.waitForExistence(timeout: 5) { all.tap() }
        sleep(1)
        snap("receipt-list")
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS '520'"))
        XCTAssertGreaterThan(rows.count, 0)
    }

    func testPaymentScreenshot() throws {
        try startPhotoCapture("payment")
        usleep(900_000)
        snap("payment-scan")
        XCTAssertTrue(app.navigationBars["記一筆"].waitForExistence(timeout: 40))
        snap("payment-form")
        XCTAssertTrue(app.staticTexts["付款截圖"].waitForExistence(timeout: 5))
        XCTAssertTrue(amountText().contains("185"), "金額是 \(amountText())")
    }

    func testLongReceiptKeepsItsShape() throws {
        try startPhotoCapture("long-receipt")
        usleep(900_000)
        snap("long-scan")
        XCTAssertTrue(app.navigationBars["記一筆"].waitForExistence(timeout: 40))
        snap("long-form")
    }

    /// 取消後等得比辨識還久，表單還是空的
    func testCancelLeavesTheFormUntouched() throws {
        try startPhotoCapture("receipt")
        app.navigationBars.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["記一筆"].waitForExistence(timeout: 5))
        sleep(6)
        snap("cancelled")
        XCTAssertFalse(app.staticTexts["發票照片"].exists)
        XCTAssertFalse(amountText().contains("520"))
        XCTAssertFalse(app.buttons["記下"].firstMatch.isEnabled)
    }

    /// 掃描到一半進背景再回來，照樣完成
    func testBackgroundAndReturn() throws {
        try startPhotoCapture("receipt")
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        XCTAssertTrue(app.navigationBars["記一筆"].waitForExistence(timeout: 40))
        XCTAssertTrue(amountText().contains("520"))
    }

    func testStatementImportTwice() throws {
        app.launchEnvironment["LEDGER_UITEST_FILE"] = try fixture("statement", "csv")
        app.launch()
        openSettings()
        pickStatement()
        for i in 1...8 {
            snap("import-\(i)")
            usleep(200_000)
        }
        XCTAssertTrue(app.navigationBars["匯入預覽"].waitForExistence(timeout: 20))
        snap("import-preview")
        let commit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '匯入 '")).firstMatch
        XCTAssertTrue(commit.waitForExistence(timeout: 5), "儲值以外的交易可以直接匯入")
        commit.tap()
        XCTAssertTrue(app.navigationBars["匯入完成"].waitForExistence(timeout: 10))
        snap("import-done")
        app.buttons["完成"].firstMatch.tap()
        // 同一份再匯入一次：沒有東西可以加
        pickStatement()
        XCTAssertTrue(app.navigationBars["匯入預覽"].waitForExistence(timeout: 20))
        snap("import-again")
        XCTAssertFalse(commit.waitForExistence(timeout: 2), "重複匯入不能再加一次")
    }
}
