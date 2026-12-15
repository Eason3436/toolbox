import Foundation
import XCTest
@testable import HubKit

// 0.6.0：Agent Registry、自適應時間、時間軸（recorded_at／event_type／revision 摘要）。

final class AgentRegistryTests: XCTestCase {
    func testClaudeFamilySharesOneIdentityButKeepsClient() {
        let cases: [(String, String?)] = [
            ("claude", nil), ("Claude", nil), ("claude_code", "Claude Code"), ("claude-code", "Claude Code"),
            ("cc", "Claude Code"), ("claudecode", "Claude Code"), ("claude_cli", "Claude Code"),
            ("duet", "Duet"), ("Duet", "Duet"), ("claude_chat", "Claude Chat"), ("claude-ai", "Claude Chat"),
            ("claude_mcp", "MCP"),
        ]
        for (raw, client) in cases {
            let identity = AgentIdentity(raw)
            XCTAssertEqual(identity.kind, .claude, raw)
            XCTAssertEqual(identity.displayName, "Claude", raw)
            XCTAssertEqual(identity.client, client, raw)
            XCTAssertEqual(identity.canonicalKey, "claude", raw)
        }
        XCTAssertEqual(AgentIdentity("claude_code").detailedName, "Claude・Claude Code")
        XCTAssertEqual(AgentIdentity("claude").detailedName, "Claude")
    }

    func testOAuthClientsShowBrandNames() {
        XCTAssertEqual(AgentIdentity("chatgpt_oauth_read").displayName, "ChatGPT")
        XCTAssertEqual(AgentIdentity("chatgpt_oauth_read").client, "OAuth・唯讀")
        XCTAssertEqual(AgentIdentity("dot_cloud_oauth_read").displayName, "Dot")
        XCTAssertEqual(AgentIdentity("dot_cloud_oauth_read").client, "雲端・OAuth・唯讀")
        XCTAssertEqual(AgentIdentity("dot_cloud_oauth_read").canonicalKey, AgentIdentity("dot").canonicalKey)
        XCTAssertTrue(AgentIdentity("dot_cloud_oauth_read").showsRawID)
        XCTAssertFalse(AgentIdentity("ChatGPT").showsRawID)
        for (raw, name) in [("codex", "Codex"), ("gemini", "Gemini"), ("muse", "Muse"), ("cue", "Cue"),
                            ("antigravity", "Antigravity"), ("codex_cli", "Codex"), ("muse-v2", "Muse")] {
            XCTAssertEqual(AgentIdentity(raw).displayName, name, raw)
        }
    }

    func testSimilarNamesAreNotMerged() {
        for raw in ["dotnet_helper", "museum", "cueball", "claudette", "openai", "gpt4o-mini-bot", "dot_other",
                    "chatgpt_plus_team", "codexer", "geminiish"] {
            let identity = AgentIdentity(raw)
            XCTAssertEqual(identity.kind, .unknown, raw)
            XCTAssertEqual(identity.displayName, raw.trimmingCharacters(in: .whitespaces), raw)
            XCTAssertEqual(identity.canonicalKey, "id:\(raw.lowercased())", raw)
        }
        XCTAssertNotEqual(AgentIdentity("robot-7").canonicalKey, AgentIdentity("robot-8").canonicalKey)
    }

    func testUnknownAgentUsesRegisteredNameButKeepsID() {
        let identity = AgentIdentity("x_42", registeredName: " 研究助理 ")
        XCTAssertEqual(identity.displayName, "研究助理")
        XCTAssertEqual(identity.raw, "x_42")
        XCTAssertTrue(identity.showsRawID)
        XCTAssertEqual(AgentIdentity("claude", registeredName: "別的名字").displayName, "Claude", "品牌不被登記名稱蓋掉")
        XCTAssertEqual(AgentIdentity("").displayName, "未知")
        XCTAssertEqual(AgentIdentity("user").displayName, "你")
    }

    func testGroupingKeepsEveryMember() {
        let ids = ["duet", "dot_cloud_oauth_read", "claude", "robot", "claude_code", "dot", "chatgpt_oauth_read"]
        let groups = AgentGroup.group(ids) { $0 }
        XCTAssertEqual(groups.map(\.identity.raw), ["claude", "dot", "robot", "chatgpt_oauth_read"], "第一次出現的順序；代表是最短的 ID")
        XCTAssertEqual(groups[0].members, ["duet", "claude", "claude_code"])
        XCTAssertEqual(groups[1].members, ["dot_cloud_oauth_read", "dot"])
        XCTAssertEqual(groups.flatMap(\.members).count, ids.count, "不刪任何連線")
    }

    func testAgentBoardGroupsByBrandWithoutMergingPermissions() {
        let agents = [
            HubAgent(id: "claude", enabled: true, identityScope: .sharedAccount, lastSeen: nil, capabilities: []),
            HubAgent(id: "claude_code", enabled: false, identityScope: .personal, lastSeen: nil, capabilities: []),
            HubAgent(id: "dot_cloud_oauth_read", enabled: true, identityScope: .personal, lastSeen: nil, capabilities: []),
        ]
        let tasks = [
            CollaborationTask(id: "a", title: "A", status: TaskStatus(rawValue: "in_progress"), owner: "duet"),
            CollaborationTask(id: "b", title: "B", status: TaskStatus(rawValue: "in_progress"), owner: "dot"),
            CollaborationTask(id: "c", title: "C", status: TaskStatus(rawValue: "in_progress"), owner: "dotnet_helper"),
        ]
        let board = AgentBoard.build(agents: agents, tasks: tasks)
        XCTAssertEqual(board.rows.map(\.agent), ["claude", "dot_cloud_oauth_read", "dotnet_helper"])
        XCTAssertEqual(board.rows[0].members.map(\.id), ["claude", "claude_code"])
        XCTAssertEqual(board.rows[0].members.map(\.enabled), [true, false], "各連線的啟用狀態各自保留")
        XCTAssertTrue(board.rows[0].anyEnabled)
        XCTAssertEqual(board.rows[0].tasks.map(\.id), ["a"], "Duet 的任務算在 Claude")
        XCTAssertEqual(board.rows[1].tasks.map(\.id), ["b"])
        XCTAssertNil(board.rows[2].registered)
    }
}

final class AdaptiveTimeTests: XCTestCase {
    let taipei = TimeZone(identifier: "Asia/Taipei")!

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = taipei
        return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    func text(_ value: Date, now: Date) -> String {
        AdaptiveTime.string(value, now: now, timeZone: taipei)
    }

    func testAcceptanceExamples() {
        let now = date(2026, 12, 14, 19, 22)
        XCTAssertEqual(text(date(2026, 12, 14, 19, 21, 30), now: now), "剛剛")
        XCTAssertEqual(text(date(2026, 12, 14, 19, 16, 45), now: now), "5 分鐘前")
        XCTAssertEqual(text(date(2026, 12, 14, 18, 23), now: now), "59 分鐘前")
        XCTAssertEqual(text(date(2026, 12, 14, 18, 22), now: now), "下午 6:22")
        XCTAssertEqual(text(date(2026, 12, 14, 8, 3), now: now), "上午 8:03")
        XCTAssertEqual(text(date(2026, 12, 13, 9, 30), now: now), "12 月 13 日 上午 9:30")
        XCTAssertEqual(text(date(2025, 12, 13, 15, 25), now: now), "2025 年 12 月 13 日 下午 3:25")
    }

    func testBoundaries() {
        let now = date(2026, 12, 14, 19, 22)
        XCTAssertEqual(text(now.addingTimeInterval(-59), now: now), "剛剛")
        XCTAssertEqual(text(now.addingTimeInterval(-60), now: now), "1 分鐘前")
        XCTAssertEqual(text(now.addingTimeInterval(-3599), now: now), "59 分鐘前")
        XCTAssertEqual(text(now.addingTimeInterval(-3600), now: now), "下午 6:22")
        XCTAssertEqual(text(now.addingTimeInterval(20), now: now), "剛剛", "伺服器時鐘稍快")
        XCTAssertEqual(text(date(2026, 12, 14, 12, 0), now: now), "下午 12:00")
        XCTAssertEqual(text(date(2026, 12, 14, 0, 5), now: now), "上午 12:05")
    }

    func testMinutesWinOverMidnight() {
        let now = date(2026, 12, 15, 0, 10)
        XCTAssertEqual(text(date(2026, 12, 14, 23, 40), now: now), "30 分鐘前")
        XCTAssertEqual(text(date(2026, 12, 14, 23, 10), now: now), "12 月 14 日 下午 11:10")
        let newYear = date(2027, 1, 1, 0, 5)
        XCTAssertEqual(text(date(2026, 12, 31, 23, 50), now: newYear), "15 分鐘前")
        XCTAssertEqual(text(date(2026, 12, 31, 22, 0), now: newYear), "2026 年 12 月 31 日 下午 10:00")
    }

    func testNextMinuteBoundary() {
        let now = date(2026, 12, 14, 19, 22, 30)
        XCTAssertEqual(AdaptiveTime.nextMinute(after: now), date(2026, 12, 14, 19, 23))
    }
}

final class TimelineEventTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try HubDate.makeDecoder().decode(T.self, from: Data(json.utf8))
    }

    func testRecordedAtAndEventTypeAreRead() throws {
        let detail = try decode(CollaborationTaskDetail.self, """
        {"task": {"id": "t", "title": "通訊中心", "status": "waiting"},
         "timeline": [
           {"revision": 7, "event_type": "update", "actor": "claude", "recorded_at": "2026-12-14 11:20:03.123456+00",
            "checkpoint": {"summary": "完成第二版"}},
           {"revision": 6, "event_type": "handoff", "actor": "dot", "recorded_at": "2026-12-14T10:00:00.5+08:00",
            "assigned_agent": "claude", "checkpoint": {"summary": "完成第一版"}},
           {"revision": 5, "event_type": "update", "actor": "dot", "recorded_at": "2026-12-14T01:00:00Z",
            "checkpoint": {"summary": "完成第一版"}},
           {"revision": 4, "event_type": "claim", "actor": "dot", "recorded_at": "not a date"},
           {"revision": 3, "event_type": "waiting", "actor": "dot", "waiting_reason": "user_confirmation"},
           {"revision": 2, "event_type": "requeue", "actor": "user"},
           {"revision": 1, "event_type": "create", "actor": "muse", "recorded_at": "2026-12-13T00:00:00Z"}
         ]}
        """)
        let timeline = detail.timeline
        XCTAssertEqual(timeline.count, 7)
        XCTAssertEqual(timeline.map(\.revision), [7, 6, 5, 4, 3, 2, 1], "都有版本號時依版本排序，沒時間的不會掉到最後")
        let latest = try XCTUnwrap(timeline.first { $0.revision == 7 })
        XCTAssertNotNil(latest.at, "Postgres 格式＋小數秒＋ +00")
        let expected = ISO8601DateFormatter().date(from: "2026-12-14T11:20:03Z")!.addingTimeInterval(0.123456)
        XCTAssertEqual(try XCTUnwrap(latest.at).timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(latest.eventKind, .progress)
        XCTAssertEqual(latest.summary, "完成第二版", "每一版用自己的摘要")

        let handoff = try XCTUnwrap(timeline.first { $0.revision == 6 })
        XCTAssertEqual(handoff.eventKind, .handoff)
        XCTAssertEqual(handoff.agent, "dot")
        XCTAssertNil(handoff.target, "沒有明確的接手者欄位就不推測（assigned_agent 不算）")
        XCTAssertNotNil(handoff.at)

        XCTAssertNil(timeline.first { $0.revision == 4 }?.at, "無效時間不拿現在時間代替")
        XCTAssertEqual(timeline.first { $0.revision == 4 }?.eventKind, .claimed)
        XCTAssertNil(timeline.first { $0.revision == 3 }?.at)
        XCTAssertEqual(timeline.first { $0.revision == 3 }?.waitingReason, .user)
        XCTAssertEqual(timeline.first { $0.revision == 2 }?.eventKind, .requeue)
        XCTAssertEqual(timeline.first { $0.revision == 1 }?.eventKind, .created)
        XCTAssertEqual(timeline.first { $0.revision == 1 }?.agent, "muse")

        let changed = TaskTimeline.changedSummaries(timeline)
        XCTAssertEqual(changed[latest.id], true)
        XCTAssertEqual(changed[handoff.id], false, "第 6 版的摘要跟第 5 版一樣，不算新成果")
        XCTAssertEqual(changed[timeline.first { $0.revision == 5 }!.id], true)
        XCTAssertEqual(TaskTimeline.handoffEvents(timeline).map(\.revision), [6])
    }

    func testWaitingReasonOnlyFromExplicitFields() {
        XCTAssertNil(WaitingReason(raw: nil))
        XCTAssertNil(WaitingReason(raw: "  "))
        XCTAssertEqual(WaitingReason(raw: "permission"), .resource)
        XCTAssertEqual(WaitingReason(raw: "other_agent"), .agent)
        XCTAssertEqual(WaitingReason(raw: "等外部回覆")?.label, "等待中（等外部回覆）")
    }

    func testEventKindMapping() {
        XCTAssertEqual(TaskEventKind(raw: "handoff_task", status: nil), .handoff)
        XCTAssertEqual(TaskEventKind(raw: "Task-Completed", status: nil), .completed)
        XCTAssertEqual(TaskEventKind(raw: "status_change", status: TaskStatus(rawValue: "completed")), .completed)
        XCTAssertEqual(TaskEventKind(raw: nil, status: TaskStatus(rawValue: "awaiting_confirmation")), .waiting)
        XCTAssertEqual(TaskEventKind(raw: nil, status: nil), .other)
        XCTAssertTrue(TaskEventKind.handoff.isMajor)
        XCTAssertFalse(TaskEventKind.progress.isMajor)
    }

    func testStreamUsesRevisionSummariesAndGroupsOnlySameAgentMinorEvents() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let task = CollaborationTask(id: "t", title: "T", status: TaskStatus(rawValue: "in_progress"))
        let detail = CollaborationTaskDetail(
            task: task, checkpoint: nil,
            timeline: [
                TaskTimelineEntry(id: "5", at: now, agent: "claude", kind: "update", text: "B", revision: 5, summary: "B"),
                TaskTimelineEntry(id: "4", at: now.addingTimeInterval(-10), agent: "claude", kind: "update", text: "A", revision: 4, summary: "A"),
                TaskTimelineEntry(id: "3", at: now.addingTimeInterval(-20), agent: "claude", kind: "update", text: "A", revision: 3, summary: "A"),
                TaskTimelineEntry(id: "2", at: now.addingTimeInterval(-30), agent: "muse", kind: "update", text: "M", revision: 2, summary: "M"),
                TaskTimelineEntry(id: "1", at: now.addingTimeInterval(-40), agent: "muse", kind: "create", text: "建立", revision: 1),
            ],
            handoffs: []
        )
        let events = CollaborationStream.events(from: [detail])
        XCTAssertEqual(events.map(\.text), ["B", "更新進度", "A", "M", "建立"], "第 4 版摘要沒變，不把舊摘要當成果")
        XCTAssertEqual(events.map(\.revision), [5, 4, 3, 2, 1])
        let groups = CollaborationStream.grouped(events)
        XCTAssertEqual(groups.map(\.events.count), [3, 1, 1], "同任務同 Agent 的一般事件收成一組；不同 Agent、建立事件各自一列")
        XCTAssertEqual(groups[0].lead.revision, 5)
    }

    func testHandoffOnlyInTimelineIsMarkedAsTimelineSource() {
        let detail = CollaborationTaskDetail(
            task: CollaborationTask(id: "t", title: "T", status: TaskStatus(rawValue: "in_progress")), checkpoint: nil,
            timeline: [TaskTimelineEntry(id: "1", at: Date(), agent: "dot", kind: "handoff", text: "交接任務")],
            handoffs: []
        )
        let events = CollaborationStream.events(from: [detail])
        XCTAssertEqual(events.first?.source, .timeline)
        XCTAssertNil(events.first?.target)
    }
}

final class ManagedAgentGroupingTests: XCTestCase {
    func testManagedAgentsGroupAndKeepDisplayName() throws {
        let json = """
        {"agents": [
          {"id": "claude", "enabled": true, "identity_scope": "shared_account", "manageable": true},
          {"id": "claude_code", "enabled": false, "manageable": false, "display_name": "Claude Code"},
          {"id": "duet", "enabled": true, "manageable": false},
          {"id": "x_42", "enabled": true, "name": "研究助理"}
        ]}
        """
        let response = try HubDate.makeDecoder().decode(AgentsResponse.self, from: Data(json.utf8))
        let groups = AgentGroup.group(response.agents, id: \.id)
        XCTAssertEqual(groups.map(\.id), ["claude", "id:x_42"])
        XCTAssertEqual(groups[0].members.map(\.id), ["claude", "claude_code", "duet"])
        XCTAssertEqual(groups[0].members.map(\.enabled), [true, false, true])
        XCTAssertEqual(response.agents[3].displayName, "研究助理")
        XCTAssertEqual(AgentIdentity("x_42", registeredName: response.agents[3].displayName).displayName, "研究助理")
    }
}

final class WorkspaceContinuationTests: XCTestCase {
    private func detail(_ json: String) throws -> WorkspaceDetail {
        try HubDate.makeDecoder().decode(WorkspaceDetail.self, from: Data(json.utf8))
    }

    func testPromptHasNoSecretsAndUsesLatestRevision() throws {
        let value = try detail("""
        {"workspace": {"id": "2b475e8c-637c-48d1-9e4f-3f575c50e579", "title": "三方接力", "visibility": "private", "sync_mode": "manual"},
         "versions": [
           {"revision": 3, "actor": "muse", "parent_revision": 2, "created_at": "2026-12-14T10:00:00Z", "summary": "Muse 補完第三段"},
           {"revision": 2, "actor": "claude", "parent_revision": 1},
           {"revision": 1, "actor": "dot"}
         ],
         "version": {"revision": 3, "actor": "muse", "created_at": "2026-12-14T10:00:00Z",
                     "snapshot": {"draft": "…", "summary": "三段都完成", "next_steps": ["校稿", {"text": "加結論"}], "requirements": [], "sources": []}}}
        """)
        let continuation = WorkspaceContinuation(detail: value)
        XCTAssertEqual(continuation.latestRevision, 3)
        XCTAssertEqual(continuation.lastAgent, "muse")
        XCTAssertEqual(continuation.summary, "三段都完成")
        XCTAssertEqual(continuation.nextSteps.count, 2)
        let prompt = continuation.prompt(lastAgentName: "Muse")
        XCTAssertTrue(prompt.contains("2b475e8c-637c-48d1-9e4f-3f575c50e579"))
        XCTAssertTrue(prompt.contains("resume_workspace"))
        XCTAssertTrue(prompt.contains("expected_revision"))
        XCTAssertTrue(prompt.contains("request_key"))
        XCTAssertTrue(prompt.contains("第 3 版"))
        XCTAssertTrue(prompt.contains("只有我明確同意時才保存"))
        for secret in ["token", "Bearer", "apikey", "api_key", "password", "eyJ"] {
            XCTAssertFalse(prompt.localizedCaseInsensitiveContains(secret), secret)
        }
    }

    func testHistoryVersionIsNotTreatedAsCurrent() throws {
        let value = try detail("""
        {"workspace": {"id": "2b475e8c-637c-48d1-9e4f-3f575c50e579", "title": "T", "visibility": "private", "sync_mode": "milestone"},
         "versions": [{"revision": 3, "actor": "muse", "summary": "最新"}, {"revision": 1, "actor": "dot"}],
         "version": {"revision": 1, "actor": "dot", "snapshot": {"summary": "舊的", "next_steps": ["舊待辦"]}}}
        """)
        let continuation = WorkspaceContinuation(detail: value)
        XCTAssertEqual(continuation.lastAgent, "muse")
        XCTAssertEqual(continuation.summary, "最新")
        XCTAssertTrue(continuation.nextSteps.isEmpty, "看歷史版本時不把舊的待辦當成目前進度")
    }

    func testTaskLinksUseExplicitWorkspaceIDOnly() {
        let id = UUID(uuidString: "2b475e8c-637c-48d1-9e4f-3f575c50e579")!
        let tasks = [
            CollaborationTask(id: "a", title: "A", status: TaskStatus(rawValue: "in_progress"), workspaceID: "2B475E8C-637C-48D1-9E4F-3F575C50E579"),
            CollaborationTask(id: "b", title: "B", status: TaskStatus(rawValue: "in_progress"), workspaceID: "other"),
            CollaborationTask(id: "c", title: "三方接力", status: TaskStatus(rawValue: "in_progress")),
            CollaborationTask(id: "a", title: "A", status: TaskStatus(rawValue: "in_progress"), workspaceID: id.uuidString),
        ]
        XCTAssertEqual(WorkspaceTaskLinks.tasks(for: id, in: tasks).map(\.id), ["a"])
    }
}
