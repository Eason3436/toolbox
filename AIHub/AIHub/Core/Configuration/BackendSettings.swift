import Foundation
import Observation
import HubKit

/// 存使用者在 App 裡輸入的後端設定。
protocol BackendSettingsStorage: Sendable {
    func load() -> BackendInput?
    func save(_ input: BackendInput) throws
    func clear()
}

/// 存在 Keychain（跟登入 session 分開一筆）。publishable key 不是管理憑證，但一樣不放 UserDefaults。
struct KeychainBackendStorage: BackendSettingsStorage {
    let item = KeychainItem(service: "com.eason3436.aihub.backend", account: "supabase-project")

    func load() -> BackendInput? {
        guard let data = try? item.read() else { return nil }
        return try? JSONDecoder().decode(BackendInput.self, from: data)
    }

    func save(_ input: BackendInput) throws {
        try item.write(JSONEncoder().encode(input))
    }

    func clear() {
        try? item.delete()
    }
}

/// 只在記憶體（UI 測試、預覽用）。
final class InMemoryBackendStorage: BackendSettingsStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var value: BackendInput?

    init(_ value: BackendInput? = nil) {
        self.value = value
    }

    func load() -> BackendInput? { lock.withLock { value } }
    func save(_ input: BackendInput) throws { lock.withLock { value = input } }
    func clear() { lock.withLock { value = nil } }
}

/// 目前使用的後端設定：App 裡輸入的優先，沒有就用編譯時的設定（CI 的 Secrets）。
/// 原生管理 API 的名稱只來自編譯設定：部署並通過安全測試前是空的，使用者不能在 App 裡打開它。
@MainActor
@Observable
final class BackendSettings {
    enum Source: Equatable {
        case app
        case build
        case none
    }

    private(set) var stored: BackendInput?
    let bundled: HubConfiguration
    @ObservationIgnored private let storage: any BackendSettingsStorage

    init(bundled: HubConfiguration, storage: any BackendSettingsStorage) {
        self.bundled = bundled
        self.storage = storage
        stored = storage.load()
    }

    var configuration: HubConfiguration {
        guard let stored else { return bundled }
        return stored.configuration(nativeFunctionName: bundled.nativeFunctionName)
    }

    var source: Source {
        if stored != nil { return .app }
        return bundled.isAuthConfigured ? .build : .none
    }

    func save(_ input: BackendInput) throws {
        try storage.save(input)
        stored = input
    }

    /// 清除 App 裡輸入的設定（回到編譯設定或未設定）。
    func clear() {
        storage.clear()
        stored = nil
    }
}
