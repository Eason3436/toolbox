import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class SessionManagerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    func testRestoreValidSessionWithoutRefresh() async {
        let storage = InMemorySessionStorage(.fixture(expiresAt: now.addingTimeInterval(3600)))
        let auth = FakeAuth(refreshResult: .failure(.offline))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        let result = await manager.restore()
        guard case .restored(let account) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(account.email, "someone@example.com")
        XCTAssertEqual(auth.refreshCount, 0)
        let token = try? await manager.validAccessToken()
        XCTAssertEqual(token, "access-1")
    }

    func testRestoreExpiredSessionRefreshes() async throws {
        let storage = InMemorySessionStorage(.fixture(expiresAt: now.addingTimeInterval(-10)))
        let auth = FakeAuth(refreshResult: .success(.fixture(access: "access-2", refresh: "refresh-2", expiresAt: now.addingTimeInterval(3600))))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        _ = await manager.restore()
        XCTAssertEqual(auth.refreshCount, 1)
        XCTAssertEqual(try storage.load()?.accessToken, "access-2", "新的 session 要存回 storage")
    }

    func testRestoreWithInvalidRefreshTokenClears() async throws {
        let storage = InMemorySessionStorage(.fixture(expiresAt: now.addingTimeInterval(-10)))
        let auth = FakeAuth(refreshResult: .failure(.refreshTokenInvalid))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        let result = await manager.restore()
        XCTAssertEqual(result, .expired)
        XCTAssertNil(try storage.load())
        do {
            _ = try await manager.validAccessToken()
            XCTFail("應該要求登入")
        } catch {
            XCTAssertEqual(error, .notSignedIn)
        }
    }

    func testRestoreOfflineKeepsSession() async throws {
        let storage = InMemorySessionStorage(.fixture(expiresAt: now.addingTimeInterval(-10)))
        let auth = FakeAuth(refreshResult: .failure(.offline))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        let result = await manager.restore()
        guard case .restored = result else { return XCTFail("離線時保留 session：\(result)") }
        XCTAssertNotNil(try storage.load())
    }

    func testConcurrentRefreshIsCoalesced() async throws {
        let clock = TestClock(now)
        let storage = InMemorySessionStorage(.fixture(access: "access-1", expiresAt: now.addingTimeInterval(3600)))
        let auth = FakeAuth(refreshResult: .success(.fixture(access: "access-2", refresh: "refresh-2", expiresAt: now.addingTimeInterval(7200))))
        auth.refreshDelay = .milliseconds(50)
        let manager = SessionManager(auth: auth, storage: storage, now: { clock.now })
        _ = await manager.restore()
        XCTAssertEqual(auth.refreshCount, 0)

        clock.now = now.addingTimeInterval(3590) // 剩 10 秒，小於 60 秒 leeway
        async let a = manager.validAccessToken()
        async let b = manager.validAccessToken()
        async let c = manager.refreshAfterUnauthorized(rejectedToken: "access-1")
        let tokens = try await [a, b, c]
        XCTAssertEqual(Set(tokens), ["access-2"])
        XCTAssertEqual(auth.refreshCount, 1, "同時的請求只刷新一次")
        XCTAssertEqual(try storage.load()?.refreshToken, "refresh-2")
    }

    func testUnauthorizedWithStaleTokenDoesNotRefreshAgain() async throws {
        let storage = InMemorySessionStorage(.fixture(access: "access-new", expiresAt: now.addingTimeInterval(3600)))
        let auth = FakeAuth(refreshResult: .failure(.offline))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        _ = await manager.restore()
        let token = try await manager.refreshAfterUnauthorized(rejectedToken: "access-old")
        XCTAssertEqual(token, "access-new")
        XCTAssertEqual(auth.refreshCount, 0)
    }

    func testSignOutClearsAndRevokes() async throws {
        let storage = InMemorySessionStorage(.fixture(expiresAt: now.addingTimeInterval(3600)))
        let auth = FakeAuth(refreshResult: .failure(.offline))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        _ = await manager.restore()
        await manager.signOut()
        XCTAssertNil(try storage.load())
        XCTAssertEqual(auth.signOutCount, 1)
        let account = await manager.currentAccount
        XCTAssertNil(account)
    }

    func testSignOutDuringRefreshDoesNotResurrectSession() async throws {
        let storage = InMemorySessionStorage(.fixture(expiresAt: now.addingTimeInterval(5)))
        let auth = FakeAuth(refreshResult: .success(.fixture(access: "access-2", expiresAt: now.addingTimeInterval(3600))))
        auth.refreshDelay = .milliseconds(150)
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        let pending = Task { await manager.restore() } // 快過期，會開始刷新
        try await Task.sleep(for: .milliseconds(30))
        await manager.signOut()
        _ = await pending.value
        let account = await manager.currentAccount
        XCTAssertNil(account, "登出後完成的刷新不能把 session 復活")
        XCTAssertNil(try storage.load())
    }

    func testSignInStoresSession() async throws {
        let storage = InMemorySessionStorage()
        let session = AuthSession.fixture(expiresAt: now.addingTimeInterval(3600))
        let auth = FakeAuth(refreshResult: .failure(.offline), signInResult: .success(session))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        let account = try await manager.signIn(email: "someone@example.com", password: "pw")
        XCTAssertEqual(account.userID, session.userID)
        XCTAssertEqual(try storage.load(), session)
    }

    func testSignInFailureLeavesNoSession() async throws {
        let storage = InMemorySessionStorage()
        let auth = FakeAuth(refreshResult: .failure(.offline), signInResult: .failure(.invalidCredentials))
        let manager = SessionManager(auth: auth, storage: storage, now: { [now] in now })
        do {
            _ = try await manager.signIn(email: "a@b.c", password: "wrong")
            XCTFail("應該失敗")
        } catch {
            XCTAssertEqual(error, .invalidCredentials)
        }
        XCTAssertNil(try storage.load())
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ date: Date) { value = date }
    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

final class GoTrueAuthClientTests: XCTestCase {
    func testPasswordSignInRequest() async throws {
        let body = #"{"access_token":"a","token_type":"bearer","expires_in":3600,"expires_at":2000003600,"refresh_token":"r","user":{"id":"11111111-2222-3333-4444-555555555555","email":"someone@example.com","is_anonymous":false}}"#
        let transport = ScriptedTransport([.response(status: 200, body: Data(body.utf8))])
        let client = GoTrueAuthClient(configuration: readyConfiguration, transport: transport)
        let session = try await client.signIn(email: " someone@example.com ", password: "pw")
        XCTAssertEqual(session.accessToken, "a")
        XCTAssertEqual(session.expiresAt, Date(timeIntervalSince1970: 2_000_003_600))

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://example-project.supabase.co/auth/v1/token?grant_type=password")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"), "publishable key 不放在 Authorization")
        let json = try XCTUnwrap(jsonObject(request.httpBody))
        XCTAssertEqual(json["email"] as? String, "someone@example.com")
    }

    func testInvalidCredentials() async {
        let transport = ScriptedTransport([.response(status: 400, body: Data(#"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#.utf8))])
        let client = GoTrueAuthClient(configuration: readyConfiguration, transport: transport)
        do {
            _ = try await client.signIn(email: "a@b.c", password: "x")
            XCTFail()
        } catch {
            XCTAssertEqual(error, .invalidCredentials)
        }
    }

    func testRefreshInvalid() async {
        let transport = ScriptedTransport([.response(status: 400, body: Data(#"{"error":"invalid_grant","error_description":"Refresh Token Not Found"}"#.utf8))])
        let client = GoTrueAuthClient(configuration: readyConfiguration, transport: transport)
        do {
            _ = try await client.refresh(refreshToken: "r")
            XCTFail()
        } catch {
            XCTAssertEqual(error, .refreshTokenInvalid)
        }
        XCTAssertEqual(transport.requests.first?.url?.query, "grant_type=refresh_token")
    }

    func testAnonymousRejected() async {
        let body = #"{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"11111111-2222-3333-4444-555555555555","is_anonymous":true}}"#
        let transport = ScriptedTransport([.response(status: 200, body: Data(body.utf8))])
        let client = GoTrueAuthClient(configuration: readyConfiguration, transport: transport)
        do {
            _ = try await client.signIn(email: "a@b.c", password: "x")
            XCTFail()
        } catch {
            XCTAssertEqual(error, .anonymousNotAllowed)
        }
    }

    func testNotConfiguredMakesNoRequest() async {
        let transport = ScriptedTransport([])
        let client = GoTrueAuthClient(configuration: HubConfiguration(host: nil, publishableKey: nil, nativeFunctionName: nil), transport: transport)
        do {
            _ = try await client.signIn(email: "a@b.c", password: "x")
            XCTFail()
        } catch {
            XCTAssertEqual(error, .notConfigured)
        }
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testSignOutUsesLocalScope() async throws {
        let transport = ScriptedTransport([.response(status: 204, body: Data())])
        let client = GoTrueAuthClient(configuration: readyConfiguration, transport: transport)
        await client.signOut(accessToken: "a")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://example-project.supabase.co/auth/v1/logout?scope=local")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a")
    }
}
