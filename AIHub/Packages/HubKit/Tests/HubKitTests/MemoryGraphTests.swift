import Foundation
import XCTest
@testable import HubKit

final class MemoryGraphTests: XCTestCase {
    private let json = """
    {
      "nodes": [
        {"id": "a", "memory_key": "k.a", "title": "A", "visibility": "shared", "revision": 2, "updated_at": "2026-12-12T00:00:00Z", "scope": "ios"},
        {"id": "b", "title": "B", "visibility": "personal", "scope": "ios"},
        {"id": "c", "title": "C", "visibility": "personal", "scope": "school"},
        {"id": "d", "title": "D", "visibility": "personal", "scope": null},
        {"title": "沒有 id"}
      ],
      "groups": [{"scope": "ios", "count": 40, "title": "iOS App"}, {"scope": "school", "count": 9}],
      "links": [
        {"source": "a", "target": "c", "relation": "references", "created_at": "2026-12-12T00:00:00Z"},
        {"source": "b", "target": "a", "relation": "related"},
        {"source": "a", "target": "b", "relation": "related"},
        {"source": {"id": "c"}, "target": "d", "relation": "supersedes"},
        {"source": "a", "target": "zzz", "relation": "related"},
        {"source": "a", "target": "a", "relation": "related"}
      ],
      "total": 120,
      "truncated": true,
      "include_private": false
    }
    """

    private func graph() throws -> MemoryGraph {
        try HubDate.makeDecoder().decode(MemoryGraph.self, from: Data(json.utf8))
    }

    func testDecoding() throws {
        let graph = try graph()
        XCTAssertEqual(graph.nodes.map(\.id), ["a", "b", "c", "d"])
        XCTAssertTrue(graph.truncated)
        XCTAssertEqual(graph.total, 120)
        XCTAssertEqual(graph.includePrivate, false)
        XCTAssertEqual(graph.links.count, 3, "雙向的重複一條、指到不存在節點的不畫")
        XCTAssertEqual(graph.hiddenLinkCount, 1)
        XCTAssertEqual(graph.skippedItemCount, 2, "沒有 id 的節點、自己連自己的關聯略過")
        let references = try XCTUnwrap(graph.links.first { $0.relation == .references })
        XCTAssertTrue(references.isDirected)
        XCTAssertNotNil(references.createdAt)
        let related = try XCTUnwrap(graph.links.first { $0.relation == .related })
        XCTAssertFalse(related.isDirected)
        XCTAssertEqual(MemoryLink(source: "b", target: "a", relation: .related).id, MemoryLink(source: "a", target: "b", relation: .related).id)
        XCTAssertNotEqual(MemoryLink(source: "b", target: "a", relation: .references).id, MemoryLink(source: "a", target: "b", relation: .references).id)
    }

    func testMissingNodesIsAnError() {
        XCTAssertThrowsError(try HubDate.makeDecoder().decode(MemoryGraph.self, from: Data(#"{"links": []}"#.utf8)))
    }

    func testSceneSeparatesCategoryFromRelations() throws {
        let scene = MemoryGraphScene(graph: try graph())
        XCTAssertEqual(scene.groups.map(\.scope), ["ios", "school"], "依顯示筆數排序")
        XCTAssertEqual(scene.groups[0].title, "iOS App")
        XCTAssertEqual(scene.groups[0].serverCount, 40)
        XCTAssertEqual(scene.groups[0].shownCount, 2)
        XCTAssertEqual(scene.nodes.count, 6, "2 個分類中心＋4 筆記憶")
        let categoryEdges = scene.edges.filter { $0.link == nil }
        XCTAssertEqual(categoryEdges.count, 3, "沒有分類的記憶沒有中心連線")
        XCTAssertEqual(scene.relationCount, 3)

        let a = try XCTUnwrap(scene.memoryIndex["a"])
        let b = try XCTUnwrap(scene.memoryIndex["b"])
        let c = try XCTUnwrap(scene.memoryIndex["c"])
        let d = try XCTUnwrap(scene.memoryIndex["d"])
        XCTAssertEqual(scene.relationNeighbors(of: a), [b, c])
        // 聚焦 C：有關聯的 A、D，加上自己的分類中心；同分類不算關聯。
        let iosHub = try XCTUnwrap(scene.hubIndex["ios"])
        let schoolHub = try XCTUnwrap(scene.hubIndex["school"])
        XCTAssertEqual(scene.focusSet(for: c), [c, a, d, schoolHub])
        XCTAssertFalse(scene.focusSet(for: b).contains(c))
        XCTAssertTrue(scene.focusSet(for: b).contains(iosHub))
        XCTAssertFalse(scene.relationNeighbors(of: b).contains(iosHub), "分類中心不是關聯")
        XCTAssertNil(scene.nodes[d].groupIndex)
    }

    func testLayoutIsDeterministicAndSettles() throws {
        let scene = MemoryGraphScene(graph: try graph())
        var first = scene.makeLayout()
        var second = scene.makeLayout()
        first.settle(maxTicks: 500)
        second.settle(maxTicks: 500)
        XCTAssertTrue(first.isSettled)
        XCTAssertEqual(first.positions, second.positions, "同樣的資料要排出同樣的圖")
        for point in first.positions {
            XCTAssertTrue(point.x.isFinite && point.y.isFinite)
        }
        // 碰撞：節點不重疊。
        for i in 0..<first.count {
            for j in (i + 1)..<first.count {
                let dx = first.positions[i].x - first.positions[j].x
                let dy = first.positions[i].y - first.positions[j].y
                XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), (first.radii[i] + first.radii[j]) * 0.8)
            }
        }
    }

    func testPinnedNodeStaysAndHitTesting() throws {
        let scene = MemoryGraphScene(graph: try graph())
        var layout = scene.makeLayout()
        let a = try XCTUnwrap(scene.memoryIndex["a"])
        let target = ForceLayout.Point(x: 300, y: -200)
        layout.pin(a, at: target)
        layout.reheat(0.5)
        for _ in 0..<50 { layout.tick() }
        XCTAssertEqual(layout.positions[a], target)
        XCTAssertFalse(layout.isSettled, "拖曳中不算停下")
        XCTAssertEqual(layout.nearest(to: ForceLayout.Point(x: 303, y: -199), within: 10), a)
        XCTAssertNil(layout.nearest(to: ForceLayout.Point(x: 900, y: 900), within: 10))
        layout.unpin(a)
        layout.settle()
        XCTAssertTrue(layout.isSettled)
        XCTAssertNotNil(layout.bounds())
    }

    func testPreviousPositionsAreKept() throws {
        let scene = MemoryGraphScene(graph: try graph())
        let kept = ForceLayout.Point(x: 12, y: 34)
        let positions = scene.initialPositions(previous: ["memory:a": kept])
        XCTAssertEqual(positions[try XCTUnwrap(scene.memoryIndex["a"])], kept, "重新讀取時沿用舊位置")
    }

    func testLargeGraphPerformanceStaysBounded() {
        let nodes = (0..<500).map { MemoryGraphNode(id: "n\($0)", title: "N\($0)", visibility: .personal, scope: "s\($0 % 12)") }
        let links = (0..<300).map { MemoryLink(source: "n\($0)", target: "n\(($0 * 7 + 3) % 500)", relation: .related) }
        let graph = MemoryGraph(nodes: nodes, groups: [], links: links, total: 500, truncated: false, includePrivate: false)
        let scene = MemoryGraphScene(graph: graph)
        var layout = scene.makeLayout()
        for _ in 0..<20 { layout.tick() }
        XCTAssertEqual(layout.count, 512)
        XCTAssertTrue(layout.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testLinkRequestValidation() {
        XCTAssertNotNil(MemoryLinkRequest(source: "a", target: "a", relation: .related).validationIssue())
        XCTAssertNotNil(MemoryLinkRequest(source: "a", target: "b", relation: .other("x")).validationIssue())
        XCTAssertNil(MemoryLinkRequest(source: "a", target: "b", relation: .other("x")).validationIssue(isRemoval: true), "伺服器自己的關聯可以移除")
        XCTAssertEqual(MemoryRelation(raw: "SUPERSEDES"), .supersedes)
        XCTAssertEqual(MemoryRelation.supported.map(\.rawValue), ["related", "references", "continues", "supersedes"])
    }
}
