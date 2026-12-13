import Foundation

/// session 的持久化（正式版是 Keychain；測試用記憶體）。
public protocol SessionStorage: Sendable {
    func load() throws -> AuthSession?
    func save(_ session: AuthSession) throws
    func clear() throws
}

/// API client 取得有效 access token 的介面。
public protocol AccessTokenProvider: Sendable {
    /// 回傳還沒過期的 access token；快過期時先刷新。
    func validAccessToken() async throws(HubAPIError) -> String
    /// 伺服器回 401 時呼叫：如果別人已經刷新過就直接用新的，否則刷新一次。
    func refreshAfterUnauthorized(rejectedToken: String) async throws(HubAPIError) -> String
}

/// 管理登入、還原、刷新、登出。actor 保證同時多個請求只會刷新一次。
public actor SessionManager: AccessTokenProvider {
    private let auth: any AuthAPI
    private let storage: any SessionStorage
    private let now: @Sendable () -> Date
    /// 剩不到這麼多秒就先刷新。
    private let leeway: TimeInterval

    private var session: AuthSession?
    private var refreshTask: Task<AuthSession, any Error>?
    /// 每次登出加一：登出前發出的刷新完成後不能把 session 復活。
    private var generation = 0

    public init(auth: any AuthAPI, storage: any SessionStorage, leeway: TimeInterval = 60, now: @escaping @Sendable () -> Date = { Date() }) {
        self.auth = auth
        self.storage = storage
        self.leeway = leeway
        self.now = now
    }

    public var currentAccount: AccountSummary? { session?.account }

    public enum RestoreResult: Sendable, Equatable {
        case signedOut
        case restored(AccountSummary)
        /// refresh token 已失效，已清除。
        case expired
    }

    /// App 啟動時從 storage 還原。網路暫時不通時保留 session（之後請求會再刷新）。
    public func restore() async -> RestoreResult {
        let stored: AuthSession?
        do {
            stored = try storage.load()
        } catch {
            try? storage.clear()
            return .signedOut
        }
        guard let stored else { return .signedOut }
        session = stored
        guard stored.isExpiring(at: now(), leeway: leeway) else { return .restored(stored.account) }
        do {
            let refreshed = try await refreshed()
            return .restored(refreshed.account)
        } catch .sessionExpired {
            return .expired
        } catch {
            // 離線或伺服器暫時故障：保留 session，畫面會在請求時再處理。
            return .restored(stored.account)
        }
    }

    public func signIn(email: String, password: String) async throws(AuthError) -> AccountSummary {
        let newSession = try await auth.signIn(email: email, password: password)
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        session = newSession
        do {
            try storage.save(newSession)
        } catch {
            // 存不進 Keychain 時仍可在這次開啟期間使用，但下次要重新登入。
        }
        return newSession.account
    }

    /// 清除本機 session，並盡量撤銷伺服器上的這個 session。
    public func signOut() async {
        let previous = session
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        session = nil
        try? storage.clear()
        if let previous {
            await auth.signOut(accessToken: previous.accessToken)
        }
    }

    public func validAccessToken() async throws(HubAPIError) -> String {
        guard let current = session else { throw .notSignedIn }
        if !current.isExpiring(at: now(), leeway: leeway) {
            return current.accessToken
        }
        return try await refreshed().accessToken
    }

    public func refreshAfterUnauthorized(rejectedToken: String) async throws(HubAPIError) -> String {
        guard let current = session else { throw .notSignedIn }
        if current.accessToken != rejectedToken {
            return current.accessToken
        }
        return try await refreshed().accessToken
    }

    /// 合併同時發生的刷新。
    private func refreshed() async throws(HubAPIError) -> AuthSession {
        let task: Task<AuthSession, any Error>
        if let existing = refreshTask {
            task = existing
        } else {
            guard let current = session else { throw .notSignedIn }
            let auth = self.auth
            let token = current.refreshToken
            task = Task { try await auth.refresh(refreshToken: token) }
            refreshTask = task
        }
        let startedGeneration = generation
        do {
            let newSession = try await task.value
            if refreshTask == task { refreshTask = nil }
            guard generation == startedGeneration else { throw HubAPIError.notSignedIn }
            if session?.refreshToken != newSession.refreshToken || session?.accessToken != newSession.accessToken {
                session = newSession
                try? storage.save(newSession)
            }
            return newSession
        } catch let error as AuthError {
            if refreshTask == task { refreshTask = nil }
            switch error {
            case .refreshTokenInvalid, .anonymousNotAllowed, .invalidCredentials:
                if generation == startedGeneration {
                    session = nil
                    try? storage.clear()
                }
                throw .sessionExpired
            case .offline: throw .offline
            case .timedOut: throw .timedOut
            case .rateLimited: throw .rateLimited
            case .network(let code): throw .network(code: code)
            case .server(let status, _): throw .server(status: status)
            case .notConfigured: throw .notConfigured
            case .emailNotConfirmed, .malformedResponse: throw .sessionExpired
            }
        } catch let error as HubAPIError {
            if refreshTask == task { refreshTask = nil }
            throw error
        } catch {
            if refreshTask == task { refreshTask = nil }
            if error is CancellationError { throw .cancelled }
            throw .network(code: -1)
        }
    }
}

/// 只存在記憶體的 storage（測試、或 Keychain 無法使用時）。
public final class InMemorySessionStorage: SessionStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AuthSession?

    public init(_ session: AuthSession? = nil) {
        stored = session
    }

    public func load() throws -> AuthSession? {
        lock.withLock { stored }
    }

    public func save(_ session: AuthSession) throws {
        lock.withLock { stored = session }
    }

    public func clear() throws {
        lock.withLock { stored = nil }
    }
}
