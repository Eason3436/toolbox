// swift-tools-version: 6.0
// Atmos 的純邏輯：資料解析、格點、短時降雨引擎。
// 不 import UIKit／SwiftUI／CoreLocation，Linux 上就能 `swift test`。

import PackageDescription

let package = Package(
    name: "AtmosCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "AtmosCore", targets: ["AtmosCore"]),
    ],
    targets: [
        .target(name: "AtmosCore", resources: [.copy("Resources/towns.json")]),
        .testTarget(name: "AtmosCoreTests", dependencies: ["AtmosCore"], resources: [.copy("Fixtures")]),
    ]
)
