import Foundation
import XCTest
@testable import HubKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try HubDate.makeDecoder().decode(T.self, from: Data(json.utf8))
}

final class MemoryDecodingTests: XCTestCase {
    func testListResponse() throws {
        let response = try decode(MemoryListResponse.self, """
        {
          "memories": [
            {"id": "m-1", "memory_key": "ios.recap", "title": "Recap 進度", "visibility": "shared", "scope": "ios_app",
             "revision": 3, "updated_at": "2026-12-12T08:00:00Z", "search_tags": ["recap", "進度"],
             "excerpt": "**粗體** 開頭 [連結](https://example.com)", "notion_url": "https://www.notion.so/abc"},
            {"id": "m-2", "title": "", "memory_key": "daily.coffee", "visibility": "private", "revision": "7",
             "archived_at": "2026-12-01T00:00:00Z", "source": {"type": "notion", "url": "javascript:alert(1)", "title": "日常"}},
            {"title": "沒有 id"},
            {"id": "m-1", "title": "重複"}
          ],
          "total": 105,
          "next_offset": 30,
          "sources": [{"scope": "ios_app", "title": "iOS App 開發", "count": 20}, "daily", {"id": "school", "count": 40}]
        }
        """)
        XCTAssertEqual(response.memories.map(\.id), ["m-1", "m-2"], "重複的 id 只留第一筆")
        XCTAssertEqual(response.skippedItemCount, 1)
        XCTAssertEqual(response.total, 105)
        XCTAssertEqual(response.nextOffset, 30)
        XCTAssertEqual(response.sources.map(\.scope), ["school", "ios_app", "daily"], "依筆數排序")
        XCTAssertEqual(response.sources[1].displayTitle, "iOS App 開發")
        XCTAssertEqual(response.sources[2].displayTitle, "daily")

        let first = response.memories[0]
        XCTAssertEqual(first.visibility, .shared)
        XCTAssertEqual(first.revision, 3)
        XCTAssertEqual(first.searchTags, "recap, 進度", "陣列標籤接成字串")
        XCTAssertEqual(first.tagList, ["recap", "進度"])
        XCTAssertEqual(first.previewText, "粗體 開頭 連結")
        XCTAssertEqual(first.source?.url?.host, "www.notion.so")
        XCTAssertTrue(first.source?.isNotion == true)
        XCTAssertFalse(first.archived)
        XCTAssertNil(first.createdAt, "沒給建立時間就不要有")
        XCTAssertEqual(first.editability, .editable)

        let second = response.memories[1]
        XCTAssertEqual(second.displayTitle, "daily.coffee", "沒有標題時用 memory_key")
        XCTAssertEqual(second.revision, 7)
        XCTAssertTrue(second.archived, "有 archived_at 就是封存")
        XCTAssertEqual(second.editability, .archived)
        XCTAssertNil(second.source?.url, "javascript: 不能當連結")
        XCTAssertEqual(second.source?.label, "日常")
    }

    func testListWithoutMemoriesKeyIsAnError() {
        XCTAssertThrowsError(try decode(MemoryListResponse.self, #"{"total": 3}"#), "格式不符不能當成空列表")
    }

    func testDetailWithVersions() throws {
        let detail = try decode(MemoryDetail.self, """
        {
          "memory": {"id": "m-1", "title": "目前標題", "content": "# 標題\\n內容", "visibility": "personal", "revision": 3,
                     "updated_at": "2026-12-12T08:00:00+08:00", "search_tags": "a, b"},
          "version": {"revision": 1, "title": "舊標題", "content": "舊內容", "visibility": "personal", "created_at": "2026-12-01T00:00:00Z", "actor": "claude"},
          "versions": [
            {"revision": 1, "created_at": "2026-12-01T00:00:00Z", "actor": "claude"},
            {"revision": 3, "created_at": "2026-12-12T00:00:00Z", "action": "restore", "restored_from": 1},
            {"revision": 2, "created_at": null, "summary": "補充"},
            {"revision": 2},
            {"title": "沒有版本號"}
          ]
        }
        """)
        XCTAssertEqual(detail.versions.map(\.revision), [3, 2, 1], "新的在前、不重複")
        XCTAssertEqual(detail.currentRevision, 3)
        XCTAssertEqual(detail.shownRevision, 1)
        XCTAssertTrue(detail.isShowingHistory)
        XCTAssertEqual(detail.shownTitle, "舊標題")
        XCTAssertEqual(detail.shownContent, "舊內容")
        XCTAssertNil(detail.versions[1].createdAt, "沒有時間就是 nil，不補")
        XCTAssertEqual(detail.versions[0].restoredFrom, 1)
    }

    func testDetailCurrentVersionFallsBackToVersionContent() throws {
        let detail = try decode(MemoryDetail.self, """
        {"memory": {"id": "m-9", "title": "T", "revision": 2}, "version": {"revision": 2, "content": "正文"}, "versions": []}
        """)
        XCTAssertFalse(detail.isShowingHistory)
        XCTAssertEqual(detail.shownContent, "正文", "列表式的 memory 沒有正文時用 version 的")
    }

    func testDetailWithoutRevisionIsReadOnly() throws {
        let detail = try decode(MemoryDetail.self, #"{"memory": {"id": "m-9", "title": "T"}, "versions": []}"#)
        XCTAssertNil(detail.currentRevision)
        XCTAssertEqual(detail.memory.editability, .missingRevision)
    }

    func testTagSplitting() {
        XCTAssertEqual(MemoryTags.split("ios, recap、 進度"), ["ios", "recap", "進度"])
        XCTAssertEqual(MemoryTags.split("ios recap ios"), ["ios", "recap"], "沒有分隔符號時用空白，去重複")
        XCTAssertEqual(MemoryTags.split("#ios #recap"), ["ios", "recap"])
        XCTAssertEqual(MemoryTags.split("  "), [])
    }

    func testWriteResult() throws {
        let created = try decode(HubWriteResult.self, #"{"memory": {"id": "m-new", "revision": 1}}"#)
        XCTAssertEqual(created.id, "m-new")
        XCTAssertEqual(created.revision, 1)
        XCTAssertThrowsError(try decode(HubWriteResult.self, #"{"error": "nope"}"#))
        XCTAssertThrowsError(try decode(HubWriteResult.self, #"{"ok": false}"#))
        XCTAssertThrowsError(try decode(HubWriteResult.self, #"[1]"#))
    }
}

final class MemoryRuleTests: XCTestCase {
    private func fields(_ visibility: MemoryVisibility, title: String = "標題", content: String = "正文") -> MemoryFields {
        MemoryFields(title: title, content: content, searchTags: " a, b ", visibility: visibility)
    }

    func testVisibilityTargets() {
        XCTAssertEqual(MemoryVisibility.allowedTargets(from: nil), [.personal, .private])
        XCTAssertEqual(MemoryVisibility.allowedTargets(from: .personal), [.personal, .private], "個人不能擴大成共用")
        XCTAssertEqual(MemoryVisibility.allowedTargets(from: .private), [.personal, .private])
        XCTAssertEqual(MemoryVisibility.allowedTargets(from: .shared), [.shared, .personal, .private], "原本共用可以維持")
    }

    func testCreateValidation() {
        let key = UUID().uuidString.lowercased()
        XCTAssertNil(MemoryCreate(requestKey: key, fields: fields(.personal)).validationIssue())
        XCTAssertNotNil(MemoryCreate(requestKey: key, fields: fields(.shared)).validationIssue(), "新記憶不能是共用")
        XCTAssertNotNil(MemoryCreate(requestKey: key, fields: fields(.personal, title: "  ")).validationIssue())
        XCTAssertNotNil(MemoryCreate(requestKey: key, fields: fields(.personal, content: "\n")).validationIssue())
        XCTAssertNotNil(MemoryCreate(requestKey: "not-a-uuid", fields: fields(.personal)).validationIssue())
    }

    func testUpdateValidation() {
        XCTAssertNil(MemoryUpdate(memoryID: "m", expectedRevision: 2, fields: fields(.shared), originalVisibility: .shared).validationIssue())
        XCTAssertNotNil(MemoryUpdate(memoryID: "m", expectedRevision: 2, fields: fields(.shared), originalVisibility: .personal).validationIssue())
        XCTAssertNil(MemoryUpdate(memoryID: "m", expectedRevision: 2, fields: fields(.private), originalVisibility: .shared).validationIssue(), "縮小範圍可以")
        XCTAssertNil(MemoryUpdate(memoryID: "m", expectedRevision: 2, fields: fields(.personal, content: ""), originalVisibility: .personal).validationIssue(), "修改時正文可以是空的")
    }

    func testRequestArguments() {
        let key = "8a3c1d2e-0000-4000-8000-000000000001"
        let create = MemoryCreate(requestKey: key, fields: fields(.personal, title: "  標題  "))
        XCTAssertEqual(create.arguments, [
            "request_key": .string(key), "title": .string("標題"), "content": .string("正文"),
            "search_tags": .string("a, b"), "visibility": .string("personal"),
        ])
        let update = MemoryUpdate(memoryID: "m-1", expectedRevision: 4, fields: fields(.private), originalVisibility: .personal)
        XCTAssertEqual(update.arguments["expected_revision"], .number(4))
        XCTAssertEqual(update.arguments["memory_id"], .string("m-1"))
        XCTAssertEqual(update.arguments.count, 6)
        XCTAssertEqual(MemoryArchiveRequest(memoryID: "m-1", expectedRevision: 4, archived: true).arguments,
                       ["memory_id": .string("m-1"), "expected_revision": .number(4), "archived": .bool(true)])
        XCTAssertEqual(MemoryRestoreRequest(memoryID: "m-1", expectedRevision: 3, revision: 1).arguments,
                       ["memory_id": .string("m-1"), "expected_revision": .number(3), "revision": .number(1)])
        XCTAssertNotNil(MemoryRestoreRequest(memoryID: "m-1", expectedRevision: 3, revision: 3).validationIssue(), "不能還原成目前版本")

        let query = MemoryListQuery(query: " 進度 ", offset: 30, scope: "ios_app", visibility: .shared)
        XCTAssertEqual(query.arguments, [
            "query": .string("進度"), "limit": .number(30), "offset": .number(30), "archived": .bool(false),
            "scope": .string("ios_app"), "visibility": .string("shared"),
        ])
        XCTAssertEqual(MemoryListQuery().arguments.count, 4, "沒選分類、範圍就不送")
    }
}

final class MarkdownTests: XCTestCase {
    func testBlocks() {
        let blocks = MarkdownParser.blocks(from: """
        # 標題 #
        第一段
        第二行

        - 項目一
          續行
        - [x] 完成
          - 子項目
        1. 第一
        2. 第二

        > 引言
        > 第二行

        ```swift
        let a = 1
        ```
        | 欄 | 值 |
        |---|---|
        | a | 1 |
        ---
        #不是標題
        """)
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "標題"),
            .paragraph("第一段\n第二行"),
            .bulletList([
                MarkdownListItem(text: "項目一 續行"),
                MarkdownListItem(text: "完成", checked: true),
                MarkdownListItem(text: "子項目", depth: 1),
            ]),
            .numberedList(start: 1, items: [MarkdownListItem(text: "第一"), MarkdownListItem(text: "第二")]),
            .quote("引言\n第二行"),
            .code(language: "swift", text: "let a = 1"),
            .table([["欄", "值"], ["a", "1"]]),
            .rule,
            .paragraph("#不是標題"),
        ])
    }

    func testUnclosedFenceKeepsContent() {
        XCTAssertEqual(MarkdownParser.blocks(from: "```\ncode"), [.code(language: nil, text: "code")])
    }

    func testPlainText() {
        XCTAssertEqual(MarkdownText.plain("## 標題\n**粗** 與 `碼` 和 [連結](https://x.y) ![圖](https://x.y/a.png)"), "標題 粗 與 碼 和 連結 圖")
        XCTAssertEqual(MarkdownText.plain("一二三四五六", limit: 3), "一二三…")
    }

    func testDayGrouping() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let a = HubDate.parse("2026-12-12T23:30:00+08:00")!
        let b = HubDate.parse("2026-12-12T01:00:00+08:00")!
        let c = HubDate.parse("2026-12-13T00:10:00+08:00")!
        let items: [(String, Date?)] = [("a", a), ("none", nil), ("b", b), ("c", c)]
        let grouped = DayGrouping.group(items, date: { $0.1 }, calendar: calendar)
        XCTAssertEqual(grouped.days.count, 2)
        XCTAssertEqual(grouped.days[0].items.map(\.0), ["c"])
        XCTAssertEqual(grouped.days[1].items.map(\.0), ["a", "b"])
        XCTAssertEqual(grouped.undated.map(\.0), ["none"], "沒有時間的另外放，不編時間")
    }
}

final class MemoryAPITests: XCTestCase {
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

    private let listBody = Data(#"{"memories":[{"id":"m-1","title":"A","revision":1}],"total":1,"next_offset":null,"sources":[]}"#.utf8)

    func testListRequestShape() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: listBody)])
        let response = try await client(transport).memories(MemoryListQuery(query: "a"))
        XCTAssertEqual(response.memories.count, 1)
        XCTAssertNil(response.nextOffset)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        let body = try XCTUnwrap(jsonObject(request.httpBody))
        XCTAssertEqual(body["action"] as? String, "memories")
        let args = try XCTUnwrap(body["args"] as? [String: Any])
        XCTAssertEqual(args["query"] as? String, "a")
        XCTAssertEqual((args["limit"] as? NSNumber)?.intValue, 30)
        XCTAssertEqual((args["offset"] as? NSNumber)?.intValue, 0)
        XCTAssertEqual(args["archived"] as? Bool, false)
    }

    func testDetailRequestWithRevision() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: Data(#"{"memory":{"id":"m-1","title":"A","revision":3},"versions":[]}"#.utf8))])
        _ = try await client(transport).memory(id: "m-1", revision: 2)
        let body = try XCTUnwrap(jsonObject(transport.requests.first?.httpBody))
        XCTAssertEqual(body["action"] as? String, "memory")
        let args = try XCTUnwrap(body["args"] as? [String: Any])
        XCTAssertEqual(args["memory_id"] as? String, "m-1")
        XCTAssertEqual((args["revision"] as? NSNumber)?.intValue, 2)
    }

    func testUpdateConflictIsNotRetried() async throws {
        let transport = ScriptedTransport([.response(status: 409, body: Data(#"{"error":"revision mismatch"}"#.utf8))])
        let update = MemoryUpdate(memoryID: "m-1", expectedRevision: 2, fields: MemoryFields(title: "T", content: "C", searchTags: "", visibility: .personal), originalVisibility: .personal)
        do {
            _ = try await client(transport).updateMemory(update)
            XCTFail("409 要丟出 conflict")
        } catch {
            XCTAssertEqual(error, .conflict(serverMessage: "revision mismatch"))
        }
        XCTAssertEqual(transport.requestCount, 1, "衝突不能自動重送（會覆蓋）")
    }

    func testCreateTimeoutIsNotRetried() async throws {
        let transport = ScriptedTransport([.error(URLError(.timedOut)), .response(status: 200, body: Data("{}".utf8))])
        let create = MemoryCreate(requestKey: UUID().uuidString, fields: MemoryFields(title: "T", content: "C", searchTags: "", visibility: .personal))
        do {
            _ = try await client(transport).createMemory(create)
            XCTFail("逾時要丟出錯誤")
        } catch {
            XCTAssertEqual(error, .timedOut)
            XCTAssertTrue(error.writeOutcomeUncertain)
        }
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testSharedWideningIsBlockedBeforeSending() async {
        let transport = ScriptedTransport([])
        let update = MemoryUpdate(memoryID: "m-1", expectedRevision: 2, fields: MemoryFields(title: "T", content: "C", searchTags: "", visibility: .shared), originalVisibility: .private)
        do {
            _ = try await client(transport).updateMemory(update)
            XCTFail("不能擴大成共用")
        } catch {
            if case .invalidInput = error {} else { XCTFail("要是 invalidInput，實際是 \(error)") }
        }
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testArchiveRestoreAndLinkActions() async throws {
        let ok = Data(#"{"ok":true}"#.utf8)
        let transport = ScriptedTransport([
            .response(status: 200, body: ok), .response(status: 200, body: ok),
            .response(status: 200, body: ok), .response(status: 204, body: Data()),
        ])
        let api = client(transport)
        _ = try await api.archiveMemory(MemoryArchiveRequest(memoryID: "m-1", expectedRevision: 2, archived: true))
        _ = try await api.restoreMemory(MemoryRestoreRequest(memoryID: "m-1", expectedRevision: 3, revision: 1))
        _ = try await api.linkMemories(MemoryLinkRequest(source: "m-1", target: "m-2", relation: .references))
        _ = try await api.unlinkMemories(MemoryLinkRequest(source: "m-1", target: "m-2", relation: .references))
        let actions = transport.requests.compactMap { jsonObject($0.httpBody)?["action"] as? String }
        XCTAssertEqual(actions, ["memory_archive", "memory_restore", "memory_link", "memory_unlink"])
        let linkArgs = try XCTUnwrap(jsonObject(transport.requests[2].httpBody)?["args"] as? [String: Any])
        XCTAssertEqual(linkArgs["relation"] as? String, "references")
        XCTAssertEqual(linkArgs["source"] as? String, "m-1")
    }

    func testWrite401RefreshesOnce() async throws {
        let transport = ScriptedTransport([
            .response(status: 401, body: Data()),
            .response(status: 200, body: Data(#"{"ok":true}"#.utf8)),
        ])
        let tokens = FakeTokens()
        _ = try await client(transport, tokens: tokens).archiveMemory(MemoryArchiveRequest(memoryID: "m-1", expectedRevision: 1, archived: false))
        XCTAssertEqual(transport.requestCount, 2, "401 代表沒有執行，可以刷新後重送一次")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer token-2")
    }

    func testGraphRequestDefaultsToHidingPrivate() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: Data(#"{"nodes":[],"groups":[],"links":[],"total":0,"truncated":false,"include_private":false}"#.utf8))])
        _ = try await client(transport).memoryGraph(MemoryGraphQuery())
        let args = try XCTUnwrap(jsonObject(transport.requests.first?.httpBody)?["args"] as? [String: Any])
        XCTAssertEqual(args["include_private"] as? Bool, false)
        XCTAssertEqual(args.count, 1)
        XCTAssertEqual(MemoryGraphQuery(visibility: .private).arguments["include_private"], .bool(true), "只看私人時一定要包含私人")
    }
}
