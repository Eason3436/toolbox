import XCTest
@testable import HubKit

/// 記憶庫分類與權限矩陣：解碼、草稿、請求參數。
final class MemoryAccessTests: XCTestCase {
    private let json = """
    {"mode":"off","acl_revision":4,
     "libraries":[{"id":"p","kind":"private","name":"私人","revision":1,"count":2},
                  {"id":"d","kind":"development","name":"開發","revision":3,"count":0},
                  {"id":"u","kind":"unclassified","name":"未分類","revision":1,"count":9}],
     "agents":[{"agent_id":"a","manageable":true,"ceiling":"read","limits":["profile"],"grants":{"d":"write","p":"??"},
                "impact":{"readable_now":9,"readable_after":0,"writable_now":0,"writable_after":0}},
               {"agent_id":"b","manageable":false,"ceiling":null,"limits":[],"grants":{},"impact":null}],
     "audit":[{"id":7,"at":"2026-12-22T01:00:00Z","action":"access_change","agent_id":"a","library_id":"d",
               "before_value":"deny","after_value":"write"}]}
    """

    private func state() throws -> MemoryAccessState {
        try HubDate.makeDecoder().decode(MemoryAccessState.self, from: Data(json.utf8))
    }

    func testDecodeAndEffectiveAccess() throws {
        let state = try state()
        XCTAssertFalse(state.isEnforced)
        XCTAssertEqual(state.revision, 4)
        XCTAssertEqual(state.library(id: "u")?.isRenamable, false)
        let agent = try XCTUnwrap(state.agent(id: "a"))
        XCTAssertEqual(agent.granted("d"), .write)
        XCTAssertEqual(agent.effective(.write), .read)
        XCTAssertEqual(agent.limitReason(for: .write), "實際為「唯讀」：受權限模式限制。")
        XCTAssertNil(agent.limitReason(for: .read))
        XCTAssertEqual(agent.granted("p"), .deny, "看不懂的權限當作拒絕")
        XCTAssertEqual(agent.granted("new"), .deny, "沒設定過就是拒絕")
        XCTAssertEqual(agent.impact?.losesAccess, true)
        XCTAssertEqual(state.agent(id: "b")?.effective(.write), .write)
        XCTAssertEqual(state.audit.first?.after, "write")
    }

    func testUnownedCountIsOptional() throws {
        XCTAssertEqual(try state().unownedCount, 0)
        let blocked = json.replacingOccurrences(of: "\"acl_revision\":4,", with: "\"acl_revision\":4,\"unowned_count\":2,")
        XCTAssertEqual(try HubDate.makeDecoder().decode(MemoryAccessState.self, from: Data(blocked.utf8)).unownedCount, 2)
    }

    func testUnreadableStateIsNotGuessed() {
        for broken in [
            json.replacingOccurrences(of: "\"mode\":\"off\"", with: "\"mode\":\"other\""),
            json.replacingOccurrences(of: "\"acl_revision\":4,", with: ""),
            json.replacingOccurrences(of: "\"agent_id\":\"b\"", with: "\"x\":\"b\""),
        ] {
            XCTAssertThrowsError(try HubDate.makeDecoder().decode(MemoryAccessState.self, from: Data(broken.utf8)))
        }
    }

    func testDraftOnlySendsRealChangesWithBaseRevision() throws {
        var draft = MemoryAccessDraft(base: try state())
        let cell = MemoryAccessDraft.Cell(agentID: "a", libraryID: "p")
        XCTAssertNil(draft.makeUpdate())
        draft[cell] = .read
        XCTAssertEqual(draft.changes, [MemoryAccessChange(agentID: "a", libraryID: "p", from: .deny, to: .read)])
        XCTAssertTrue(draft.changes[0].isWidening)
        XCTAssertEqual(draft.makeUpdate()?.arguments["expected_acl_revision"], .number(4))
        draft[cell] = .deny
        XCTAssertFalse(draft.hasChanges, "改回原值就沒有變更")
    }

    func testMoveEffects() throws {
        let effects = try state().moveEffects(from: ["u"], to: "d")
        XCTAssertEqual(effects, [MemoryAccessChange(agentID: "a", libraryID: "u", from: .deny, to: .read)])
        XCTAssertTrue(try state().moveEffects(from: ["u"], to: "p").isEmpty)
    }

    func testNameIssue() throws {
        let libraries = try state().libraries
        XCTAssertNotNil(MemoryLibrary.nameIssue("  ", existing: libraries))
        XCTAssertNotNil(MemoryLibrary.nameIssue(" 開發 ", existing: libraries))
        XCTAssertNil(MemoryLibrary.nameIssue("開發", existing: libraries, excluding: "d"))
        XCTAssertNotNil(MemoryLibrary.nameIssue(String(repeating: "字", count: 41), existing: []))
    }

    func testLibraryIsOnlySentWhenChosen() {
        XCTAssertNil(MemoryListQuery().arguments["library_id"])
        XCTAssertEqual(MemoryListQuery(libraryID: "d").page(at: 30).arguments["library_id"], .string("d"))
        XCTAssertNil(MemoryGraphQuery().arguments["library_id"])
        XCTAssertTrue(MemoryGraphQuery(libraryID: "d").isFiltered)
        let fields = MemoryFields(title: "t", content: "c", searchTags: "", visibility: .personal)
        XCTAssertNil(MemoryCreate(requestKey: UUID().uuidString, fields: fields).arguments["library_id"])
        XCTAssertEqual(MemoryCreate(requestKey: UUID().uuidString, fields: fields, libraryID: "d").arguments["library_id"], .string("d"))
    }

    func testMoveRequestOverTheWire() async throws {
        let transport = ScriptedTransport([.response(status: 200, body: Data(#"{"ok":true}"#.utf8))])
        let client = HubAPIClient(configuration: readyConfiguration, transport: transport, tokens: FakeTokens())
        let request = MemoryMoveRequest(items: [.init(memoryID: "m", expectedLibraryID: "u")], libraryID: "d", expectedAccessRevision: 4)
        _ = try await client.moveMemories(request)
        let body = try XCTUnwrap(jsonObject(transport.requests.first?.httpBody))
        XCTAssertEqual(body["action"] as? String, "memory_move")
        let args = try XCTUnwrap(body["args"] as? [String: Any])
        XCTAssertEqual(args["library_id"] as? String, "d")
        XCTAssertEqual((args["items"] as? [[String: String]])?.first, ["memory_id": "m", "expected_library_id": "u"])
    }

    func testWritesAreNotRetriedAndInvalidRequestsAreNotSent() async {
        let transport = ScriptedTransport([.response(status: 503, body: Data())])
        let client = HubAPIClient(configuration: readyConfiguration, transport: transport, tokens: FakeTokens())
        do {
            _ = try await client.activateMemoryAccess(expectedRevision: 1)
            XCTFail("503 要丟出錯誤")
        } catch {
            XCTAssertTrue(error.writeOutcomeUncertain)
        }
        do {
            _ = try await client.moveMemories(MemoryMoveRequest(items: [], libraryID: "d", expectedAccessRevision: 1))
            XCTFail("沒有選記憶不能送出")
        } catch {
            XCTAssertEqual(error, .invalidInput("請選擇要移動的記憶。"))
        }
        XCTAssertEqual(transport.requestCount, 1)
    }
}
