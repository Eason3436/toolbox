import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class BackendInputTests: XCTestCase {
    private func parse(_ url: String, _ key: String = "sb_publishable_abc") throws -> BackendInput {
        try BackendInput.parse(url: url, key: key)
    }

    private func error(_ url: String, _ key: String = "sb_publishable_abc") -> BackendInputError? {
        do {
            _ = try BackendInput.parse(url: url, key: key)
            return nil
        } catch {
            return error
        }
    }

    func testAcceptsCommonURLForms() throws {
        XCTAssertEqual(try parse("example-project.supabase.co").host, "example-project.supabase.co")
        XCTAssertEqual(try parse("  https://Example-Project.supabase.co/  ").host, "example-project.supabase.co")
        XCTAssertEqual(try parse("https://example-project.supabase.co/rest/v1/").host, "example-project.supabase.co")
        XCTAssertEqual(try parse("https://example-project.supabase.co:443").host, "example-project.supabase.co")
    }

    func testDashboardURLBecomesProjectHost() throws {
        XCTAssertEqual(try parse("https://supabase.com/dashboard/project/abcdefghij0123456789/settings/api").host,
                       "abcdefghij0123456789.supabase.co")
        XCTAssertEqual(error("https://supabase.com/dashboard/projects"), .dashboardURL)
    }

    func testRejectsBadURLs() {
        XCTAssertEqual(error(""), .missingURL)
        XCTAssertEqual(error("http://example-project.supabase.co"), .insecureURL)
        XCTAssertEqual(error("not a url"), .invalidURL)
        XCTAssertEqual(error("localhost"), .invalidURL)
        XCTAssertEqual(error("https://127.0.0.1:8765"), .invalidURL)
    }

    func testKeyChecks() {
        XCTAssertEqual(error("example-project.supabase.co", " "), .missingKey)
        XCTAssertEqual(error("example-project.supabase.co", "sb_publishable_ab cd"), .keyHasSpaces)
        XCTAssertEqual(error("example-project.supabase.co", "sb_secret_abc"), .secretKey)
        XCTAssertNil(error("example-project.supabase.co", "  sb_publishable_abc\n"))
    }

    func testConfigurationUsesDeployedNativeFunction() throws {
        let input = try parse("example-project.supabase.co")
        XCTAssertTrue(input.configuration(nativeFunctionName: nil).isAuthConfigured)
        XCTAssertEqual(
            input.configuration(nativeFunctionName: nil).apiStatus,
            .ready(URL(string: "https://example-project.supabase.co/functions/v1/ai-hub-ios")!)
        )
        XCTAssertEqual(input.configuration(nativeFunctionName: "ai-hub-control-center").apiStatus, .webOnlyEndpoint)
    }
}

final class BackendProbeTests: XCTestCase {
    private let input = BackendInput(host: "example-project.supabase.co", publishableKey: "sb_publishable_test")

    func testReadsAuthSettingsWithApikeyOnly() async throws {
        let body = Data(#"{"external":{"email":true,"phone":false,"google":true,"apple":false},"disable_signup":true}"#.utf8)
        let transport = ScriptedTransport([.response(status: 200, body: body)])
        let result = await BackendProbe(transport: transport).check(input)
        XCTAssertEqual(result, .ok(AuthServerSettings(emailEnabled: true, otherProviders: ["google"])))

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://example-project.supabase.co/auth/v1/settings")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
    }

    func testEmailDisabled() async {
        let body = Data(#"{"external":{"email":false,"google":true}}"#.utf8)
        let result = await BackendProbe(transport: ScriptedTransport([.response(status: 200, body: body)])).check(input)
        XCTAssertEqual(result, .ok(AuthServerSettings(emailEnabled: false, otherProviders: ["google"])))
    }

    func testStatusMapping() async {
        func check(_ step: ScriptedTransport.Step) async -> BackendCheckResult {
            await BackendProbe(transport: ScriptedTransport([step])).check(input)
        }
        let unauthorized = await check(.response(status: 401, body: Data(#"{"message":"Invalid API key"}"#.utf8)))
        XCTAssertEqual(unauthorized, .invalidKey)
        let notFound = await check(.response(status: 404, body: Data()))
        XCTAssertEqual(notFound, .notSupabase)
        let html = await check(.response(status: 200, body: Data("<html></html>".utf8)))
        XCTAssertEqual(html, .notSupabase)
        let server = await check(.response(status: 503, body: Data()))
        XCTAssertEqual(server, .server(status: 503))
        let offline = await check(.error(URLError(.notConnectedToInternet)))
        XCTAssertEqual(offline, .offline)
        let unknownHost = await check(.error(URLError(.cannotFindHost)))
        XCTAssertEqual(unknownHost, .network(code: URLError.Code.cannotFindHost.rawValue))
    }
}
