import Foundation

/// 後端設定：App 裡輸入的（Keychain），或 build configuration（Config/App.xcconfig＋CI 寫入的 Secrets.xcconfig → Info.plist）。
/// repo 是公開的：專案網址、publishable key 不寫在原始碼裡。
public struct HubConfiguration: Sendable, Equatable {
    /// Supabase 專案網址（只接受 https）。
    public var projectURL: URL?
    /// Supabase publishable key（`apikey` header）。不是管理憑證；絕不能放 secret／service_role key。
    public var publishableKey: String?
    /// 原生管理 API 的 Edge Function 名稱。沒指定時是已部署的 `ai-hub-ios`；編譯設定可以換成別的（例如測試環境）。
    public var nativeFunctionName: String

    /// 原生管理 API（2026-12-13 部署）：唯讀的 overview／workspace。
    public static let nativeFunctionDefault = "ai-hub-ios"
    /// 已部署的 V1 只接受本機網頁 Origin；原生 App 不呼叫它，也不偽造 Origin。
    public static let webOnlyFunctionName = "ai-hub-control-center"

    public init(projectURL: URL?, publishableKey: String?, nativeFunctionName: String? = nil) {
        self.projectURL = projectURL
        self.publishableKey = publishableKey
        self.nativeFunctionName = Self.clean(nativeFunctionName) ?? Self.nativeFunctionDefault
    }

    /// 從 Info.plist 的值建立。host 只寫主機名稱（xcconfig 會把 `//` 當註解），一律用 https。
    public init(host: String?, publishableKey: String?, nativeFunctionName: String? = nil) {
        let cleanedHost = Self.clean(host)?
            .replacingOccurrences(of: "https://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let cleanedHost, !cleanedHost.contains("/"), !cleanedHost.contains(" "),
           let url = URL(string: "https://\(cleanedHost)"), url.host != nil {
            projectURL = url
        } else {
            projectURL = nil
        }
        self.publishableKey = Self.clean(publishableKey)
        self.nativeFunctionName = Self.clean(nativeFunctionName) ?? Self.nativeFunctionDefault
    }

    /// 未展開的 build setting（例如 `$(AIHUB_SUPABASE_HOST)`）或空字串都當成沒設定。
    static func clean(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, !trimmed.hasPrefix("$(")
        else { return nil }
        return trimmed
    }

    /// 可以登入（Auth 需要網址與 publishable key）。
    public var isAuthConfigured: Bool {
        projectURL != nil && publishableKey != nil && !looksLikeSecretKey
    }

    /// 誤把 secret／service_role key 放進 App 時拒用。
    public var looksLikeSecretKey: Bool {
        guard let key = publishableKey else { return false }
        let lowered = key.lowercased()
        if lowered.hasPrefix("sb_secret_") || lowered.contains("service_role") { return true }
        // 舊式 JWT key：只接受 role 是 anon 的，service_role 或看不懂的都拒用。
        if let role = Self.legacyJWTRole(key) { return role != "anon" }
        return false
    }

    /// 舊式 Supabase key 是 JWT（header.payload.signature）。回傳 payload 的 role；不是 JWT 時回傳 nil。
    static func legacyJWTRole(_ key: String) -> String? {
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, key.hasPrefix("eyJ") else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "" }
        return object["role"] as? String ?? ""
    }

    public enum APIStatus: Sendable, Equatable {
        case notConfigured
        /// 指到只允許本機網頁的 V1，原生請求一定 403。
        case webOnlyEndpoint
        case ready(URL)
    }

    public var apiStatus: APIStatus {
        guard isAuthConfigured, let projectURL else { return .notConfigured }
        let name = nativeFunctionName
        guard name != Self.webOnlyFunctionName else { return .webOnlyEndpoint }
        guard name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return .notConfigured }
        return .ready(projectURL.appendingPathComponent("functions/v1/\(name)"))
    }

    var authBaseURL: URL? {
        projectURL?.appendingPathComponent("auth/v1")
    }
}
