import Foundation
import Security
import HubKit

/// 把 session 存在 Keychain（不放 UserDefaults）。
/// - 只在這台裝置、解鎖後可讀（WhenUnlockedThisDeviceOnly）；MVP 沒有背景工作，不需要更寬的權限。
/// - 不跨裝置同步（kSecAttrSynchronizable = false）。
/// - service 用 App 自己的名稱：裝在 LiveContainer 裡也不會跟其他 App 撞到同一筆。
struct KeychainSessionStorage: SessionStorage {
    let service: String
    let account: String

    init(service: String = "com.eason3436.aihub.session", account: String = "supabase-auth") {
        self.service = service
        self.account = account
    }

    enum KeychainError: Error, Equatable {
        case unexpectedStatus(OSStatus)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }

    func load() throws -> AuthSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            do {
                return try JSONDecoder().decode(AuthSession.self, from: data)
            } catch {
                // 格式壞掉就清掉，回到登入頁。
                try? clear()
                return nil
            }
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    func save(_ session: AuthSession) throws {
        let data = try JSONEncoder().encode(session)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var query = baseQuery
            query.merge(attributes) { _, new in new }
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
