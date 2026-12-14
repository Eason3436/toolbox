import XCTest

/// Toolbox 共用 UI 測試工具（.github/ios-test/README.md）。
///
/// 各 App 的 UI 測試 target 在 project.yml 加 `- path: ../.github/ios-test/swift` 就能用：
/// - `ToolboxUITestKit.save(screenshot, name:)`：截圖存 PNG，同時存「元素樹」`<name>.tree.json`
///   （每個元素的類型、識別碼、文字、位置、大小、焦點），視覺回歸用它比對元件位置與尺寸、檢查重疊與安全區域。
/// - `ToolboxUITestKit.mark("…")`：在 log 留一個時間標記，錄影的關鍵畫面會在這個時間點多取一張。
/// - `ToolboxUITestKit.saveFailure(name:)`：測試失敗時存當下畫面＋元素樹，AI 分析失敗原因用。
///
/// 輸出資料夾來自環境變數 SCREENSHOT_DIR（CI 用 TEST_RUNNER_SCREENSHOT_DIR 傳進來）；沒設就什麼都不寫。
enum ToolboxUITestKit {
    /// 元素樹最多存幾個節點，避免超大的清單把 JSON 撐爆。
    static let maxNodes = 4000

    static var outputDirectory: URL? {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty else { return nil }
        return URL(fileURLWithPath: dir)
    }

    @MainActor
    static func save(_ screenshot: XCUIScreenshot, name: String, app: XCUIApplication = XCUIApplication()) {
        guard let dir = outputDirectory else { return }
        write(screenshot.pngRepresentation, to: dir.appendingPathComponent("\(name).png"))
        if let tree = elementTree(of: app) {
            write(tree, to: dir.appendingPathComponent("\(name).tree.json"))
        }
        writeProbeOnce(in: dir, app: app)
    }

    /// 截目前畫面並存檔（含元素樹），回傳截圖給呼叫端加 XCTAttachment。
    @MainActor
    @discardableResult
    static func capture(_ name: String, app: XCUIApplication = XCUIApplication()) -> XCUIScreenshot {
        let shot = XCUIScreen.main.screenshot()
        save(shot, name: name, app: app)
        return shot
    }

    @MainActor
    static func saveFailure(testName: String, app: XCUIApplication = XCUIApplication()) {
        let shot = XCUIScreen.main.screenshot()
        save(shot, name: "zz-failed-\(testName)", app: app)
    }

    /// 錄影時間標記：xcodebuild log 會出現 TOOLBOX-MARK，框架用它切影片章節。
    static func mark(_ label: String) {
        print("TOOLBOX-MARK: \(label)")
    }

    // MARK: - 元素樹

    /// 沒有慣性的捲動：慢速拖曳＋停住再放開，同樣的距離每次停在同一個位置。
    /// swipeUp()／swipeDown() 有慣性，停的位置每次不同，截圖前的捲動請用這個，視覺比對才穩定。
    /// dy < 0 往上拖（內容往下捲）。
    @MainActor
    static func scroll(_ app: XCUIApplication, dy: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy < 0 ? 0.78 : 0.25))
        let end = start.withOffset(CGVector(dx: 0, dy: dy))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    /// 用 scroll(_:dy:) 一段一段往下捲，直到元素可以點（最多 maxSteps 段）。
    @MainActor
    @discardableResult
    static func scroll(_ app: XCUIApplication, until element: XCUIElement, step: CGFloat = -360,
                       maxSteps: Int = 10) -> Bool {
        var steps = 0
        while !(element.exists && element.isHittable) && steps < maxSteps {
            scroll(app, dy: step)
            steps += 1
        }
        return element.exists && element.isHittable
    }

    @MainActor
    static func elementTree(of app: XCUIApplication) -> Data? {
        guard app.state == .runningForeground, let root = try? app.snapshot() else { return nil }
        var count = 0
        let node = encode(root, count: &count)
        return try? JSONSerialization.data(withJSONObject: node, options: [.sortedKeys])
    }

    @MainActor
    private static func encode(_ element: XCUIElementSnapshot, count: inout Int) -> [String: Any] {
        count += 1
        let f = element.frame
        var node: [String: Any] = [
            "t": typeName(element.elementType),
            "frame": [f.origin.x, f.origin.y, f.size.width, f.size.height].map { ($0 * 10).rounded() / 10 },
        ]
        if !element.identifier.isEmpty { node["id"] = element.identifier }
        if !element.label.isEmpty { node["label"] = String(element.label.prefix(300)) }
        if let value = element.value as? String, !value.isEmpty { node["value"] = String(value.prefix(300)) }
        if !element.isEnabled { node["enabled"] = false }
        if element.isSelected { node["selected"] = true }
        if element.hasFocus { node["focus"] = true }
        var children: [[String: Any]] = []
        for child in element.children where count < maxNodes {
            children.append(encode(child, count: &count))
        }
        if !children.isEmpty { node["c"] = children }
        return node
    }

    static func typeName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .application: "application"
        case .window: "window"
        case .button: "button"
        case .staticText: "staticText"
        case .textField: "textField"
        case .secureTextField: "secureTextField"
        case .textView: "textView"
        case .searchField: "searchField"
        case .image: "image"
        case .icon: "icon"
        case .cell: "cell"
        case .table: "table"
        case .collectionView: "collectionView"
        case .scrollView: "scrollView"
        case .navigationBar: "navigationBar"
        case .tabBar: "tabBar"
        case .toolbar: "toolbar"
        case .statusBar: "statusBar"
        case .keyboard: "keyboard"
        case .key: "key"
        case .switch: "switch"
        case .slider: "slider"
        case .stepper: "stepper"
        case .segmentedControl: "segmentedControl"
        case .picker: "picker"
        case .pickerWheel: "pickerWheel"
        case .alert: "alert"
        case .sheet: "sheet"
        case .link: "link"
        case .menu: "menu"
        case .menuItem: "menuItem"
        case .menuButton: "menuButton"
        case .popover: "popover"
        case .progressIndicator: "progressIndicator"
        case .activityIndicator: "activityIndicator"
        case .pageIndicator: "pageIndicator"
        case .map: "map"
        case .webView: "webView"
        case .group: "group"
        case .other: "other"
        default: "type\(type.rawValue)"
        }
    }

    // MARK: - 環境探測（確認模擬器真的是 zh-Hant-TW／Asia/Taipei）

    nonisolated(unsafe) private static var probed = false

    @MainActor
    private static func writeProbeOnce(in dir: URL, app: XCUIApplication) {
        guard !probed else { return }
        probed = true
        let env = ProcessInfo.processInfo.environment
        let window = app.windows.firstMatch
        let frame = window.exists ? window.frame : .zero
        let probe: [String: Any] = [
            "locale": Locale.current.identifier,
            "preferredLanguages": Locale.preferredLanguages,
            "region": Locale.current.region?.identifier ?? "",
            "timeZone": TimeZone.current.identifier,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "deviceName": env["SIMULATOR_DEVICE_NAME"] ?? "",
            "modelIdentifier": env["SIMULATOR_MODEL_IDENTIFIER"] ?? "",
            "runtimeVersion": env["SIMULATOR_RUNTIME_VERSION"] ?? "",
            "screenScale": XCUIScreen.main.screenshot().image.scale,
            "windowPoints": [frame.width, frame.height],
            "variant": env["TOOLBOX_VARIANT"] ?? "",
            "sampleDate": Date(timeIntervalSince1970: 1_797_000_000).formatted(date: .abbreviated, time: .shortened),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: probe, options: [.prettyPrinted, .sortedKeys]) {
            write(data, to: dir.appendingPathComponent("env-probe.json"))
        }
    }

    private static func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }
}
