// swift-tools-version: 6.0
// Toolbox 足跡修復器的純邏輯：GPX／Google 時間軸解析、OSM 路網（PBF／XML）、
// HMM 地圖匹配、依道路速度分配時間、手動修正。
// 不 import UIKit／SwiftUI／MapKit，Linux 上就能 `swift test`。

import PackageDescription

let package = Package(
    name: "FootprintCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "FootprintCore", targets: ["FootprintCore"]),
    ],
    targets: [
        .target(name: "FootprintCore"),
        // 開發驗證用：在電腦上拿真實路網跑修復（App 不用）。
        .executableTarget(name: "footprint-cli", dependencies: ["FootprintCore"]),
        .testTarget(name: "FootprintCoreTests", dependencies: ["FootprintCore"], resources: [.copy("Fixtures")]),
    ]
)
