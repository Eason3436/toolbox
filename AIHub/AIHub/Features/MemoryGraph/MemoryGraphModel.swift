import SwiftUI
import Observation
import HubKit

/// Memory Graph 的狀態：圖譜資料、力導向佈局、視角（縮放、平移）與聚焦。
/// 佈局只在本機算（HubKit 的 ForceLayout），初始位置用穩定雜湊，同一份資料每次排出來差不多。
@MainActor
@Observable
final class MemoryGraphModel {
    struct Key: Hashable {
        var query: MemoryGraphQuery
        var token: Int
    }

    /// 篩選（include_private 預設 false：私人記憶預設隱藏）。搜尋字另外帶進來。
    var query = MemoryGraphQuery()
    private(set) var graph: MemoryGraph?
    private(set) var scene: MemoryGraphScene?
    /// 每個節點目前的位置（世界座標）；動畫每一格更新一次。
    private(set) var positions: [ForceLayout.Point] = []
    private(set) var isLoading = false
    private(set) var error: HubAPIError?
    private(set) var fetchedAt: Date?
    private(set) var loadedKey: Key?
    /// 看過的分類（篩選選單用；套用分類篩選時伺服器可能只回一個分類）。
    private(set) var knownGroups: [MemoryScopeGroup] = []

    /// 聚焦的節點（scene.nodes 的位置）。
    private(set) var selectedIndex: Int?
    /// 視角：螢幕 = 中心 + 世界 × scale + offset。
    var scale: CGFloat = 1
    var offset: CGSize = .zero
    var viewSize: CGSize = .zero
    /// 使用者自己縮放或平移過：之後不再自動調整視角。
    private(set) var userAdjustedViewport = false
    var reduceMotion = false

    /// 只畫哪幾種關聯（relation 原字串）；nil＝全部。只影響畫面，節點位置不變。
    var relationFilter: Set<String>?
    /// 要不要畫分類虛線（前端依 scope 畫的，不是關聯）。
    var showCategoryLines = true

    /// 圖上的關聯種類。
    var relationKinds: [MemoryRelation] {
        graph?.relationKinds ?? []
    }

    var isRelationFiltered: Bool {
        relationFilter != nil || !showCategoryLines
    }

    func showsRelation(_ relation: MemoryRelation) -> Bool {
        relationFilter?.contains(relation.rawValue) ?? true
    }

    /// 切換某種關聯；全部都選回來時回到 nil（全部）。
    func toggleRelation(_ relation: MemoryRelation) {
        let all = Set(relationKinds.map(\.rawValue))
        var current = relationFilter ?? all
        if current.contains(relation.rawValue) {
            current.remove(relation.rawValue)
        } else {
            current.insert(relation.rawValue)
        }
        relationFilter = current == all ? nil : current
    }

    func showAllRelations() {
        relationFilter = nil
        showCategoryLines = true
    }

    /// 聚焦卡用：這筆記憶各種關聯的數量（套用關聯篩選後）。
    func relationCounts(for memoryID: String) -> [(relation: MemoryRelation, count: Int)] {
        guard let graph else { return [] }
        return graph.relationCounts(for: memoryID).filter { showsRelation($0.relation) }
    }

    /// 縮放比例（百分比，整數）。
    var zoomPercent: Int {
        Int((scale * 100).rounded())
    }

    static let minScale: CGFloat = 0.12
    static let maxScale: CGFloat = 4

    @ObservationIgnored private var layout: ForceLayout?
    @ObservationIgnored private var simulation: Task<Void, Never>?
    @ObservationIgnored private var simulationID = 0
    @ObservationIgnored private var generation = 0

    func key(searchText: String, token: Int) -> Key {
        var query = query
        query.query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return Key(query: query, token: token)
    }

    func isCurrent(_ key: Key) -> Bool {
        loadedKey == key && error == nil
    }

    func needsDebounce(for key: Key) -> Bool {
        guard let loadedKey else { return false }
        return loadedKey.query.query != key.query.query
    }

    var scopeOptions: [(value: String, label: String)] {
        knownGroups.map { group in
            (value: group.scope, label: group.count.map { "\(group.displayTitle)（\($0)）" } ?? group.displayTitle)
        }
    }

    // MARK: - 讀取

    func load(store: MemoryStore, searchText: String) async {
        let key = key(searchText: searchText, token: store.changeToken)
        generation += 1
        let mine = generation
        if loadedKey?.query != key.query {
            // 換了條件：舊的圖不能冒充新條件的結果。
            clearGraph()
        }
        isLoading = true
        error = nil
        do throws(HubAPIError) {
            let graph = try await store.graph(key.query)
            guard mine == generation else { return }
            await apply(graph, key: key, generation: mine)
        } catch {
            guard mine == generation else { return }
            isLoading = false
            if case .cancelled = error { return }
            self.error = error
        }
    }

    private func clearGraph() {
        stopSimulation()
        graph = nil
        scene = nil
        layout = nil
        positions = []
        selectedIndex = nil
        loadedKey = nil
    }

    private func apply(_ graph: MemoryGraph, key: Key, generation mine: Int) async {
        let selectedID = selectedIndex.flatMap { index in scene?.nodes.indices.contains(index) == true ? scene?.nodes[index].id : nil }
        var previous: [String: ForceLayout.Point] = [:]
        if let scene, let layout {
            for (index, node) in scene.nodes.enumerated() where index < layout.positions.count {
                previous[node.id] = layout.positions[index]
            }
        }
        let newScene = MemoryGraphScene(graph: graph)
        let initial = newScene.makeLayout(previous: previous)
        // 先在背景跑一段，畫面一出來就是大致的形狀；減少動態效果時直接算到停。
        let warmTicks = reduceMotion ? 500 : (previous.isEmpty ? 140 : 30)
        let settleAll = reduceMotion
        let warmed = await Task.detached(priority: .userInitiated) {
            var layout = initial
            if settleAll {
                layout.settle(maxTicks: warmTicks)
            } else {
                for _ in 0..<warmTicks { layout.tick() }
            }
            return layout
        }.value
        guard mine == generation else { return }

        self.graph = graph
        scene = newScene
        layout = warmed
        positions = warmed.positions
        selectedIndex = selectedID.flatMap { id in newScene.nodes.firstIndex { $0.id == id } }
        loadedKey = key
        fetchedAt = .now
        isLoading = false
        if key.query.scope == nil, key.query.libraryID == nil {
            knownGroups = graph.groups.isEmpty
                ? newScene.groups.map { MemoryScopeGroup(scope: $0.scope, title: $0.title, count: $0.shownCount) }
                : graph.groups
        } else {
            for group in graph.groups where !knownGroups.contains(where: { $0.scope == group.scope }) {
                knownGroups.append(group)
            }
        }
        if !userAdjustedViewport { fitToContent(animated: false) }
        if !reduceMotion, !warmed.isSettled { startSimulation() }
    }

    // MARK: - 模擬

    private func startSimulation() {
        guard simulation == nil, !reduceMotion else { return }
        simulationID += 1
        let id = simulationID
        simulation = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let layout = self.layout, !layout.isSettled else { break }
                self.layout?.tick()
                self.positions = self.layout?.positions ?? []
                if !self.userAdjustedViewport { self.fitToContent(animated: false) }
                try? await Task.sleep(for: .milliseconds(16))
            }
            // 被新的模擬取代時不要清掉新的那個。
            if let self, self.simulationID == id {
                self.simulation = nil
            }
        }
    }

    func stopSimulation() {
        simulation?.cancel()
        simulation = nil
        simulationID += 1
    }

    func resumeIfNeeded() {
        if let layout, !layout.isSettled { startSimulation() }
    }

    // MARK: - 座標

    func toWorld(_ point: CGPoint) -> ForceLayout.Point {
        ForceLayout.Point(
            x: (point.x - viewSize.width / 2 - offset.width) / scale,
            y: (point.y - viewSize.height / 2 - offset.height) / scale
        )
    }

    func toScreen(_ point: ForceLayout.Point) -> CGPoint {
        CGPoint(
            x: viewSize.width / 2 + point.x * scale + offset.width,
            y: viewSize.height / 2 + point.y * scale + offset.height
        )
    }

    /// 手指底下的節點（至少 22pt 的觸控範圍）。
    func hitTest(_ point: CGPoint) -> Int? {
        layout?.nearest(to: toWorld(point), within: Double(16 / scale))
    }

    // MARK: - 視角

    func fitToContent(indices: [Int]? = nil, animated: Bool) {
        guard let layout, viewSize.width > 0, viewSize.height > 0, let bounds = layout.bounds(of: indices) else { return }
        let margin: CGFloat = 36
        let width = max(CGFloat(bounds.maxX - bounds.minX), 1)
        let height = max(CGFloat(bounds.maxY - bounds.minY), 1)
        let fitted = min((viewSize.width - margin * 2) / width, (viewSize.height - margin * 2) / height)
        let newScale = min(max(fitted, Self.minScale), indices == nil ? 1.6 : 2.4)
        let centerX = CGFloat(bounds.minX + bounds.maxX) / 2
        let centerY = CGFloat(bounds.minY + bounds.maxY) / 2
        let apply = {
            self.scale = newScale
            self.offset = CGSize(width: -centerX * newScale, height: -centerY * newScale)
        }
        if animated, !reduceMotion {
            withAnimation(.snappy(duration: 0.3)) { apply() }
        } else {
            apply()
        }
    }

    /// 重新置中：有聚焦就對準聚焦的節點群，沒有就看整張圖；之後跟著佈局自動調整。
    func recenter() {
        if let selectedIndex, let scene {
            fitToContent(indices: Array(scene.focusSet(for: selectedIndex)), animated: true)
            userAdjustedViewport = true
        } else {
            userAdjustedViewport = false
            fitToContent(animated: true)
        }
    }

    func markViewportAdjusted() {
        userAdjustedViewport = true
    }

    func zoom(by factor: CGFloat, around anchor: CGPoint? = nil) {
        let point = anchor ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        let world = toWorld(point)
        let newScale = min(max(scale * factor, Self.minScale), Self.maxScale)
        scale = newScale
        offset = CGSize(
            width: point.x - viewSize.width / 2 - world.x * newScale,
            height: point.y - viewSize.height / 2 - world.y * newScale
        )
        userAdjustedViewport = true
    }

    // MARK: - 聚焦

    func select(_ index: Int?) {
        guard let index, let scene, scene.nodes.indices.contains(index) else {
            selectedIndex = nil
            return
        }
        selectedIndex = index
    }

    func select(memoryID: String) {
        selectedIndex = scene?.memoryIndex[memoryID]
    }

    var focusSet: Set<Int>? {
        guard let selectedIndex, let scene else { return nil }
        return scene.focusSet(for: selectedIndex)
    }

    // MARK: - 拖曳節點

    func beginDrag(_ index: Int) {
        guard layout != nil else { return }
        if reduceMotion { return }
        layout?.alphaTarget = 0.25
        layout?.reheat(0.25)
        startSimulation()
    }

    func drag(_ index: Int, to point: CGPoint) {
        let world = toWorld(point)
        if reduceMotion {
            layout?.move(index, to: world)
            positions = layout?.positions ?? positions
        } else {
            layout?.pin(index, at: world)
            positions = layout?.positions ?? positions
        }
    }

    func endDrag(_ index: Int) {
        layout?.unpin(index)
        layout?.alphaTarget = 0
    }

    func reset() {
        generation += 1
        clearGraph()
        error = nil
        isLoading = false
        userAdjustedViewport = false
    }
}
