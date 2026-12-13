import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Supabase Auth 的最小介面：登入既有帳號、刷新、登出。不提供註冊、重設密碼或新的 OAuth provider。
public protocol AuthAPI: Sendable {
    func signIn(email: String, password: String) async throws(AuthError) -> AuthSession
    func refresh(refreshToken: String) async throws(AuthError) -> AuthSession
    /// 撤銷這一個 session（scope=local）。失敗不影響本機登出。
    func signOut(accessToken: String) async
}

/// 直接打 Supabase Auth（GoTrue）REST：`/auth/v1/token`、`/auth/v1/logout`。
/// 不用 supabase-swift：少一個第三方套件，也不會混用 SDK 不同版本的 Auth 方法。
public struct GoTrueAuthClient: AuthAPI {
    let configuration: HubConfiguration
    let transport: any HTTPTransport
    let now: @Sendable () -> Date

    public init(configuration: HubConfiguration, transport: any HTTPTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.configuration = configuration
        self.transport = transport
        self.now = now
    }

    public func signIn(email: String, password: String) async throws(AuthError) -> AuthSession {
        let body = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password]
        return try await tokenRequest(grantType: "password", body: body, isRefresh: false)
    }

    public func refresh(refreshToken: String) async throws(AuthError) -> AuthSession {
        try await tokenRequest(grantType: "refresh_token", body: ["refresh_token": refreshToken], isRefresh: true)
    }

    public func signOut(accessToken: String) async {
        guard let base = configuration.authBaseURL, let key = configuration.publishableKey,
              var components = URLComponents(url: base.appendingPathComponent("logout"), resolvingAgainstBaseURL: false)
        else { return }
        components.queryItems = [URLQueryItem(name: "scope", value: "local")]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await transport.send(request)
    }

    private func tokenRequest(grantType: String, body: [String: String], isRefresh: Bool) async throws(AuthError) -> AuthSession {
        guard configuration.isAuthConfigured, let base = configuration.authBaseURL, let key = configuration.publishableKey,
              var components = URLComponents(url: base.appendingPathComponent("token"), resolvingAgainstBaseURL: false)
        else { throw .notConfigured }
        components.queryItems = [URLQueryItem(name: "grant_type", value: grantType)]
        guard let url = components.url else { throw .notConfigured }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw .malformedResponse
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError {
            switch NetworkErrorMapper.map(error) {
            case .offline: throw .offline
            case .timedOut: throw .timedOut
            default: throw .network(code: error.code.rawValue)
            }
        } catch {
            throw .network(code: -1)
        }

        switch response.statusCode {
        case 200:
            return try decodeSession(data)
        case 400, 401, 403, 422:
            let code = Self.errorCode(in: data)
            if code == "email_not_confirmed" { throw .emailNotConfirmed }
            throw isRefresh ? .refreshTokenInvalid : .invalidCredentials
        case 429:
            throw .rateLimited
        default:
            throw .server(status: response.statusCode, code: Self.errorCode(in: data))
        }
    }

    private struct TokenResponse: Decodable {
        var access_token: String
        var refresh_token: String
        var expires_in: Double?
        var expires_at: Double?
        var user: User

        struct User: Decodable {
            var id: UUID
            var email: String?
            var is_anonymous: Bool?
        }
    }

    private func decodeSession(_ data: Data) throws(AuthError) -> AuthSession {
        let token: TokenResponse
        do {
            token = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            throw .malformedResponse
        }
        if token.user.is_anonymous == true { throw .anonymousNotAllowed }
        let expiresAt: Date
        if let absolute = token.expires_at {
            expiresAt = Date(timeIntervalSince1970: absolute)
        } else if let relative = token.expires_in {
            expiresAt = now().addingTimeInterval(relative)
        } else {
            expiresAt = now().addingTimeInterval(3600)
        }
        return AuthSession(
            accessToken: token.access_token,
            refreshToken: token.refresh_token,
            expiresAt: expiresAt,
            userID: token.user.id,
            email: token.user.email
        )
    }

    /// GoTrue 新舊兩種錯誤格式：`{"error_code": …}` 或 `{"error": …}`。
    static func errorCode(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (object["error_code"] as? String) ?? (object["error"] as? String)
    }
}
