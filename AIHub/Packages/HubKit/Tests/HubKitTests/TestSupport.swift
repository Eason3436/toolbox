import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw NSError(domain: "Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing fixture \(name)"])
        }
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try HubDate.makeDecoder().decode(T.self, from: data(name))
    }
}

/// 記錄請求、依序回傳預先排好的回應的假 transport。
final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    enum Step {
        case response(status: Int, body: Data, headers: [String: String] = [:])
        case error(URLError)
    }

    private let lock = NSLock()
    private var steps: [Step]
    private(set) var requests: [URLRequest] = []

    init(_ steps: [Step]) {
        self.steps = steps
    }

    var requestCount: Int { lock.withLock { requests.count } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let step: Step = lock.withLock {
            requests.append(request)
            return steps.isEmpty ? .response(status: 599, body: Data()) : steps.removeFirst()
        }
        switch step {
        case .response(let status, let body, let headers):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            return (body, response)
        case .error(let error):
            throw error
        }
    }
}

/// 固定 token、可以計算刷新次數的 token provider。
actor FakeTokens: AccessTokenProvider {
    var token: String
    var refreshCount = 0
    var refreshError: HubAPIError?

    init(token: String = "token-1", refreshError: HubAPIError? = nil) {
        self.token = token
        self.refreshError = refreshError
    }

    func validAccessToken() async throws(HubAPIError) -> String { token }

    func refreshAfterUnauthorized(rejectedToken: String) async throws(HubAPIError) -> String {
        if let refreshError { throw refreshError }
        refreshCount += 1
        token = "token-\(refreshCount + 1)"
        return token
    }
}

/// 假的 Auth：可以控制刷新結果並計算呼叫次數。
final class FakeAuth: AuthAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var _refreshCount = 0
    private var _signOutCount = 0
    var refreshResult: Result<AuthSession, AuthError>
    var refreshDelay: Duration = .zero
    var signInResult: Result<AuthSession, AuthError>

    init(refreshResult: Result<AuthSession, AuthError>, signInResult: Result<AuthSession, AuthError>? = nil) {
        self.refreshResult = refreshResult
        self.signInResult = signInResult ?? refreshResult
    }

    var refreshCount: Int { lock.withLock { _refreshCount } }
    var signOutCount: Int { lock.withLock { _signOutCount } }

    func signIn(email: String, password: String) async throws(AuthError) -> AuthSession {
        try signInResult.get()
    }

    func refresh(refreshToken: String) async throws(AuthError) -> AuthSession {
        lock.withLock { _refreshCount += 1 }
        if refreshDelay > .zero {
            try? await Task.sleep(for: refreshDelay)
        }
        return try refreshResult.get()
    }

    func signOut(accessToken: String) async {
        lock.withLock { _signOutCount += 1 }
    }
}

extension AuthSession {
    static func fixture(access: String = "access-1", refresh: String = "refresh-1", expiresAt: Date) -> AuthSession {
        AuthSession(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: expiresAt,
            userID: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            email: "someone@example.com"
        )
    }
}

let readyConfiguration = HubConfiguration(
    host: "example-project.supabase.co",
    publishableKey: "sb_publishable_test",
    nativeFunctionName: "ai-hub-ios"
)

func jsonObject(_ data: Data?) -> [String: Any]? {
    guard let data else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
}
