import Foundation
import XCTest
@testable import HubKit

final class DecoderTests: XCTestCase {
    func testOverviewFullFixture() throws {
        let overview = try Fixture.decode(OverviewResponse.self, "overview_full")

        XCTAssertNotNil(overview.capturedAt)
        XCTAssertEqual(overview.workspaceCount, 3)
        XCTAssertEqual(overview.revisionCount, 7)
        XCTAssertEqual(overview.memoryCount, 42)
        XCTAssertEqual(overview.taskCounts?["completed"], 12)
        XCTAssertEqual(overview.taskCounts?["needs_review"], 2, "task_counts 的 key 不能被轉成 camelCase")
        XCTAssertEqual(overview.totalTaskCount, 19)
        XCTAssertEqual(overview.skippedItemCount, 0)

        XCTAssertEqual(overview.workspaces.count, 3)
        let first = overview.workspaces[0]
        XCTAssertEqual(first.title, "虛構：週末讀書計畫")
        XCTAssertTrue(first.visibility.isPrivate)
        XCTAssertEqual(first.revision, 2)
        XCTAssertEqual(first.lastEditor, "claude")
        XCTAssertEqual(first.syncMode, .milestone)
        XCTAssertEqual(first.pendingSteps, 2)

        let second = overview.workspaces[1]
        XCTAssertEqual(second.revision, 0)
        XCTAssertNil(second.lastEditor)
        XCTAssertNil(second.pendingSteps)
        XCTAssertEqual(second.syncMode, .manual)

        let third = overview.workspaces[2]
        XCTAssertEqual(third.displayTitle, "未命名工作區")
        XCTAssertEqual(third.syncMode, .other("experimental"))
        XCTAssertEqual(third.pendingSteps, 3, "數字字串也要讀得出來")
        XCTAssertNotNil(third.lastActivity, "Postgres 空白分隔的時間也要解析")
        XCTAssertEqual(AgentIdentity(third.lastEditor).kind, .unknown)

        XCTAssertEqual(overview.tasks.count, 3)
        XCTAssertEqual(overview.tasks[0].status.kind, .inProgress)
        XCTAssertEqual(overview.tasks[1].status.kind, .unknown)
        XCTAssertEqual(overview.tasks[1].status.label, "triage_later", "未知狀態保留原字串")
        XCTAssertNil(overview.tasks[1].assignedAgent)
        XCTAssertEqual(overview.tasks[2].id, "17")

        XCTAssertEqual(overview.agents.count, 3)
        XCTAssertEqual(overview.enabledAgentCount, 2)
        XCTAssertTrue(overview.agents[1].identityScope.isSharedAccount)
        XCTAssertNil(overview.agents[1].lastSeen)
        XCTAssertEqual(overview.agents[0].capabilities, ["read_memory", "save_checkpoint"])

        let preferences = try XCTUnwrap(overview.preferences)
        let items = preferences.items
        XCTAssertEqual(items.first?.title, "回覆語言")
        XCTAssertEqual(items.first?.value, "台灣繁體中文（zh-Hant-TW）")
        XCTAssertTrue(items.contains { $0.key == "future_field" && !$0.isKnown }, "未來新增的欄位要照原樣列出")
        XCTAssertFalse(items.contains { $0.key == "revision" }, "revision 是中繼資料")
        XCTAssertEqual(preferences.revision, 4)

        XCTAssertEqual(overview.testGrants.count, 2)
        let now = HubDate.parse("2026-12-13T00:00:00Z")!
        XCTAssertTrue(overview.testGrants[0].isEffective(at: now))
        XCTAssertFalse(overview.testGrants[1].isEffective(at: now), "過期的授權即使 active=true 也不算有效")
    }

    func testOverviewMinimalUsesNilInsteadOfArrayLength() throws {
        let overview = try Fixture.decode(OverviewResponse.self, "overview_minimal")
        XCTAssertNil(overview.workspaceCount, "沒有總數時不能拿陣列長度代替")
        XCTAssertNil(overview.memoryCount)
        XCTAssertNil(overview.taskCounts)
        XCTAssertNil(overview.totalTaskCount)
        XCTAssertTrue(overview.tasks.isEmpty)
        XCTAssertNil(overview.preferences)
        XCTAssertEqual(overview.agents.count, 1, "缺 id 的 Agent 略過")
        XCTAssertEqual(overview.skippedItemCount, 1)
        XCTAssertTrue(overview.agents[0].enabled, "\"true\" 字串也接受")
        XCTAssertEqual(overview.agents[0].identityScope, .unknown)
        XCTAssertTrue(overview.agents[0].capabilities.isEmpty)
    }

    func testOverviewTruncationUsesIndependentCounts() throws {
        var overview = try Fixture.decode(OverviewResponse.self, "overview_full")
        XCTAssertFalse(overview.isWorkspaceListTruncated)
        overview.workspaceCount = 250
        XCTAssertTrue(overview.isWorkspaceListTruncated)
        overview.taskCounts = ["completed": 300]
        XCTAssertTrue(overview.isTaskListTruncated)
    }

    func testWorkspaceDetail() throws {
        let detail = try Fixture.decode(WorkspaceDetail.self, "workspace_detail")
        XCTAssertEqual(detail.workspace.syncMode, .milestone)
        XCTAssertEqual(detail.versions.map(\.revision), [2, 1], "版本歷史最新在前")
        XCTAssertEqual(detail.latestRevision, 2)
        XCTAssertEqual(detail.parentRevision(of: 2), 1)
        XCTAssertNil(detail.parentRevision(of: 1))
        XCTAssertEqual(AgentIdentity(detail.summary(of: 1)?.actor).kind, .dot)
        XCTAssertEqual(AgentIdentity(detail.summary(of: 2)?.actor).kind, .claude)

        let version = try XCTUnwrap(detail.version)
        XCTAssertEqual(version.revision, 2)
        XCTAssertNotNil(version.createdAt, "6 位小數秒也要解析")
        let snapshot = version.snapshot
        XCTAssertTrue(snapshot.draft.hasPrefix("第一週"))
        XCTAssertEqual(snapshot.requirements.map(\.displayText), ["每週至少兩小時", "用繁體中文寫筆記"])
        XCTAssertEqual(snapshot.sources.count, 4)
        XCTAssertEqual(snapshot.sources[0].safeExternalURL?.absoluteString, "https://example.com/book")
        XCTAssertEqual(snapshot.sources[1].safeExternalURL?.host, "example.org")
        XCTAssertNil(snapshot.sources[2].safeExternalURL, "javascript: 不能當連結")
        XCTAssertNil(snapshot.sources[3].safeExternalURL)
        XCTAssertEqual(snapshot.nextSteps.map(\.displayText), ["確認第三週主題"])
        XCTAssertEqual(snapshot.otherFields["mood"], .string("ok"))
        XCTAssertFalse(snapshot.isMalformed)
    }

    func testWorkspaceDetailNullVersionIsNotAnError() throws {
        let detail = try Fixture.decode(WorkspaceDetail.self, "workspace_detail_null_version")
        XCTAssertNil(detail.version)
        XCTAssertTrue(detail.versions.isEmpty)
        XCTAssertNil(detail.latestRevision)
    }

    func testSnapshotLeniency() {
        let snapshot = WorkspaceSnapshot(json: .object([
            "draft": .null,
            "requirements": .string("單一要求"),
            "sources": .null,
            "next_steps": .array([.null, .string("下一步")]),
        ]))
        XCTAssertEqual(snapshot.draft, "")
        XCTAssertEqual(snapshot.requirements, [.string("單一要求")])
        XCTAssertTrue(snapshot.sources.isEmpty)
        XCTAssertEqual(snapshot.nextSteps, [.string("下一步")])

        let malformed = WorkspaceSnapshot(json: .number(3))
        XCTAssertTrue(malformed.isMalformed)
        XCTAssertTrue(WorkspaceSnapshot(json: .null).isEmpty)
    }

    func testSafeLinks() {
        XCTAssertNotNil(SafeLink.url(from: "https://example.com/a?b=1"))
        XCTAssertNotNil(SafeLink.url(from: " http://example.com "))
        XCTAssertNil(SafeLink.url(from: "javascript:alert(1)"))
        XCTAssertNil(SafeLink.url(from: "file:///etc/passwd"))
        XCTAssertNil(SafeLink.url(from: "aihub://open"))
        XCTAssertNil(SafeLink.url(from: "https://user:pass@example.com"))
        XCTAssertNil(SafeLink.url(from: "https://"))
    }

    func testJSONValueDisplayText() {
        XCTAssertEqual(JSONValue.number(3).displayText, "3")
        XCTAssertEqual(JSONValue.bool(true).displayText, "是")
        XCTAssertEqual(JSONValue.object(["name": .string("A"), "href": .string("https://x.y")]).displayText, "A（https://x.y）")
        XCTAssertEqual(JSONValue.object(["b": .number(2), "a": .number(1)]).displayText, "a：1\nb：2")
    }

    func testAgentIdentity() {
        XCTAssertEqual(AgentIdentity("Dot").kind, .dot)
        XCTAssertEqual(AgentIdentity("claude-code").kind, .claude)
        XCTAssertEqual(AgentIdentity("ChatGPT").displayName, "ChatGPT")
        XCTAssertEqual(AgentIdentity(nil).displayName, "未知")
        XCTAssertEqual(AgentIdentity("robot-7").displayName, "robot-7")
    }

    func testTaskStatusSortingIsStable() throws {
        let overview = try Fixture.decode(OverviewResponse.self, "overview_full")
        XCTAssertEqual(overview.sortedTaskCounts.map(\.status.rawValue), ["in_progress", "pending", "needs_review", "completed"], "needs_review 是等待確認")
    }
}

final class HubDateTests: XCTestCase {
    func testFormats() throws {
        let reference = Date(timeIntervalSince1970: 1_765_593_524) // 2025-12-13T02:38:44Z
        XCTAssertEqual(HubDate.parse("2025-12-13T02:38:44Z"), reference)
        XCTAssertEqual(HubDate.parse("2025-12-13T10:38:44+08:00"), reference)
        XCTAssertEqual(HubDate.parse("2025-12-13T10:38:44+0800"), reference)
        XCTAssertEqual(HubDate.parse("2025-12-13 02:38:44+00"), reference)
        XCTAssertEqual(HubDate.parse("2025-12-13T02:38:44"), reference, "沒有時區當 UTC")
        let fractional = try XCTUnwrap(HubDate.parse("2025-12-13T02:38:44.332Z"))
        XCTAssertEqual(fractional.timeIntervalSince(reference), 0.332, accuracy: 0.0001)
        let micro = try XCTUnwrap(HubDate.parse("2025-12-13T02:38:44.332512+00:00"))
        XCTAssertEqual(micro.timeIntervalSince(reference), 0.332512, accuracy: 0.000001)
        XCTAssertNotNil(HubDate.parse("2025-12-13"))
    }

    func testRejectsInvalid() {
        XCTAssertNil(HubDate.parse(""))
        XCTAssertNil(HubDate.parse("yesterday"))
        XCTAssertNil(HubDate.parse("2025-13-01T00:00:00Z"))
        XCTAssertNil(HubDate.parse("2025-02-30T00:00:00Z"))
        XCTAssertNil(HubDate.parse("2025-12-13T25:00:00Z"))
        XCTAssertNil(HubDate.parse("2025-12-13T02:38:44Zjunk"))
        XCTAssertNil(HubDate.parse("2025-12-13T02:38:44."))
    }
}

final class ConfigurationTests: XCTestCase {
    func testUnexpandedBuildSettingsCountAsMissing() {
        let config = HubConfiguration(host: "$(AIHUB_SUPABASE_HOST)", publishableKey: "", nativeFunctionName: "$(AIHUB_NATIVE_FUNCTION)")
        XCTAssertNil(config.projectURL)
        XCTAssertFalse(config.isAuthConfigured)
        XCTAssertEqual(config.apiStatus, .notConfigured)
    }

    /// 沒指定（或 xcconfig 留空）時用已部署的 ai-hub-ios。
    func testNativeFunctionDefaultsToDeployedName() {
        let expected = URL(string: "https://example-project.supabase.co/functions/v1/ai-hub-ios")!
        for raw in [nil, "", "  ", "$(AIHUB_NATIVE_FUNCTION)"] as [String?] {
            let config = HubConfiguration(host: "example-project.supabase.co", publishableKey: "sb_publishable_x", nativeFunctionName: raw)
            XCTAssertEqual(config.nativeFunctionName, "ai-hub-ios")
            XCTAssertEqual(config.apiStatus, .ready(expected))
        }
        let staging = HubConfiguration(host: "example-project.supabase.co", publishableKey: "sb_publishable_x", nativeFunctionName: "ai-hub-ios-staging")
        XCTAssertEqual(staging.apiStatus, .ready(URL(string: "https://example-project.supabase.co/functions/v1/ai-hub-ios-staging")!))
        let weird = HubConfiguration(host: "example-project.supabase.co", publishableKey: "sb_publishable_x", nativeFunctionName: "../auth/v1")
        XCTAssertEqual(weird.apiStatus, .notConfigured)
    }

    func testWebOnlyFunctionIsRejected() {
        let config = HubConfiguration(host: "example-project.supabase.co", publishableKey: "sb_publishable_x", nativeFunctionName: "ai-hub-control-center")
        XCTAssertEqual(config.apiStatus, .webOnlyEndpoint)
    }

    func testSecretKeyIsRejected() {
        let config = HubConfiguration(host: "example-project.supabase.co", publishableKey: "sb_secret_abc", nativeFunctionName: "ai-hub-ios")
        XCTAssertTrue(config.looksLikeSecretKey)
        XCTAssertFalse(config.isAuthConfigured)
        XCTAssertEqual(config.apiStatus, .notConfigured)
    }

    /// 舊式 JWT key：只有 role 是 anon 的能用（簽章是假的，只測 payload 判斷）。
    func testLegacyJWTKeyRole() {
        func jwt(_ payload: String) -> String {
            let encoded = Data(payload.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return "eyJhbGciOiJIUzI1NiJ9.\(encoded).fake-signature"
        }
        func config(_ key: String) -> HubConfiguration {
            HubConfiguration(host: "example-project.supabase.co", publishableKey: key, nativeFunctionName: nil)
        }
        XCTAssertFalse(config(jwt(#"{"iss":"supabase","role":"anon"}"#)).looksLikeSecretKey)
        XCTAssertTrue(config(jwt(#"{"iss":"supabase","role":"service_role"}"#)).looksLikeSecretKey)
        XCTAssertTrue(config(jwt(#"{"iss":"supabase"}"#)).looksLikeSecretKey)
        XCTAssertTrue(config("eyJhbGciOiJIUzI1NiJ9.!!!.sig").looksLikeSecretKey)
        XCTAssertFalse(config("sb_publishable_abc").looksLikeSecretKey)
    }

    func testReadyURL() {
        XCTAssertEqual(readyConfiguration.apiStatus, .ready(URL(string: "https://example-project.supabase.co/functions/v1/ai-hub-ios")!))
        let withScheme = HubConfiguration(host: "https://example-project.supabase.co/", publishableKey: "k", nativeFunctionName: "ai-hub-ios")
        XCTAssertEqual(withScheme.projectURL?.absoluteString, "https://example-project.supabase.co")
        XCTAssertNil(HubConfiguration(host: "example.com/path", publishableKey: "k", nativeFunctionName: nil).projectURL)
    }

    func testAccountMasking() {
        let account = AccountSummary(userID: UUID(uuidString: "ABCDEF12-0000-0000-0000-000000000000")!, email: "someone@example.com")
        XCTAssertEqual(account.maskedEmail, "so•••••@example.com")
        XCTAssertEqual(account.shortUserID, "abcdef12")
    }
}
