import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class APIClientTests: XCTestCase {
    private func client(_ transport: ScriptedTransport, tokens: FakeTokens = FakeTokens(), configuration: HubConfiguration = readyConfiguration, maxAttempts: Int = 3) -> HubAPIClient {
        HubAPIClient(
            configuration: configuration,
            transport: transport,
            tokens: tokens,
            retry: RetryPolicy(maxAttempts: maxAttempts, baseDelay: .milliseconds(1), maxDelay: .milliseconds(2)),
            sleep: { _ in },
            jitter: { 0.5 }
        )
    }

    func testOverviewRequestShape() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: try Fixture.data("overview_full"))])
        let overview = try await client(transport).overview()
        XCTAssertEqual(overview.workspaceCount, 3)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://example-project.supabase.co/functions/v1/ai-hub-ios")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertNil(request.value(forHTTPHeaderField: "Origin"), "原生 App 不送、也不偽造 Origin")
        let body = try XCTUnwrap(jsonObject(request.httpBody))
        XCTAssertEqual(body["action"] as? String, "overview")
        XCTAssertEqual((body["args"] as? [String: Any])?.count, 0)
    }

    func testWorkspaceRequestShape() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: try Fixture.data("workspace_detail"))])
        let id = UUID(uuidString: "6F1D2B9C-0A4E-4C55-9D7E-1A2B3C4D5E6F")!
        _ = try await client(transport).workspace(id: id, revision: 1)
        let body = try XCTUnwrap(jsonObject(transport.requests.first?.httpBody))
        XCTAssertEqual(body["action"] as? String, "workspace")
        let args = try XCTUnwrap(body["args"] as? [String: Any])
        XCTAssertEqual(args["workspace_id"] as? String, "6f1d2b9c-0a4e-4c55-9d7e-1a2b3c4d5e6f")
        XCTAssertEqual((args["revision"] as? NSNumber)?.intValue, 1)

        let latest = ScriptedTransport([.response(status: 200, body: try Fixture.data("workspace_detail"))])
        _ = try await client(latest).workspace(id: id, revision: nil)
        let latestArgs = try XCTUnwrap(jsonObject(latest.requests.first?.httpBody)?["args"] as? [String: Any])
        XCTAssertNil(latestArgs["revision"], "沒指定版本就不送 revision")
    }

    func testNotConfiguredMakesNoRequest() async {
        let transport = ScriptedTransport([])
        let configuration = HubConfiguration(host: "example-project.supabase.co", publishableKey: nil, nativeFunctionName: nil)
        await assertThrows(.notConfigured) { try await self.client(transport, configuration: configuration).overview() }
        XCTAssertEqual(transport.requestCount, 0)
    }

    /// 已部署的 ai-hub-ios 沒帶 token 時的實際回應（2026-12-13 實測）：401 → 刷新一次 → 還是 401 就要重新登入。
    func testDeployedUnauthorizedShapeRequiresSignIn() async {
        let tokens = FakeTokens()
        let body = Data(#"{"error":"unauthorized"}"#.utf8)
        let transport = ScriptedTransport([.response(status: 401, body: body), .response(status: 401, body: body)])
        await assertThrows(.sessionExpired) { try await self.client(transport, tokens: tokens).overview() }
        XCTAssertEqual(transport.requestCount, 2)
        let refreshCount = await tokens.refreshCount
        XCTAssertEqual(refreshCount, 1)
    }

    /// 200 但不是 overview（例如錯誤物件）不能被當成「全部是 0」顯示。
    func testErrorObjectWith200IsNotShownAsEmptyData() async {
        for body in [#"{"error":"something went wrong"}"#, "{}", "[]", "null"] {
            let transport = ScriptedTransport([.response(status: 200, body: Data(body.utf8))])
            do throws(HubAPIError) {
                _ = try await client(transport).overview()
                XCTFail("\(body) 不應該解析成功")
            } catch {
                guard case .decoding = error else { return XCTFail("\(body)：\(error)") }
            }
        }
    }

    /// 結果包在 {"data": …} 裡也能讀。
    func testDataEnvelopeIsUnwrapped() async throws {
        let inner = try Fixture.data("overview_full")
        let wrapped = Data(#"{"ok":true,"data":"#.utf8) + inner + Data("}".utf8)
        let overview = try await client(ScriptedTransport([.response(status: 200, body: wrapped)])).overview()
        XCTAssertEqual(overview.workspaceCount, 3)

        let detail = try Fixture.data("workspace_detail")
        let wrappedDetail = Data(#"{"data":"#.utf8) + detail + Data("}".utf8)
        let id = UUID(uuidString: "6F1D2B9C-0A4E-4C55-9D7E-1A2B3C4D5E6F")!
        let decoded = try await client(ScriptedTransport([.response(status: 200, body: wrappedDetail)])).workspace(id: id, revision: nil)
        XCTAssertFalse(decoded.versions.isEmpty)
    }

    func testWebOnlyEndpointMakesNoRequest() async {
        let transport = ScriptedTransport([])
        let configuration = HubConfiguration(host: "example-project.supabase.co", publishableKey: "sb_publishable_test", nativeFunctionName: "ai-hub-control-center")
        await assertThrows(.webOnlyEndpoint) { try await self.client(transport, configuration: configuration).overview() }
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testUnauthorizedRefreshesOnceThenSucceeds() async throws {
        let tokens = FakeTokens()
        let transport = ScriptedTransport([
            .response(status: 401, body: Data(#"{"error":"jwt expired"}"#.utf8)),
            .response(status: 200, body: try Fixture.data("overview_full")),
        ])
        _ = try await client(transport, tokens: tokens).overview()
        let refreshCount = await tokens.refreshCount
        XCTAssertEqual(refreshCount, 1)
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer token-2")
    }

    func testUnauthorizedTwiceRequiresSignIn() async {
        let tokens = FakeTokens()
        let transport = ScriptedTransport([
            .response(status: 401, body: Data()),
            .response(status: 401, body: Data()),
            .response(status: 200, body: Data("{}".utf8)),
        ])
        await assertThrows(.sessionExpired) { try await self.client(transport, tokens: tokens).overview() }
        XCTAssertEqual(transport.requestCount, 2, "只重送一次")
    }

    func testRefreshFailurePropagates() async {
        let tokens = FakeTokens(refreshError: .sessionExpired)
        let transport = ScriptedTransport([.response(status: 401, body: Data())])
        await assertThrows(.sessionExpired) { try await self.client(transport, tokens: tokens).overview() }
    }

    func testForbiddenIsNotRetried() async {
        let transport = ScriptedTransport([
            .response(status: 403, body: Data(#"{"error":"origin not allowed"}"#.utf8)),
            .response(status: 200, body: Data("{}".utf8)),
        ])
        await assertThrows(.forbidden(serverMessage: "origin not allowed")) { try await self.client(transport).overview() }
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testBadRequestIsNotRetried() async {
        let transport = ScriptedTransport([.response(status: 400, body: Data(#"{"error":"unknown action"}"#.utf8))])
        await assertThrows(.badRequest(serverMessage: "unknown action")) { try await self.client(transport).overview() }
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testNotFound() async {
        let transport = ScriptedTransport([.response(status: 404, body: Data())])
        await assertThrows(.endpointNotFound) { try await self.client(transport).overview() }
    }

    func testServerErrorRetriesWithLimit() async throws {
        let recovered = ScriptedTransport([
            .response(status: 503, body: Data()),
            .response(status: 200, body: try Fixture.data("overview_full")),
        ])
        _ = try await client(recovered).overview()
        XCTAssertEqual(recovered.requestCount, 2)

        let failing = ScriptedTransport([
            .response(status: 500, body: Data()),
            .response(status: 502, body: Data()),
            .response(status: 503, body: Data()),
            .response(status: 200, body: Data("{}".utf8)),
        ])
        await assertThrows(.server(status: 503)) { try await self.client(failing).overview() }
        XCTAssertEqual(failing.requestCount, 3, "最多 3 次")
    }

    func testRateLimitedRetries() async {
        let transport = ScriptedTransport([
            .response(status: 429, body: Data(), headers: ["Retry-After": "1"]),
            .response(status: 429, body: Data()),
        ])
        await assertThrows(.rateLimited) { try await self.client(transport, maxAttempts: 2).overview() }
        XCTAssertEqual(transport.requestCount, 2)
    }

    func testTimeoutRetriesButOfflineDoesNot() async throws {
        let timeout = ScriptedTransport([
            .error(URLError(.timedOut)),
            .response(status: 200, body: try Fixture.data("overview_full")),
        ])
        _ = try await client(timeout).overview()
        XCTAssertEqual(timeout.requestCount, 2)

        let offline = ScriptedTransport([.error(URLError(.notConnectedToInternet))])
        await assertThrows(.offline) { try await self.client(offline).overview() }
        XCTAssertEqual(offline.requestCount, 1)
    }

    func testCancelledRequest() async {
        let transport = ScriptedTransport([.error(URLError(.cancelled))])
        await assertThrows(.cancelled) { try await self.client(transport).overview() }
    }

    func testDecodingErrorHasNoContent() async {
        let transport = ScriptedTransport([.response(status: 200, body: Data(#"{"workspace":{"id":"not-a-uuid","title":"秘密標題"}}"#.utf8))])
        do {
            _ = try await client(transport).workspace(id: UUID(), revision: nil)
            XCTFail("應該失敗")
        } catch {
            guard case .decoding(let detail) = error else { return XCTFail("錯誤類型不對：\(error)") }
            XCTAssertFalse(detail.contains("秘密標題"), "錯誤訊息不能帶資料內容")
        }
    }

    func testServerMessageFiltersTokens() {
        XCTAssertNil(HubAPIClient.serverMessage(in: Data(#"{"error":"bad token eyJhbGciOi..."}"#.utf8)))
        XCTAssertEqual(HubAPIClient.serverMessage(in: Data(#"{"error":"  forbidden  "}"#.utf8)), "forbidden")
        XCTAssertNil(HubAPIClient.serverMessage(in: Data("not json".utf8)))
    }

    func testRetryDelayIsBounded() {
        let policy = RetryPolicy(maxAttempts: 5, baseDelay: .seconds(1), maxDelay: .seconds(4))
        XCTAssertEqual(policy.delay(beforeRetry: 1, retryAfter: nil, jitter: 0.5), .seconds(1))
        XCTAssertEqual(policy.delay(beforeRetry: 2, retryAfter: nil, jitter: 0.5), .seconds(2))
        XCTAssertEqual(policy.delay(beforeRetry: 5, retryAfter: nil, jitter: 1), .seconds(4))
        XCTAssertEqual(policy.delay(beforeRetry: 1, retryAfter: .seconds(3), jitter: 0), .seconds(3))
    }

    private func assertThrows<T>(_ expected: HubAPIError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> T) async {
        do {
            _ = try await body()
            XCTFail("預期 \(expected)，但成功了", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? HubAPIError, expected, file: file, line: line)
        }
    }
}

/// 確認 URLSession 這條路（URLProtocol mock）也送出正確的 header，而且不經過快取。
final class URLSessionTransportTests: XCTestCase {
    func testEphemeralTransportSendsHeaders() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let transport = URLSessionTransport(session: URLSession(configuration: configuration))
        let client = HubAPIClient(configuration: readyConfiguration, transport: transport, tokens: FakeTokens(), retry: .none)

        StubURLProtocol.responder.set { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
            return (200, (try? Fixture.data("overview_minimal")) ?? Data())
        }
        defer { StubURLProtocol.responder.set(nil) }
        let overview = try await client.overview()
        XCTAssertEqual(overview.agents.count, 1)
    }

    func testMakeEphemeralDisablesCache() {
        let transport = URLSessionTransport.makeEphemeral()
        XCTAssertNil(transport.session.configuration.urlCache)
        XCTAssertNil(transport.session.configuration.httpCookieStorage)
    }
}

final class StubURLProtocol: URLProtocol {
    final class Responder: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable (URLRequest) -> (Int, Data))?
        func set(_ handler: (@Sendable (URLRequest) -> (Int, Data))?) { lock.withLock { self.handler = handler } }
        func get() -> (@Sendable (URLRequest) -> (Int, Data))? { lock.withLock { handler } }
    }

    static let responder = Responder()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.responder.get() else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
