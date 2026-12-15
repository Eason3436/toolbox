import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class AgentDecodingTests: XCTestCase {
    func testFullAgentsResponse() throws {
        let response = try Fixture.decode(AgentsResponse.self, "agents_full")
        XCTAssertEqual(response.agents.map(\.id), ["muse", "dot", "claude", "codex"])
        XCTAssertEqual(response.skippedItemCount, 1, "沒有 id 的 Agent 略過並計數")

        let muse = try XCTUnwrap(response.agent(id: "muse"))
        XCTAssertEqual(muse.enabled, true)
        XCTAssertEqual(muse.credentialType, "oauth")
        XCTAssertEqual(muse.bindingEnabled, true)
        XCTAssertEqual(muse.validSessions, 2)
        XCTAssertTrue(muse.manageable)
        XCTAssertEqual(muse.profile, "collaboration")
        XCTAssertEqual(muse.configVersion, .number(7))
        XCTAssertNotNil(muse.expiresAt)
        XCTAssertEqual(muse.editability, .editable)

        let dot = try XCTUnwrap(response.agent(id: "dot"))
        XCTAssertEqual(dot.enabled, false)
        XCTAssertTrue(dot.identityScope.isSharedAccount)
        XCTAssertEqual(dot.validSessions, 3, "valid_sessions 是陣列時用筆數")
        XCTAssertEqual(dot.configVersion, .string("2026-12-13T08:00:00Z#3"), "字串版本原樣保存")

        let claude = try XCTUnwrap(response.agent(id: "claude"))
        XCTAssertFalse(claude.manageable, "沒有 manageable 就當成不能管理")
        XCTAssertEqual(claude.editability, .notManageable)

        let codex = try XCTUnwrap(response.agent(id: "codex"))
        XCTAssertEqual(codex.editability, .missingFields(["config_version"]), "沒有版本就不能寫，避免覆蓋")
    }

    func testProfilesInDifferentShapes() throws {
        let response = try Fixture.decode(AgentsResponse.self, "agents_full")
        XCTAssertEqual(response.profiles.map(\.id), ["connection", "read_only", "workspace", "collaboration"])
        XCTAssertEqual(response.profiles[0].serverLabel, "Connection")
        XCTAssertEqual(response.profiles[0].label, "僅連線", "認得的模式用中文名稱")
        XCTAssertEqual(response.profiles[0].detail, "Heartbeat only")
        XCTAssertEqual(response.profiles[0].capabilities, ["heartbeat"])
        XCTAssertFalse(response.usesDocumentedProfiles)

        let map = AgentProfile.list(from: .object([
            "custom": .string("自訂"),
            "collaboration": .object(["label": .string("Collab")]),
            "read_only": .array([.string("read_memory")]),
        ]))
        XCTAssertEqual(map.map(\.id), ["read_only", "collaboration", "custom"], "物件形式照權限大小排序")
        XCTAssertEqual(map[0].capabilities, ["read_memory"])
        XCTAssertEqual(map[2].label, "custom")
        XCTAssertEqual(map[2].detail, "自訂")
    }

    func testProfileOptionsFallbackAndCurrent() throws {
        let empty = AgentsResponse(agents: [], profiles: [], audit: [], serverMaxRenewDays: nil)
        XCTAssertTrue(empty.usesDocumentedProfiles)
        XCTAssertEqual(empty.profileOptions().map(\.id), AgentProfile.documentedIDs)
        XCTAssertEqual(empty.profileOptions(including: "legacy").last?.id, "legacy", "目前的模式不在清單裡也要列出來")
    }

    func testRenewRangeFollowsServerButNeverExceeds90() {
        func range(_ max: Int?) -> ClosedRange<Int> {
            AgentsResponse(agents: [], profiles: [], audit: [], serverMaxRenewDays: max).renewDaysRange
        }
        XCTAssertEqual(range(nil), 1...90)
        XCTAssertEqual(range(60), 1...60)
        XCTAssertEqual(range(365), 1...90)
        XCTAssertEqual(range(0), 1...1)
    }

    func testAuditEntriesAreNormalisedAndRedacted() throws {
        let response = try Fixture.decode(AgentsResponse.self, "agents_full")
        XCTAssertEqual(response.audit.count, 3)
        XCTAssertEqual(response.audit.map(\.agentID), ["muse", "dot", "muse"], "新的在前")

        let museUpdate = response.audit[0]
        XCTAssertEqual(museUpdate.action, "agent_update")
        XCTAssertEqual(museUpdate.changes, [
            .init(field: "profile", before: .string("workspace"), after: .string("collaboration")),
            .init(field: "config_version", before: .number(6), after: .number(7)),
        ], "before／after 只列有變的欄位")
        XCTAssertFalse(museUpdate.extra.contains { $0.key == "request_token" }, "像 token 的欄位不顯示")
        XCTAssertEqual(museUpdate.extra.map(\.key), ["source"])
        XCTAssertFalse(museUpdate.id.isEmpty)

        let dotUpdate = response.audit[1]
        XCTAssertEqual(dotUpdate.id, "11")
        XCTAssertEqual(dotUpdate.actor, "owner@example.com")
        XCTAssertEqual(dotUpdate.changes, [
            .init(field: "enabled", before: .bool(true), after: .bool(false)),
            .init(field: "profile", before: .string("workspace"), after: .string("read_only")),
        ])

        let renew = response.audit[2]
        XCTAssertEqual(renew.action, "renew")
        XCTAssertEqual(renew.changes, [.init(field: "renew_days", before: nil, after: .number(30))])
        XCTAssertEqual(renew.note, Redaction.hidden, "看起來像 Bearer token 的文字遮住")
        XCTAssertEqual(Set(response.audit.map(\.id)).count, 3, "id 不重複")
        XCTAssertEqual(response.audit(for: "MUSE").count, 2)
    }

    func testErrorObjectWith200IsNotAnEmptyAgentList() {
        for body in [#"{"error":"forbidden"}"#, "{}", "[]"] {
            XCTAssertThrowsError(try HubDate.makeDecoder().decode(AgentsResponse.self, from: Data(body.utf8)), body)
        }
    }

    func testUpdateResultRejectsErrorObjects() throws {
        let decoder = HubDate.makeDecoder()
        XCTAssertNoThrow(try decoder.decode(AgentUpdateResult.self, from: Data("{}".utf8)))
        let ok = try decoder.decode(AgentUpdateResult.self, from: Data(#"{"ok":true,"agent":{"config_version":8}}"#.utf8))
        XCTAssertEqual(ok.configVersion, .number(8))
        XCTAssertThrowsError(try decoder.decode(AgentUpdateResult.self, from: Data(#"{"error":"nope"}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(AgentUpdateResult.self, from: Data(#"{"ok":false}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(AgentUpdateResult.self, from: Data("[]".utf8)))
    }
}

final class AgentDraftTests: XCTestCase {
    private func agent(enabled: Bool? = true, profile: String? = "collaboration", version: JSONValue? = .number(7)) -> ManagedAgent {
        ManagedAgent(
            id: "muse", enabled: enabled, identityScope: .personal, capabilities: [], lastSeen: nil,
            credentialType: "oauth", bindingEnabled: true, expiresAt: nil, validSessions: 1,
            manageable: true, profile: profile, configVersion: version
        )
    }

    func testUnchangedDraftSendsNothing() {
        let draft = AgentDraft(agent: agent())
        XCTAssertFalse(draft.hasChanges)
        XCTAssertNil(draft.makeUpdate())
    }

    func testDraftBuildsUpdateWithBaseVersion() throws {
        var draft = AgentDraft(agent: agent())
        draft.profile = "read_only"
        draft.enabled = false
        XCTAssertEqual(draft.changes, [.profile(from: "collaboration", to: "read_only"), .enabled(from: true, to: false)])
        let update = try XCTUnwrap(draft.makeUpdate())
        XCTAssertEqual(update.arguments, [
            "agent_id": .string("muse"),
            "enabled": .bool(false),
            "profile": .string("read_only"),
            "expected_config_version": .number(7),
        ], "沒調整期限就不送 renew_days")
    }

    func testRenewOnlyKeepsCurrentValues() throws {
        var draft = AgentDraft(agent: agent())
        draft.renewDays = 30
        XCTAssertEqual(draft.changes, [.renew(days: 30)])
        let update = try XCTUnwrap(draft.makeUpdate())
        XCTAssertEqual(update.arguments["enabled"], .bool(true))
        XCTAssertEqual(update.arguments["profile"], .string("collaboration"))
        XCTAssertEqual(update.arguments["renew_days"], .number(30))
    }

    func testMissingProfileMustBeChosen() {
        var draft = AgentDraft(agent: agent(profile: nil))
        draft.enabled = false
        XCTAssertTrue(draft.hasChanges)
        XCTAssertNil(draft.makeUpdate(), "還沒選權限模式不能送出")
        draft.profile = "connection"
        XCTAssertNotNil(draft.makeUpdate())
    }

    func testDraftKnowsWhenServerMoved() {
        let draft = AgentDraft(agent: agent())
        XCTAssertTrue(draft.isBased(on: agent()))
        XCTAssertFalse(draft.isBased(on: agent(version: .number(8))))
        XCTAssertFalse(draft.isBased(on: agent(profile: "workspace")))
    }

    func testValidation() {
        let base = AgentUpdate(agentID: "muse", enabled: true, profile: "workspace", expectedConfigVersion: .number(1))
        XCTAssertNil(base.validationIssue())
        var tooMany = base
        tooMany.renewDays = 91
        XCTAssertNotNil(tooMany.validationIssue())
        var zero = base
        zero.renewDays = 0
        XCTAssertNotNil(zero.validationIssue())
        var overServer = base
        overServer.renewDays = 61
        XCTAssertNotNil(overServer.validationIssue(maxRenewDays: 60))
        overServer.renewDays = 60
        XCTAssertNil(overServer.validationIssue(maxRenewDays: 60))
        var noVersion = base
        noVersion.expectedConfigVersion = .null
        XCTAssertNotNil(noVersion.validationIssue())
    }
}

final class AgentAPITests: XCTestCase {
    private func client(_ transport: ScriptedTransport, tokens: FakeTokens = FakeTokens()) -> HubAPIClient {
        HubAPIClient(
            configuration: readyConfiguration,
            transport: transport,
            tokens: tokens,
            retry: RetryPolicy(maxAttempts: 3, baseDelay: .milliseconds(1), maxDelay: .milliseconds(2)),
            sleep: { _ in },
            jitter: { 0.5 }
        )
    }

    private let update = AgentUpdate(agentID: "muse", enabled: true, profile: "collaboration", expectedConfigVersion: .string("v7"), renewDays: 90)

    func testAgentsRequestShape() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: try Fixture.data("agents_full"))])
        let response = try await client(transport).agents()
        XCTAssertEqual(response.agents.count, 4)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://example-project.supabase.co/functions/v1/ai-hub-ios")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        let body = try XCTUnwrap(jsonObject(request.httpBody))
        XCTAssertEqual(body["action"] as? String, "agents")
        XCTAssertEqual((body["args"] as? [String: Any])?.count, 0)
    }

    func testUpdateRequestShape() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: Data(#"{"ok":true}"#.utf8))])
        _ = try await client(transport).updateAgent(update)
        let body = try XCTUnwrap(jsonObject(transport.requests.first?.httpBody))
        XCTAssertEqual(body["action"] as? String, "agent_update")
        let args = try XCTUnwrap(body["args"] as? [String: Any])
        XCTAssertEqual(args["agent_id"] as? String, "muse")
        XCTAssertEqual(args["enabled"] as? Bool, true)
        XCTAssertEqual(args["profile"] as? String, "collaboration")
        XCTAssertEqual(args["expected_config_version"] as? String, "v7", "版本照查詢結果的型別送回")
        XCTAssertEqual((args["renew_days"] as? NSNumber)?.intValue, 90)
        XCTAssertEqual(args.count, 5)
    }

    func testEmptySuccessBodyIsAccepted() async throws {
        let transport = ScriptedTransport([.response(status: 204, body: Data())])
        _ = try await client(transport).updateAgent(update)
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testConflictIsNotRetriedOrOverwritten() async {
        let transport = ScriptedTransport([.response(status: 409, body: Data(#"{"error":"config_version_mismatch"}"#.utf8))])
        await assertThrows(.conflict(serverMessage: "config_version_mismatch")) { try await self.client(transport).updateAgent(self.update) }
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testWriteIsNotAutoRetriedOnServerErrors() async {
        let transport = ScriptedTransport([.response(status: 503, body: Data()), .response(status: 200, body: Data("{}".utf8))])
        await assertThrows(.server(status: 503)) { try await self.client(transport).updateAgent(self.update) }
        XCTAssertEqual(transport.requestCount, 1, "寫入可能已經套用，不自動重送")
        XCTAssertTrue(HubAPIError.server(status: 503).writeOutcomeUncertain)

        let timeout = ScriptedTransport([.error(URLError(.timedOut)), .response(status: 200, body: Data("{}".utf8))])
        await assertThrows(.timedOut) { try await self.client(timeout).updateAgent(self.update) }
        XCTAssertEqual(timeout.requestCount, 1)
    }

    func testReadsStillRetryServerErrors() async throws {
        let transport = ScriptedTransport([.response(status: 503, body: Data()), .response(status: 200, body: try Fixture.data("agents_full"))])
        _ = try await client(transport).agents()
        XCTAssertEqual(transport.requestCount, 2)
    }

    func testUnauthorizedWriteRefreshesOnceThenResends() async throws {
        let tokens = FakeTokens()
        let transport = ScriptedTransport([.response(status: 401, body: Data()), .response(status: 200, body: Data("{}".utf8))])
        _ = try await client(transport, tokens: tokens).updateAgent(update)
        XCTAssertEqual(transport.requestCount, 2, "401 代表沒有執行，刷新後可以重送一次")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer token-2")
    }

    func testInvalidUpdateIsNotSent() async {
        let transport = ScriptedTransport([])
        var bad = update
        bad.renewDays = 120
        await assertThrows(.invalidInput("期限只能延長 1 到 90 天。")) { try await self.client(transport).updateAgent(bad) }
        XCTAssertEqual(transport.requestCount, 0)
        XCTAssertFalse(HubAPIError.invalidInput("x").writeOutcomeUncertain)
        XCTAssertFalse(HubAPIError.conflict(serverMessage: nil).writeOutcomeUncertain)
    }

    func testForbiddenWriteIsNotRetried() async {
        let transport = ScriptedTransport([.response(status: 403, body: Data(#"{"error":"not manageable"}"#.utf8))])
        await assertThrows(.forbidden(serverMessage: "not manageable")) { try await self.client(transport).updateAgent(self.update) }
        XCTAssertEqual(transport.requestCount, 1)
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

final class AgentIdentityAntigravityTests: XCTestCase {
    func testAntigravityExactMatchIgnoringCaseAndWhitespace() {
        for raw in ["antigravity", "Antigravity", "ANTIGRAVITY", "  antigravity\n"] {
            let identity = AgentIdentity(raw)
            XCTAssertEqual(identity.kind, .antigravity, raw)
            XCTAssertEqual(identity.displayName, "Antigravity", raw)
            XCTAssertTrue(identity.isKnown, raw)
        }
    }

    func testOnlyExactAntigravityIDMatches() {
        for raw in ["antigravity-ide", "google-antigravity", "anti gravity", "antigrav", "antigravity_bot"] {
            XCTAssertNotEqual(AgentIdentity(raw).kind, .antigravity, raw)
        }
        XCTAssertEqual(AgentIdentity("antigravity-ide").displayName, "antigravity-ide")
    }

    func testGeminiIsUnchanged() {
        XCTAssertEqual(AgentIdentity("gemini").kind, .gemini)
        XCTAssertEqual(AgentIdentity("gemini").displayName, "Gemini")
        XCTAssertEqual(AgentIdentity("gemini-cli").kind, .gemini)
        XCTAssertEqual(AgentIdentity("gemini-cli").displayName, "Gemini", "Registry：品牌＋連線描述顯示品牌名")
        XCTAssertEqual(AgentIdentity("gemini-cli").client, "CLI")
        XCTAssertEqual(AgentIdentity("gemini-antigravity").kind, .unknown, "antigravity 不是連線描述，不猜是哪個品牌")
        XCTAssertNotEqual(AgentIdentity("gemini-antigravity").kind, .antigravity)
    }
}
