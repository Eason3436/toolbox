import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 0.5.0 的八項元件：圖譜來源、記憶面板、收件匣看板、Agent 看板、交接、檢查點線圖、協作動態、核准要求。
final class AgentComponentsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try HubDate.makeDecoder().decode(T.self, from: Data(json.utf8))
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func task(_ id: String, _ status: String, owner: String? = nil, updated: TimeInterval = 0, due: TimeInterval? = nil,
                      handoff: TaskHandoffState? = nil) -> CollaborationTask {
        CollaborationTask(
            id: id, title: id, status: TaskStatus(rawValue: status), revision: 1, dueAt: due.map { now.addingTimeInterval($0) },
            owner: owner, handoff: handoff, updatedAt: now.addingTimeInterval(updated)
        )
    }

    // MARK: - Memory Graph

    func testGraphNodeProvenanceOnlyWhenServerProvidesIt() throws {
        let graph = try decode(MemoryGraph.self, """
        {"nodes": [
          {"id": "m1", "title": "有來源", "source_url": "https://www.notion.so/page", "source_title": "首頁",
           "updated_by": "dot", "via": "save_memory", "use_count": 7, "last_used_at": "2026-12-13T10:00:00Z"},
          {"id": "m2", "title": "什麼都沒有"},
          {"id": "m3", "title": "壞連結", "source_url": "javascript:alert(1)"}
        ],
         "links": [
          {"source": "m1", "target": "m2", "relation": "references"},
          {"source": "m2", "target": "m3", "relation": "related"},
          {"source": "m1", "target": "m3", "relation": "supersedes"}
        ]}
        """)
        let first = try XCTUnwrap(graph.node(id: "m1"))
        XCTAssertEqual(first.source?.url?.host, "www.notion.so")
        XCTAssertEqual(first.source?.title, "首頁")
        XCTAssertEqual(first.author, "dot")
        XCTAssertEqual(first.tool, "save_memory")
        XCTAssertEqual(first.useCount, 7)
        XCTAssertNotNil(first.lastUsedAt)
        XCTAssertTrue(first.hasProvenance)

        let empty = try XCTUnwrap(graph.node(id: "m2"))
        XCTAssertNil(empty.source)
        XCTAssertNil(empty.author)
        XCTAssertNil(empty.tool)
        XCTAssertFalse(empty.hasProvenance)

        // 不安全的連結不當成來源網址
        XCTAssertNil(graph.node(id: "m3")?.source?.url)
    }

    func testRelationFilterKeepsNodesAndCountsPerMemory() throws {
        let graph = MemoryGraph(
            nodes: ["a", "b", "c"].map { MemoryGraphNode(id: $0, title: $0, visibility: .shared, scope: "s") },
            groups: [],
            links: [
                MemoryLink(source: "a", target: "b", relation: .references),
                MemoryLink(source: "a", target: "c", relation: .related),
                MemoryLink(source: "b", target: "a", relation: .references),
                MemoryLink(source: "c", target: "b", relation: .other("mentions")),
            ],
            total: 3, truncated: false, includePrivate: false
        )
        XCTAssertEqual(graph.relationKinds.map(\.rawValue), ["related", "references", "mentions"])

        let onlyReferences = graph.keepingRelations(["references"])
        XCTAssertEqual(onlyReferences.nodes.count, 3, "篩選關聯不能把節點拿掉")
        XCTAssertEqual(onlyReferences.links.count, 2)
        XCTAssertEqual(graph.keepingRelations(nil).links.count, 4)
        XCTAssertEqual(graph.keepingRelations([]).links.count, 0)

        let counts = graph.relationCounts(for: "a")
        XCTAssertEqual(counts.map(\.relation.rawValue), ["references", "related"])
        XCTAssertEqual(counts.map(\.count), [2, 1])
        XCTAssertTrue(graph.relationCounts(for: "zzz").isEmpty)
    }

    // MARK: - Memory Panel

    func testPanelGroupsByServerOrderThenUnknownScopesThenUnscoped() {
        func record(_ id: String, scope: String?, hoursAgo: Double?) -> MemoryRecord {
            MemoryRecord(id: id, title: id, visibility: .personal, scope: scope, revision: 1, updatedAt: hoursAgo.map { now.addingTimeInterval(-$0 * 3600) })
        }
        let records = [
            record("s1", scope: "study", hoursAgo: 5),
            record("w1", scope: "workflow", hoursAgo: 1),
            record("s2", scope: "study", hoursAgo: 1),
            record("x1", scope: "zeta", hoursAgo: nil),
            record("n1", scope: nil, hoursAgo: 2),
            record("s2", scope: "study", hoursAgo: 1),
        ]
        let groups = [MemoryScopeGroup(scope: "workflow", title: "工作流程", count: 9), MemoryScopeGroup(scope: "study", count: 2), MemoryScopeGroup(scope: "empty", count: 0)]
        let sections = MemoryPanel.sections(records, groups: groups) { scope in scope == "workflow" ? "工作流程" : scope }

        XCTAssertEqual(sections.map(\.scope), ["workflow", "study", "zeta", nil])
        XCTAssertEqual(sections.map(\.title), ["工作流程", "study", "zeta", "未分類"])
        XCTAssertEqual(sections[1].memories.map(\.id), ["s2", "s1"], "分組內新的在前、重複的只算一次")
        XCTAssertEqual(sections[0].serverCount, 9)
        XCTAssertTrue(sections[0].hasMoreOnServer)
        XCTAssertFalse(sections[1].hasMoreOnServer)
        XCTAssertNil(sections[2].serverCount)

        let chips = MemoryPanel.chips(groups: groups, loaded: records)
        XCTAssertEqual(chips.map(\.scope), ["workflow", "study", "empty", "zeta"])
    }

    // MARK: - Agent Inbox（看板）

    func testBoardColumnsFollowTaskCenterSections() {
        let tasks = [
            task("p", "pending", due: 3600),
            task("i", "in_progress", owner: "claude", updated: -10),
            task("b", "blocked", owner: "muse", updated: -5),
            task("w", "awaiting_confirmation", owner: "codex"),
            task("c", "completed", owner: "dot"),
            task("f", "failed", owner: "dot"),
            task("i", "in_progress", owner: "claude"),
        ]
        let columns = TaskBoard.columns(tasks)
        XCTAssertEqual(columns.map(\.column), [.unclaimed, .active, .waiting, .done, .stopped])
        XCTAssertEqual(columns[1].tasks.map(\.id), ["b", "i"], "同一欄依更新時間新的在前，重複的只算一次")

        // 空的欄位：前四欄一定顯示，失敗／其他沒有就不顯示
        let onlyPending = TaskBoard.columns([task("p", "pending")])
        XCTAssertEqual(onlyPending.map(\.column), [.unclaimed, .active, .waiting, .done])
        XCTAssertEqual(TaskBoardColumn.column(for: TaskStatus(rawValue: "weird")), .other)
    }

    // MARK: - Agent Board

    func testAgentBoardUsesRegisteredAgentsWithoutGuessingPresence() {
        let agents = [
            HubAgent(id: "dot", enabled: true, identityScope: .personal, lastSeen: nil, capabilities: []),
            HubAgent(id: "claude", enabled: true, identityScope: .sharedAccount, lastSeen: nil, capabilities: []),
            HubAgent(id: "codex", enabled: false, identityScope: .personal, lastSeen: nil, capabilities: []),
        ]
        let tasks = [
            task("t1", "in_progress", owner: "Claude", updated: -60),
            task("t2", "awaiting_confirmation", owner: "codex"),
            task("t3", "completed", owner: "dot_cloud_oauth_read", updated: -10),
            task("t4", "pending"),
            task("t5", "in_progress", owner: "gemini"),
            task("t6", "pending", owner: nil, handoff: TaskHandoffState(status: "pending", toAgent: "claude", fromAgent: "dot")),
            task("t7", "in_progress", owner: "codex", handoff: TaskHandoffState(status: "pending", toAgent: "codex", fromAgent: "claude")),
            task("t8", "in_progress", owner: "dot", handoff: TaskHandoffState(status: "accepted", toAgent: "claude", fromAgent: "dot")),
        ]
        let board = AgentBoard.build(agents: agents, tasks: tasks)

        XCTAssertEqual(board.rows.map(\.agent), ["dot", "claude", "codex", "gemini"], "登記的 Agent 依原順序，沒登記的排後面")
        XCTAssertEqual(board.taskCount, 8)
        XCTAssertEqual(board.unassigned.map(\.id), ["t4", "t6"])

        let dot = board.rows[0]
        XCTAssertEqual(dot.tasks.map(\.id).sorted(), ["t3", "t8"], "dot_cloud_oauth_read 只對到唯一的 Dot")
        XCTAssertEqual(dot.count(.done), 1)
        XCTAssertEqual(dot.lastTaskActivity, now.addingTimeInterval(0))

        let claude = board.rows[1]
        XCTAssertEqual(claude.tasks.map(\.id), ["t1"], "大小寫不同也算同一個")
        XCTAssertEqual(claude.incomingHandoffs.map(\.id), ["t6"], "已接受的交接不算待接手")

        let codex = board.rows[2]
        XCTAssertEqual(codex.openTasks.map(\.id).sorted(), ["t2", "t7"])
        XCTAssertTrue(codex.incomingHandoffs.isEmpty, "負責人已經是接手者時不重複列")
        XCTAssertFalse(codex.registered?.enabled ?? true)

        XCTAssertNil(board.rows[3].registered, "只出現在任務上的 Agent 標成沒登記")
    }

    func testAgentMatchingIsAmbiguousWithTwoOfTheSameKind() {
        let agents = [
            HubAgent(id: "dot", enabled: true, identityScope: .personal, lastSeen: nil, capabilities: []),
            HubAgent(id: "dot_cloud", enabled: true, identityScope: .personal, lastSeen: nil, capabilities: []),
        ]
        XCTAssertEqual(AgentBoard.matchingAgent("DOT", in: agents)?.id, "dot")
        XCTAssertNil(AgentBoard.matchingAgent("dot_other", in: agents), "同種類有兩個登記時不猜")
        XCTAssertNil(AgentBoard.matchingAgent("  ", in: agents))
        XCTAssertNil(AgentBoard.matchingAgent("user", in: [HubAgent(id: "owner", enabled: true, identityScope: .personal, lastSeen: nil, capabilities: [])]))
    }

    // MARK: - Agent Handoff

    func testHandoffCarriedDataAndLostItems() throws {
        let detail = try decode(CollaborationTaskDetail.self, """
        {"task": {"id": "t", "title": "交接", "status": "in_progress"},
         "handoffs": [
          {"id": "h2", "from_agent": "claude", "to_agent": "codex", "created_at": "2026-12-13T10:00:00Z", "status": "pending",
           "note": "請接手第一段",
           "items": [
             {"kind": "file", "title": "outline.md", "url": "https://example.com/outline"},
             {"type": "decision", "text": "用條列"},
             {"kind": "source", "title": "壞連結", "url": "file:///etc/passwd"},
             {"kind": "fact", "text": "使用者偏好繁中", "lost": true, "reason": "私人記憶不能轉傳"}
           ],
           "next_steps": ["寫第一段"],
           "checkpoint": {"summary": "大綱完成", "next_steps": ["寫第一段"], "revision": 3}},
          {"id": "h1", "from_agent": "dot", "to_agent": "claude", "created_at": "2026-12-12T10:00:00Z", "status": "accepted",
           "payload": {"resources": [{"title": "講義", "url": "https://example.com/a"}], "lost_items": ["舊草稿"]}},
          {"id": "h0", "from_agent": "muse", "to_agent": "dot", "created_at": "2026-12-11T10:00:00Z", "context": "最早的交接"}
         ]}
        """)
        XCTAssertEqual(detail.handoffs.map(\.id), ["h2", "h1", "h0"])

        let latest = detail.handoffs[0]
        XCTAssertTrue(latest.hasCarriedData)
        XCTAssertFalse(latest.isSettled)
        XCTAssertEqual(latest.items.map(\.kind), [.file, .decision, .source, .fact, .step])
        XCTAssertEqual(latest.items[0].url?.host, "example.com")
        XCTAssertNil(latest.items[2].url, "只接受 http／https 連結")
        XCTAssertEqual(latest.lostItems.map(\.text), ["使用者偏好繁中"])
        XCTAssertEqual(latest.lostItems.first?.lostReason, "私人記憶不能轉傳")
        XCTAssertEqual(latest.carriedItems.count, 4)
        XCTAssertEqual(latest.checkpoint?.summary, "大綱完成")
        XCTAssertEqual(latest.checkpoint?.revision, 3)

        let middle = detail.handoffs[1]
        XCTAssertTrue(middle.isSettled)
        XCTAssertEqual(middle.items.map(\.kind), [.source, .other])
        XCTAssertEqual(middle.lostItems.map(\.text), ["舊草稿"])
        XCTAssertNil(middle.checkpoint)

        let oldest = detail.handoffs[2]
        XCTAssertEqual(oldest.note, "最早的交接")
        XCTAssertFalse(oldest.hasCarriedData, "沒附資料就是沒有，不拿目前的 checkpoint 冒充")

        XCTAssertEqual(HandoffRelay.chain(detail.handoffs), ["muse", "dot", "claude", "codex"])
        XCTAssertEqual(HandoffRelay.chain([]), [])
    }

    func testHandoffWithOnlyItemsIsKept() throws {
        let detail = try decode(CollaborationTaskDetail.self, """
        {"task": {"id": "t", "status": "pending"}, "handoffs": [{"items": ["只有一項"]}, {"id": "empty"}]}
        """)
        XCTAssertEqual(detail.handoffs.count, 1)
        XCTAssertEqual(detail.handoffs.first?.items.first?.kind, .other)
    }

    // MARK: - Agent Checkpoints

    func testCheckpointHistoryOnlyWhenProvided() throws {
        let without = try decode(CollaborationTaskDetail.self, """
        {"task": {"id": "t", "status": "pending"}, "checkpoint": {"summary": "最新"}}
        """)
        XCTAssertNil(without.checkpointHistory, "沒有這個欄位＝伺服器沒提供歷史，不是沒有歷史")

        let with = try decode(CollaborationTaskDetail.self, """
        {"task": {"id": "t", "status": "pending"},
         "checkpoint_history": [
           {"revision": 1, "summary": "第一版", "saved_at": "2026-12-10T00:00:00Z", "agent": "dot"},
           {"revision": 3, "summary": "第三版", "agent": "claude"},
           {"revision": 2, "snapshot": {"summary": "第二版", "next_steps": ["下一步"]}},
           {}
         ]}
        """)
        XCTAssertEqual(with.checkpointHistory?.map(\.revision), [3, 2, 1])
        XCTAssertEqual(with.checkpointHistory?[1].summary, "第二版")
        XCTAssertEqual(with.checkpointHistory?.last?.agent, "dot")

        let empty = try decode(CollaborationTaskDetail.self, """
        {"task": {"id": "t", "status": "pending"}, "checkpoints": []}
        """)
        XCTAssertEqual(empty.checkpointHistory, [])
    }

    func testLineageWithoutParentsIsAStraightLine() {
        let lineage = CheckpointLineage([.init(revision: 1, parent: nil), .init(revision: 3, parent: nil), .init(revision: 2, parent: nil)])
        XCTAssertFalse(lineage.hasExplicitParents)
        XCTAssertFalse(lineage.hasBranches)
        XCTAssertEqual(lineage.entries.map(\.revision), [3, 2, 1])
        XCTAssertEqual(lineage.entries.map(\.lane), [0, 0, 0])
        XCTAssertEqual(lineage.head, 3)
        XCTAssertEqual(lineage.entries.first?.lanesAbove, [])
        XCTAssertEqual(lineage.entries.last?.lanesBelow, [])
        XCTAssertEqual(lineage.comparisonBase(for: 3), 2)
        XCTAssertNil(lineage.comparisonBase(for: 1))
        XCTAssertEqual(CheckpointLineage([]).laneCount, 0)
    }

    func testLineageDrawsBranchesOnlyFromServerParents() {
        // 1 ← 2 ← 4（主線，最新是 4）；1 ← 3（分支）；5 的上一版不在清單裡。
        let lineage = CheckpointLineage([
            .init(revision: 1, parent: nil),
            .init(revision: 2, parent: 1),
            .init(revision: 3, parent: 1),
            .init(revision: 4, parent: 2),
        ])
        XCTAssertTrue(lineage.hasExplicitParents)
        XCTAssertTrue(lineage.hasBranches)
        XCTAssertEqual(lineage.laneCount, 2)

        let four = lineage.entry(4)!, three = lineage.entry(3)!, two = lineage.entry(2)!, one = lineage.entry(1)!
        XCTAssertEqual(four.lane, 0)
        XCTAssertTrue(four.isOnHeadPath)
        XCTAssertEqual(three.lane, 1)
        XCTAssertFalse(three.isOnHeadPath)
        XCTAssertEqual(three.lanesAbove, [0])
        XCTAssertEqual(three.lanesBelow, [0, 1])
        XCTAssertEqual(two.lane, 0)
        XCTAssertTrue(two.isOnHeadPath)
        XCTAssertEqual(one.lane, 0)
        XCTAssertTrue(one.isBranchPoint)
        XCTAssertEqual(one.joiningLanes, [1])
        XCTAssertEqual(one.lanesBelow, [])
        XCTAssertEqual(lineage.comparisonBase(for: 3), 1, "有上一版就跟上一版比")
        XCTAssertEqual(lineage.comparisonBase(for: 4), 2)

        let truncated = CheckpointLineage([.init(revision: 9, parent: 8), .init(revision: 7, parent: nil)])
        XCTAssertTrue(truncated.entry(9)!.parentIsMissing)
        XCTAssertFalse(truncated.entry(7)!.parentIsMissing)
        XCTAssertEqual(truncated.laneCount, 1)
        XCTAssertEqual(truncated.comparisonBase(for: 9), 7)
    }

    func testWorkspaceVersionsBuildLineage() {
        let lineage = CheckpointLineage(workspaceVersions: [
            VersionSummary(revision: 2, actor: "dot", parentRevision: 1, createdAt: nil, summary: nil),
            VersionSummary(revision: 1, actor: "dot", parentRevision: nil, createdAt: nil, summary: nil),
        ])
        XCTAssertEqual(lineage.entries.map(\.revision), [2, 1])
        XCTAssertFalse(lineage.hasBranches)
    }

    // MARK: - Collaboration Stream

    func testStreamMergesTimelinesAndHandoffsNewestFirst() {
        let base = now
        let first = CollaborationTaskDetail(
            task: task("a", "awaiting_confirmation", owner: "codex"),
            checkpoint: nil,
            timeline: [
                TaskTimelineEntry(id: "1", at: base.addingTimeInterval(-300), agent: "claude", kind: "create", text: "建立"),
                TaskTimelineEntry(id: "2", at: base.addingTimeInterval(-100), agent: "claude", kind: "handoff", text: "交接（時間軸）"),
                TaskTimelineEntry(id: "3", at: nil, agent: "codex", kind: nil, text: "沒時間"),
                TaskTimelineEntry(id: "4", at: base.addingTimeInterval(-50), agent: "codex", kind: "whatever", text: "狀態", status: TaskStatus(rawValue: "waiting")),
            ],
            handoffs: [TaskHandoff(id: "h", from: "claude", to: "codex", at: base.addingTimeInterval(-102), note: "請接手")]
        )
        let second = CollaborationTaskDetail(
            task: task("b", "in_progress", owner: "dot"),
            checkpoint: nil,
            timeline: [TaskTimelineEntry(id: "1", at: base.addingTimeInterval(-10), agent: "dot", kind: "progress", text: "進度")],
            handoffs: []
        )
        let events = CollaborationStream.events(from: [first, second, first])
        XCTAssertEqual(events.map(\.text), ["進度", "狀態", "請接手", "建立", "沒時間"], "時間軸上重複的交接只留交接紀錄")
        XCTAssertEqual(events.map(\.kind), [.progress, .waiting, .handoff, .created, .other], "認不得的事件種類用狀態推（waiting→等待中）")
        XCTAssertEqual(Set(events.map(\.id)).count, events.count)
        XCTAssertEqual(events[2].target, "codex")
        XCTAssertTrue(events[1].taskNeedsUser)
        XCTAssertFalse(events[0].taskNeedsUser)

        XCTAssertEqual(CollaborationStream.agents(in: events), ["Claude", "Codex", "Dot"])
        XCTAssertEqual(CollaborationStream.filter(events, agent: "Codex").map(\.text), ["狀態", "請接手", "沒時間"], "接手者也算")
        XCTAssertEqual(CollaborationStream.filter(events, agent: nil).count, events.count)
    }

    func testStreamKeepsTimelineHandoffFromAnotherAgent() {
        let detail = CollaborationTaskDetail(
            task: task("a", "in_progress"),
            checkpoint: nil,
            timeline: [TaskTimelineEntry(id: "1", at: now, agent: "muse", kind: "handoff", text: "另一次交接")],
            handoffs: [TaskHandoff(id: "h", from: "claude", to: "codex", at: now)]
        )
        XCTAssertEqual(CollaborationStream.events(from: [detail]).count, 2)
    }

    func testRecentTasksPicksNewestUnique() {
        let tasks = [task("old", "pending", updated: -500), task("new", "pending", updated: -1), task("mid", "pending", updated: -50), task("new", "pending")]
        XCTAssertEqual(CollaborationStream.recentTasks(tasks, limit: 2).map(\.id), ["new", "mid"])
        XCTAssertEqual(CollaborationStream.recentTasks(tasks, limit: 0).count, 0)
    }

    // MARK: - Permission Request

    func testOverviewWithoutPermissionFieldIsNil() throws {
        let overview = try decode(OverviewResponse.self, """
        {"captured_at": "2026-12-13T10:00:00Z", "workspaces": [], "tasks": [], "agents": []}
        """)
        XCTAssertNil(overview.permissionRequests, "伺服器沒給這個欄位＝沒提供這項功能")
        XCTAssertEqual(overview.skippedItemCount, 0)
    }

    func testOverviewPermissionRequestsAreReadOnlyData() throws {
        let overview = try decode(OverviewResponse.self, """
        {"workspaces": [], "approval_requests": [
          {"id": "r1", "agent": "codex", "action": "save_memory", "target": {"title": "週末讀書節奏"}, "risk": "high",
           "scope": "once", "reason": "要更新記憶", "preview": "新增一行", "status": "pending",
           "requested_at": "2026-12-13T10:00:00Z", "expires_at": "2026-12-13T11:00:00Z"},
          {"id": "r2", "agent": "dot", "capability": "read_workspace", "risk": "read", "status": "approved", "scope": "forever"},
          {"id": "r3", "action": "x", "risk": "?", "status": "zzz", "scope": "weekly"},
          {"no_action": true}
        ]}
        """)
        let requests = try XCTUnwrap(overview.permissionRequests)
        XCTAssertEqual(requests.map(\.id), ["r1", "r2", "r3"])
        XCTAssertEqual(overview.skippedItemCount, 1)

        let first = requests[0]
        XCTAssertEqual(first.agent, "codex")
        XCTAssertEqual(first.target, "週末讀書節奏")
        XCTAssertEqual(first.risk, .destructive)
        XCTAssertEqual(first.scope, .once)
        XCTAssertTrue(first.state.isPending)
        XCTAssertEqual(first.preview, "新增一行")
        XCTAssertFalse(first.isExpired(at: Date(timeIntervalSince1970: 0)))
        XCTAssertTrue(first.isExpired(at: Date.distantFuture))

        XCTAssertEqual(requests[1].action, "read_workspace")
        XCTAssertEqual(requests[1].risk, .safe)
        XCTAssertEqual(requests[1].state, .approved)
        XCTAssertEqual(requests[1].scope, .always)

        XCTAssertEqual(requests[2].risk, .unknown("?"))
        XCTAssertEqual(requests[2].state, .unknown("zzz"))
        XCTAssertEqual(requests[2].scope, .unknown("weekly"))

        let empty = try decode(OverviewResponse.self, """
        {"workspaces": [], "permission_requests": []}
        """)
        XCTAssertEqual(empty.permissionRequests, [])
    }

    // MARK: - 存檔點差異

    func testCheckpointDiffBetweenRevisions() {
        let old = TaskCheckpoint(
            summary: "讀完第一章",
            completedSteps: [TaskChecklistItem(text: "讀第一章")],
            decisions: [TaskDecision(text: "用表格整理")],
            nextSteps: [TaskChecklistItem(text: "讀第二章"), TaskChecklistItem(text: "寫心得 ")],
            revision: 2
        )
        let new = TaskCheckpoint(
            summary: "讀完第二章",
            completedSteps: [TaskChecklistItem(text: "讀第一章"), TaskChecklistItem(text: "讀第二章")],
            decisions: [TaskDecision(text: "用表格整理"), TaskDecision(text: "心得 300 字")],
            resources: [TaskResource(title: "講義")],
            nextSteps: [TaskChecklistItem(text: "寫心得"), TaskChecklistItem(text: "交給老師")],
            revision: 3
        )
        let diff = CheckpointDiff(from: old, to: new)
        XCTAssertFalse(diff.isFirst)
        XCTAssertTrue(diff.summaryChanged)
        XCTAssertEqual(diff.newlyCompleted, ["讀第二章"])
        XCTAssertEqual(diff.addedNextSteps, ["交給老師"], "前後空白不同算同一項")
        XCTAssertEqual(diff.removedNextSteps, ["讀第二章"])
        XCTAssertEqual(diff.finishedNextSteps, ["讀第二章"])
        XCTAssertEqual(diff.droppedNextSteps, [])
        XCTAssertEqual(diff.addedDecisions, ["心得 300 字"])
        XCTAssertEqual(diff.addedResources, ["講義"])
        XCTAssertFalse(diff.isEmpty)

        let same = CheckpointDiff(from: new, to: new)
        XCTAssertTrue(same.isEmpty)

        let first = CheckpointDiff(from: nil, to: old)
        XCTAssertTrue(first.isFirst)
        XCTAssertFalse(first.summaryChanged, "第一個存檔點不算摘要改變")
        XCTAssertEqual(first.newlyCompleted, ["讀第一章"])
        XCTAssertEqual(first.removedNextSteps, [])
    }

    func testCheckpointPreviousLookup() {
        let v1 = TaskCheckpoint(summary: "一", revision: 1)
        let v3 = TaskCheckpoint(summary: "三", revision: 3)
        let v4 = TaskCheckpoint(summary: "四", revision: 4)
        let history = [v4, v3, v1]
        XCTAssertEqual(CheckpointDiff.previous(of: v4, in: history), v3)
        XCTAssertEqual(CheckpointDiff.previous(of: v3, in: history), v1, "中間缺版本就找比它小的最大版本")
        XCTAssertNil(CheckpointDiff.previous(of: v1, in: history))

        let a = TaskCheckpoint(summary: "a")
        let b = TaskCheckpoint(summary: "b")
        XCTAssertEqual(CheckpointDiff.previous(of: a, in: [a, b]), b, "沒有版本號就用清單的下一個")
        XCTAssertNil(CheckpointDiff.previous(of: b, in: [a, b]))
    }
}
