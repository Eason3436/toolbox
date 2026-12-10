import Foundation
import Observation
import Security

/// 使用者自己申請的金鑰（CWA 授權碼、環境部 api_key）。只存在 iPhone 的鑰匙圈，
/// 不進 repo、不進 IPA（Release 是公開的）。
@MainActor
@Observable
final class Keys {
    static let shared = Keys()

    enum Kind: String, CaseIterable, Identifiable {
        case cwa = "cwa-authorization"
        case moenv = "moenv-api-key"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .cwa: "CWA 授權碼"
            case .moenv: "環境部 API Key"
            }
        }

        var help: String {
            switch self {
            case .cwa: "中央氣象署開放資料平臺 → 會員 → 取得授權碼。沒有也能用：主要資料走公開檔案，授權碼只在公開檔案連不上時備用。"
            case .moenv: "環境部環境資料開放平臺 → 會員 → API Key。空氣品質（AQI）一定要。"
            }
        }

        var signupURL: URL {
            switch self {
            case .cwa: URL(string: "https://opendata.cwa.gov.tw/user/authkey")!
            case .moenv: URL(string: "https://data.moenv.gov.tw/")!
            }
        }
    }

    private(set) var values: [Kind: String] = [:]

    private init() {
        for k in Kind.allCases { values[k] = Keychain.read(k.rawValue) }
    }

    func value(_ k: Kind) -> String? {
        values[k].flatMap { $0.isEmpty ? nil : $0 }
    }

    func set(_ k: Kind, _ value: String?) {
        let v = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let v, !v.isEmpty {
            Keychain.write(k.rawValue, v)
            values[k] = v
        } else {
            Keychain.delete(k.rawValue)
            values[k] = nil
        }
    }

    /// 給背景工作用的快照（actor 之間傳值）。
    var snapshot: KeySnapshot { KeySnapshot(cwa: value(.cwa), moenv: value(.moenv)) }
}

struct KeySnapshot: Sendable, Equatable {
    var cwa: String?
    var moenv: String?
}

enum Keychain {
    private static let service = "com.void.atmos.keys"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ account: String, _ value: String) {
        let data = Data(value.utf8)
        let status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account)
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
