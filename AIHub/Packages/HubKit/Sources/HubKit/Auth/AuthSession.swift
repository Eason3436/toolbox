import Foundation

/// 使用者的 Supabase Auth session。只存在 Keychain（App target）與記憶體，不進 UserDefaults、不寫 log。
public struct AuthSession: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var userID: UUID
    public var email: String?

    public init(accessToken: String, refreshToken: String, expiresAt: Date, userID: UUID, email: String?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.userID = userID
        self.email = email
    }

    public func isExpiring(at now: Date, leeway: TimeInterval) -> Bool {
        expiresAt.timeIntervalSince(now) <= leeway
    }

    public var account: AccountSummary {
        AccountSummary(userID: userID, email: email)
    }
}

/// 畫面可以拿到的帳號資訊（不含 token）。
public struct AccountSummary: Sendable, Equatable, Hashable {
    public var userID: UUID
    public var email: String?

    public init(userID: UUID, email: String?) {
        self.userID = userID
        self.email = email
    }

    /// 遮住大部分的 email，設定頁用。
    public var maskedEmail: String {
        guard let email, let at = email.firstIndex(of: "@") else { return "—" }
        let name = email[..<at]
        let domain = email[email.index(after: at)...]
        let visible = name.prefix(2)
        return "\(visible)\(String(repeating: "•", count: max(1, min(6, name.count - visible.count))))@\(domain)"
    }

    /// 只顯示 user id 前 8 碼。
    public var shortUserID: String {
        String(userID.uuidString.lowercased().prefix(8))
    }
}

public enum AuthError: Error, Sendable, Equatable {
    case notConfigured
    case invalidCredentials
    case emailNotConfirmed
    /// refresh token 已失效或已使用：要重新登入。
    case refreshTokenInvalid
    case anonymousNotAllowed
    case rateLimited
    case offline
    case timedOut
    case network(code: Int)
    case server(status: Int, code: String?)
    case malformedResponse

    public var message: String {
        switch self {
        case .notConfigured: return "這個版本沒有設定後端，無法登入。"
        case .invalidCredentials: return "帳號或密碼不正確。"
        case .emailNotConfirmed: return "這個帳號的 email 還沒驗證。"
        case .refreshTokenInvalid: return "登入已失效，請重新登入。"
        case .anonymousNotAllowed: return "不接受匿名登入。"
        case .rateLimited: return "嘗試太多次，請稍後再試。"
        case .offline: return "目前離線，連上網路後再登入。"
        case .timedOut: return "連線逾時，請再試一次。"
        case .network(let code): return "連線失敗（\(code)）。"
        case .server(let status, _): return "登入服務暫時無法使用（HTTP \(status)）。"
        case .malformedResponse: return "登入服務的回應格式不符。"
        }
    }
}
