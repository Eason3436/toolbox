// swift-tools-version: 6.0
// AI Hub 的純邏輯：資料模型、管理 API client、Supabase Auth（GoTrue REST）、版本差異。
// 不 import UIKit／SwiftUI／Security，所以可以在 Linux 直接 `swift test`。
// Keychain 存放在 App target（Core/Auth/KeychainSessionStorage.swift）。

import PackageDescription

let package = Package(
    name: "HubKit",
    platforms: [.iOS("26.0"), .macOS(.v15)],
    products: [
        .library(name: "HubKit", targets: ["HubKit"]),
    ],
    targets: [
        .target(
            name: "HubKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "HubKitTests",
            dependencies: ["HubKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
