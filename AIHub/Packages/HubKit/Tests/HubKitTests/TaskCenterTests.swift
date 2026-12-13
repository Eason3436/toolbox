import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class TaskCenterDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try HubDate.makeDecoder().decode(T.self, from: Data(json.utf8))
    }

    func testListResponse() throws {
        let list = try decode(CollaborationTaskList.self, """
        {
          "tasks": [
            {"id": "t-1", "title": "整理講義", "status": "waiting", "revision": 5, "category": "school",
             "due_at": "2026-12-14T09:00:00+08:00", "assigned_agent": "claude", "discovered_by": "dot",
             "progress": {"completed": 2, "total": 5}, "handoff_status": "handed_off", "handed_off_to": "claude",
             "submission_status": "not_submitted", "workspace_id": "6F1D2B9C-0A4E-4C55-9D7E-1A2B3C4D5E6F"},
            {"id": "t-2", "title": "", "status": "in_progress", "progress": 40},
            {"id": "t-3", "title": "完成", "status": "completed", "progress": 0.5, "can_requeue": false, "revision": 1},
            {"title": "沒有 id"}
          ],
          "total": 42,
          "next_offset": 30
        }
        """)
        XCTAssertEqual(list.tasks.map(\.id), ["t-1", "t-2", "t-3"])
        XCTAssertEqual(list.skippedItemCount, 1)
        XCTAssertEqual(list.total, 42)
        XCTAssertEqual(list.nextOffset, 30)

        let first = list.tasks[0]
        XCTAssertEqual(first.status.kind, .waiting)
        XCTAssertEqual(first.status.label, "等待確認")
        XCTAssertEqual(first.owner, "claude")
        XCTAssertEqual(first.discoverer, "dot")
        XCTAssertEqual(first.progress?.displayFraction, 0.4)
        XCTAssertEqual(first.handoff?.toAgent, "claude")
        XCTAssertEqual(first.submission?.kind, .notSubmitted)
        XCTAssertTrue(first.isRequeueable, "等待中、有版本號就能重新開放")

        XCTAssertEqual(list.tasks[1].displayTitle, "未命名任務")
        XCTAssertEqual(list.tasks[1].progress?.displayFraction, 0.4, "大於 1 的是百分比")
        XCTAssertNil(list.tasks[1].dueAt, "沒有截止日就是 nil")
        XCTAssertFalse(list.tasks[1].isRequeueable)
        XCTAssertFalse(list.tasks[2].isRequeueable, "伺服器說不行就不行")

        let waitingButBlocked = CollaborationTask(id: "w", title: "", status: TaskStatus(rawValue: "waiting"), revision: 2, canRequeue: false)
        XCTAssertFalse(waitingButBlocked.isRequeueable)
        let notWaiting = CollaborationTask(id: "p", title: "", status: TaskStatus(rawValue: "in_progress"), revision: 2, canRequeue: true)
        XCTAssertFalse(notWaiting.isRequeueable, "只有等待中的任務能重新開放")
        let noRevision = CollaborationTask(id: "n", title: "", status: TaskStatus(rawValue: "waiting"))
        XCTAssertFalse(noRevision.isRequeueable, "沒有版本號無法安全送出")
    }

    func testDetailWithPartialCheckpoint() throws {
        let detail = try decode(CollaborationTaskDetail.self, """
        {
          "task": {"id": "t-1", "title": "整理講義", "status": "waiting", "revision": 5, "description": "幫我整理第三章講義"},
          "checkpoint": {
            "summary": "整理到第二節",
            "completed_steps": ["讀完課本", {"text": "列出重點", "agent": "claude", "at": "2026-12-12T10:00:00Z"}],
            "decisions": [{"decision": "先做第二節", "reason": "考試範圍", "agent": "dot"}],
            "resources": ["https://example.com/a", {"title": "內部筆記", "url": "file:///etc/passwd"}, {"title": "講義", "url": "https://example.com/b"}],
            "next_steps": "做第三節",
            "submission_status": "submitted",
            "due_at": "2026-12-20T00:00:00Z"
          },
          "timeline": [
            {"at": "2026-12-11T00:00:00Z", "agent": "dot", "kind": "created", "text": "建立"},
            {"agent": "claude", "text": "沒有時間"},
            {"at": "2026-12-12T00:00:00Z", "agent": "claude", "status": "waiting"},
            {"foo": "bar"}
          ],
          "handoffs": [
            {"from_agent": "dot", "to_agent": "claude", "created_at": "2026-12-11T05:00:00Z", "note": "交給你"},
            {"from": "claude", "to": "dot", "created_at": "2026-12-12T05:00:00Z"}
          ]
        }
        """)
        XCTAssertEqual(detail.task.request, "幫我整理第三章講義")
        let checkpoint = try XCTUnwrap(detail.checkpoint)
        XCTAssertEqual(checkpoint.completedSteps.map(\.text), ["讀完課本", "列出重點"])
        XCTAssertEqual(checkpoint.completedSteps[1].agent, "claude")
        XCTAssertEqual(checkpoint.decisions.first?.reason, "考試範圍")
        XCTAssertEqual(checkpoint.resources.count, 3)
        XCTAssertNil(checkpoint.resources[1].url, "file: 不能當連結")
        XCTAssertEqual(checkpoint.resources[2].url?.host, "example.com")
        XCTAssertEqual(checkpoint.nextSteps.map(\.text), ["做第三節"], "單一字串也接受")
        XCTAssertEqual(detail.submission?.kind, .submitted)
        XCTAssertNotNil(detail.dueAt, "任務沒有截止日時用檢查點的")
        XCTAssertNil(detail.category)
        XCTAssertNil(detail.workspaceID)

        XCTAssertEqual(detail.timeline.map(\.text), ["狀態改為「等待確認」", "建立", "沒有時間"], "新的在前，沒有時間的放最後")
        XCTAssertEqual(detail.handoffs.map(\.from), ["claude", "dot"])
    }

    func testDetailWithoutCheckpoint() throws {
        let detail = try decode(CollaborationTaskDetail.self, #"{"task": {"id": "t-9", "status": "pending"}, "checkpoint": null, "timeline": [], "handoffs": []}"#)
        XCTAssertNil(detail.checkpoint)
        XCTAssertTrue(detail.timeline.isEmpty)
        XCTAssertThrowsError(try decode(CollaborationTaskDetail.self, #"{"checkpoint": {}}"#), "沒有 task 不能當成空任務")
        XCTAssertTrue(TaskCheckpoint(reader: JSONReader([:])).isEmpty)
    }

    func testSections() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let now = HubDate.parse("2026-12-13T10:00:00+08:00")!
        func task(_ status: String, due: String?) -> CollaborationTask {
            CollaborationTask(id: UUID().uuidString, title: "t", status: TaskStatus(rawValue: status), dueAt: due.flatMap(HubDate.parse))
        }
        XCTAssertEqual(TaskCenterSection.sections(for: task("pending", due: "2026-12-13T23:00:00+08:00"), now: now, calendar: calendar), [.today, .unclaimed])
        XCTAssertEqual(TaskCenterSection.sections(for: task("in_progress", due: "2026-12-10T00:00:00+08:00"), now: now, calendar: calendar), [.today, .inProgress], "逾期算今日")
        XCTAssertEqual(TaskCenterSection.sections(for: task("waiting", due: "2026-12-18T00:00:00+08:00"), now: now, calendar: calendar), [.dueSoon, .waiting])
        XCTAssertEqual(TaskCenterSection.sections(for: task("claimed", due: "2026-12-31T00:00:00+08:00"), now: now, calendar: calendar), [.inProgress])
        XCTAssertEqual(TaskCenterSection.sections(for: task("completed", due: "2026-12-13T12:00:00+08:00"), now: now, calendar: calendar), [.completed], "完成的不算今日")
        XCTAssertEqual(TaskCenterSection.sections(for: task("in_progress", due: nil), now: now, calendar: calendar), [.inProgress])
        XCTAssertTrue(TaskCenterSection.isOverdue(task("in_progress", due: "2026-12-13T09:00:00+08:00"), now: now))
    }

    func testSubmissionIsSeparateFromCompletion() {
        XCTAssertEqual(SubmissionStatus(raw: "turned-in")?.kind, .submitted)
        XCTAssertEqual(SubmissionStatus(raw: "未繳交")?.kind, .notSubmitted)
        XCTAssertEqual(SubmissionStatus(raw: "graded")?.label, "graded")
        XCTAssertNil(SubmissionStatus(raw: " "))
    }
}

final class TaskCenterAPITests: XCTestCase {
    private func client(_ transport: ScriptedTransport) -> HubAPIClient {
        HubAPIClient(
            configuration: readyConfiguration,
            transport: transport,
            tokens: FakeTokens(),
            retry: RetryPolicy(maxAttempts: 3, baseDelay: .milliseconds(1), maxDelay: .milliseconds(2)),
            sleep: { _ in },
            jitter: { 0.5 }
        )
    }

    func testListAndDetailRequests() async throws {
        let transport = ScriptedTransport([
            .response(status: 200, body: Data(#"{"tasks":[],"total":0,"next_offset":null}"#.utf8)),
            .response(status: 200, body: Data(#"{"task":{"id":"t-1","status":"waiting","revision":5},"checkpoint":null,"timeline":[],"handoffs":[]}"#.utf8)),
        ])
        let api = client(transport)
        _ = try await api.collaborationTasks(TaskListQuery(query: "講義", status: "waiting"))
        _ = try await api.taskDetail(id: "t-1")
        let list = try XCTUnwrap(jsonObject(transport.requests[0].httpBody))
        XCTAssertEqual(list["action"] as? String, "collaboration_tasks")
        let listArgs = try XCTUnwrap(list["args"] as? [String: Any])
        XCTAssertEqual(listArgs["query"] as? String, "講義")
        XCTAssertEqual(listArgs["status"] as? String, "waiting")
        XCTAssertEqual((listArgs["limit"] as? NSNumber)?.intValue, 30)
        XCTAssertEqual((listArgs["offset"] as? NSNumber)?.intValue, 0)
        XCTAssertEqual(TaskListQuery().arguments.count, 3, "沒選狀態就不送 status")
        let detail = try XCTUnwrap(jsonObject(transport.requests[1].httpBody))
        XCTAssertEqual(detail["action"] as? String, "task_detail")
        XCTAssertEqual((detail["args"] as? [String: Any])?["task_id"] as? String, "t-1")
    }

    func testRequeueConflictIsNotRetried() async throws {
        let transport = ScriptedTransport([.response(status: 409, body: Data(#"{"error":"stale"}"#.utf8)), .response(status: 200, body: Data("{}".utf8))])
        do {
            _ = try await client(transport).requeueTask(TaskRequeueRequest(taskID: "t-1", expectedRevision: 5))
            XCTFail("409 要丟出 conflict")
        } catch {
            XCTAssertEqual(error, .conflict(serverMessage: "stale"))
        }
        XCTAssertEqual(transport.requestCount, 1)
        let args = try XCTUnwrap(jsonObject(transport.requests[0].httpBody)?["args"] as? [String: Any])
        XCTAssertEqual(args["task_id"] as? String, "t-1")
        XCTAssertEqual((args["expected_revision"] as? NSNumber)?.intValue, 5)
    }

    func testRequeue5xxIsNotRetried() async {
        let transport = ScriptedTransport([.response(status: 503, body: Data()), .response(status: 200, body: Data("{}".utf8))])
        do {
            _ = try await client(transport).requeueTask(TaskRequeueRequest(taskID: "t-1", expectedRevision: 5))
            XCTFail("要丟出錯誤")
        } catch {
            XCTAssertTrue(error.writeOutcomeUncertain)
        }
        XCTAssertEqual(transport.requestCount, 1)
    }
}
