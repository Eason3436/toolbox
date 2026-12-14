import SwiftUI
import HubKit

/// Memory Graph：SwiftUI Canvas＋力導向佈局（不用 WebView）。
/// 雙指縮放、拖曳平移、拖曳節點、點一下聚焦相鄰節點並打開詳情。
/// 分類中心與分類連線是前端依 scope 畫的（虛線），只表示同分類；實線才是伺服器記錄的關聯。
struct MemoryGraphView: View {
    let model: MemoryGraphModel
    let searchText: String

    @Environment(MemoryStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: GraphSheet?
    @State private var showingLegend = false
    @State private var dragNode: Int?
    @State private var panStart: CGSize?
    @State private var pinchStart: PinchStart?
    @State private var dragFeedback = 0
    @State private var sheetPath = NavigationPath()

    private struct PinchStart {
        var scale: CGFloat
        var offset: CGSize
    }

    enum GraphSheet: Identifiable {
        case nodeList
        case memory(MemoryRoute)

        var id: String {
            switch self {
            case .nodeList: return "nodeList"
            case .memory(let route): return "memory:\(route.id)"
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.hubBackground
                if let scene = model.scene, !scene.nodes.isEmpty {
                    canvas(scene)
                        .contentShape(Rectangle())
                        .gesture(tapGesture)
                        .simultaneousGesture(dragGesture)
                        .simultaneousGesture(pinchGesture)
                }
                stateOverlay
            }
            .onAppear { model.viewSize = proxy.size }
            .onChange(of: proxy.size) { _, size in
                model.viewSize = size
                if !model.userAdjustedViewport { model.fitToContent(animated: false) }
            }
        }
        .overlay(alignment: .top) { topOverlay }
        .overlay(alignment: .bottomTrailing) { controls }
        .overlay(alignment: .bottomLeading) { focusCard }
        .task(id: model.key(searchText: searchText, token: store.changeToken)) {
            let key = model.key(searchText: searchText, token: store.changeToken)
            if model.isCurrent(key) { return }
            if model.needsDebounce(for: key) {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
            }
            await model.load(store: store, searchText: searchText)
        }
        .onAppear {
            model.reduceMotion = reduceMotion
            model.resumeIfNeeded()
        }
        .onDisappear { model.stopSimulation() }
        .onChange(of: reduceMotion) { _, value in
            model.reduceMotion = value
            if value { model.stopSimulation() }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .nodeList:
                MemoryGraphNodeList(model: model) { memoryID, title in
                    model.select(memoryID: memoryID)
                    self.sheet = .memory(MemoryRoute(id: memoryID, title: title))
                }
                .presentationDetents([.medium, .large])
            case .memory(let route):
                NavigationStack(path: $sheetPath) {
                    MemoryDetailView(route: route)
                        .memoryDestinations()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("關閉") { self.sheet = nil }
                                    .accessibilityIdentifier("closeMemorySheet")
                            }
                        }
                }
                .environment(\.memoryPath, $sheetPath)
                .onDisappear { sheetPath = NavigationPath() }
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
        .sensoryFeedback(.selection, trigger: model.selectedIndex)
        .sensoryFeedback(.impact(weight: .light), trigger: dragFeedback)
    }

    // MARK: - 畫布

    private func canvas(_ scene: MemoryGraphScene) -> some View {
        let positions = model.positions
        let scale = model.scale
        let offset = model.offset
        let focus = model.focusSet
        let selected = model.selectedIndex
        let relationFilter = model.relationFilter
        let showCategoryLines = model.showCategoryLines
        return Canvas { context, size in
            MemoryGraphRenderer(
                scene: scene,
                positions: positions,
                scale: scale,
                offset: offset,
                focus: focus,
                selected: selected,
                relationFilter: relationFilter,
                showCategoryLines: showCategoryLines
            )
            .draw(in: &context, size: size)
        }
        .accessibilityElement()
        .accessibilityLabel("記憶關聯圖")
        .accessibilityValue("\(scene.memoryIndex.count) 筆記憶，\(scene.groups.count) 個分類，\(scene.relationCount) 條關聯")
        .accessibilityHint("用「節點清單」逐一瀏覽記憶")
        .accessibilityAction(named: "節點清單") { sheet = .nodeList }
        .accessibilityAction(named: "重新置中") { model.recenter() }
        .accessibilityIdentifier("memoryGraphCanvas")
    }

    // MARK: - 手勢

    private var tapGesture: some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                guard let scene = model.scene else { return }
                guard let index = model.hitTest(value.location) else {
                    model.select(nil)
                    return
                }
                switch scene.nodes[index].kind {
                case .memory(let node):
                    model.select(index)
                    sheet = .memory(MemoryRoute(id: node.id, title: node.displayTitle))
                case .hub:
                    model.select(model.selectedIndex == index ? nil : index)
                }
            }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .local)
            .onChanged { value in
                if pinchStart != nil { return }
                if dragNode == nil, panStart == nil {
                    if let hit = model.hitTest(value.startLocation) {
                        dragNode = hit
                        model.beginDrag(hit)
                        dragFeedback += 1
                    } else {
                        panStart = model.offset
                    }
                }
                if let node = dragNode {
                    model.drag(node, to: value.location)
                } else if let start = panStart {
                    model.offset = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                    model.markViewportAdjusted()
                }
            }
            .onEnded { _ in
                if let node = dragNode {
                    model.endDrag(node)
                }
                dragNode = nil
                panStart = nil
            }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                let start = pinchStart ?? PinchStart(scale: model.scale, offset: model.offset)
                if pinchStart == nil {
                    pinchStart = start
                    panStart = nil
                }
                let size = model.viewSize
                let anchor = value.startLocation
                // 手指底下那一點在開始時的世界座標，縮放後還留在手指底下。
                let worldX = (anchor.x - size.width / 2 - start.offset.width) / start.scale
                let worldY = (anchor.y - size.height / 2 - start.offset.height) / start.scale
                let newScale = min(max(start.scale * value.magnification, MemoryGraphModel.minScale), MemoryGraphModel.maxScale)
                model.scale = newScale
                model.offset = CGSize(
                    width: anchor.x - size.width / 2 - worldX * newScale,
                    height: anchor.y - size.height / 2 - worldY * newScale
                )
                model.markViewportAdjusted()
            }
            .onEnded { _ in
                pinchStart = nil
            }
    }

    // MARK: - 疊在上面的資訊

    @ViewBuilder
    private var stateOverlay: some View {
        if model.scene == nil || model.scene?.nodes.isEmpty == true {
            if let error = model.error {
                HubErrorState(error: error) { await model.load(store: store, searchText: searchText) }
            } else if model.isLoading || model.loadedKey == nil {
                ProgressView("正在整理記憶圖譜")
                    .accessibilityIdentifier("memoryGraphLoading")
            } else if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if model.query.isFiltered {
                HubEmptyState(title: "沒有符合的記憶", systemImage: "line.3.horizontal.decrease.circle", message: "換個分類或分享範圍試試。")
            } else {
                HubEmptyState(
                    title: "圖譜是空的",
                    systemImage: "point.3.connected.trianglepath.dotted",
                    message: model.query.includePrivate ? "還沒有記憶。" : "還沒有可以顯示的記憶。私人記憶預設隱藏，可以從左上角的篩選打開。"
                )
            }
        }
    }

    @ViewBuilder
    private var topOverlay: some View {
        if let graph = model.graph, let scene = model.scene, !scene.nodes.isEmpty {
            VStack(spacing: HubSpacing.xs) {
                HStack(spacing: HubSpacing.xs) {
                    Text("\(scene.memoryIndex.count) 筆・\(scene.groups.count) 分類・\(scene.relationCount) 關聯")
                        .monospacedDigit()
                    if !model.query.effectiveIncludePrivate {
                        Label("私人已隱藏", systemImage: "lock")
                            .labelStyle(.titleAndIcon)
                    }
                    if model.isRelationFiltered {
                        Label("線已篩選", systemImage: "line.3.horizontal.decrease")
                            .labelStyle(.titleAndIcon)
                    }
                    if model.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, HubSpacing.s)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("memoryGraphStats")

                if graph.truncated {
                    notice(
                        icon: "exclamationmark.triangle",
                        text: "圖譜最多顯示 \(MemoryGraph.nodeLimit) 筆記憶\(graph.total.map { "（共 \($0.formatted()) 筆）" } ?? "")。請用搜尋或篩選縮小範圍。"
                    )
                    .accessibilityIdentifier("memoryGraphTruncated")
                }
                if graph.hiddenLinkCount > 0 {
                    notice(icon: "link", text: "有 \(graph.hiddenLinkCount) 條關聯連到不在圖上的記憶，沒有畫出來。")
                }
                if let error = model.error {
                    notice(icon: error.presentation.systemImage, text: "更新失敗：\(error.presentation.title)。顯示的是上次的圖。")
                }
            }
            .padding(.top, HubSpacing.xs)
            .padding(.horizontal, HubSpacing.m)
        }
    }

    private func notice(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .padding(.horizontal, HubSpacing.s)
            .padding(.vertical, HubSpacing.xs)
            .glassEffect(.regular.tint(.orange.opacity(0.15)), in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
    }

    @ViewBuilder
    private var controls: some View {
        if let scene = model.scene, !scene.nodes.isEmpty {
            GlassEffectContainer(spacing: HubSpacing.xs) {
                VStack(spacing: HubSpacing.xs) {
                    Button {
                        model.recenter()
                    } label: {
                        Text(Double(model.zoomPercent) / 100, format: .percent.precision(.fractionLength(0)))
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: 36, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel("縮放 \((Double(model.zoomPercent) / 100).formatted(.percent.precision(.fractionLength(0))))")
                    .accessibilityHint("重新置中")
                    .accessibilityIdentifier("graphZoomLabel")
                    controlButton("plus.magnifyingglass", label: "放大") { model.zoom(by: 1.35) }
                    controlButton("minus.magnifyingglass", label: "縮小") { model.zoom(by: 1 / 1.35) }
                    relationFilterMenu
                    controlButton("scope", label: "重新置中", identifier: "graphRecenterButton") { model.recenter() }
                    controlButton("list.bullet", label: "節點清單", identifier: "graphNodeListButton") { sheet = .nodeList }
                    controlButton("info.circle", label: "圖例", identifier: "graphLegendButton") { showingLegend = true }
                        .popover(isPresented: $showingLegend) {
                            MemoryGraphLegend(scene: scene)
                                .presentationCompactAdaptation(.popover)
                        }
                }
            }
            .padding(HubSpacing.m)
        }
    }

    /// 只顯示某幾種關聯、隱藏分類虛線（只影響畫面，節點位置不變）。
    private var relationFilterMenu: some View {
        Menu {
            Section("關聯（實線）") {
                ForEach(model.relationKinds, id: \.rawValue) { relation in
                    Toggle(isOn: Binding(
                        get: { model.showsRelation(relation) },
                        set: { _ in model.toggleRelation(relation) }
                    )) {
                        Label(relation.label, systemImage: relation.systemImage)
                    }
                }
                if model.relationKinds.isEmpty {
                    Text("圖上沒有關聯")
                }
            }
            Section("分類（虛線，不是關聯）") {
                Toggle(isOn: Binding(get: { model.showCategoryLines }, set: { model.showCategoryLines = $0 })) {
                    Label("顯示分類虛線", systemImage: "ellipsis")
                }
            }
            if model.isRelationFiltered {
                Button("全部顯示", systemImage: "arrow.counterclockwise") {
                    model.showAllRelations()
                }
            }
        } label: {
            Image(systemName: model.isRelationFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .font(.body.weight(.medium))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(model.isRelationFiltered ? "篩選連線（已套用）" : "篩選連線")
        .accessibilityIdentifier("graphRelationFilter")
    }

    private func controlButton(_ systemImage: String, label: String, identifier: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? label)
    }

    @ViewBuilder
    private var focusCard: some View {
        if let index = model.selectedIndex, let scene = model.scene, scene.nodes.indices.contains(index) {
            let node = scene.nodes[index]
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: HubSpacing.s) {
                    Circle()
                        .fill(MemoryPalette.color(node.groupIndex))
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Text(focusSubtitle(node, index: index, scene: scene))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let memory = node.memory {
                        Button("詳情") {
                            sheet = .memory(MemoryRoute(id: memory.id, title: memory.displayTitle))
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline.weight(.medium))
                    }
                    Button {
                        model.select(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("取消聚焦")
                }
                if let memory = node.memory {
                    focusDetails(memory)
                }
            }
            .padding(.horizontal, HubSpacing.s)
            .padding(.vertical, HubSpacing.xs)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
            .padding(HubSpacing.m)
            .frame(maxWidth: 360, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("graphFocusCard")
        }
    }

    /// 聚焦記憶的分享範圍、版本、更新時間、各種關聯數，以及伺服器有給才顯示的來源／作者／工具。
    @ViewBuilder
    private func focusDetails(_ memory: MemoryGraphNode) -> some View {
        let counts = model.relationCounts(for: memory.id)
        HubFlowLayout(spacing: 6) {
            MemoryVisibilityBadge(visibility: memory.visibility)
            if let revision = memory.revision {
                HubBadge(text: "版本 \(revision)", systemImage: "number")
            }
            if let updated = memory.updatedAt {
                HubBadge(text: HubTime.relative(updated), systemImage: "clock")
            }
            ForEach(counts, id: \.relation.rawValue) { item in
                HubBadge(text: "\(item.relation.label) \(item.count)", systemImage: item.relation.systemImage)
            }
        }
        if memory.hasProvenance {
            VStack(alignment: .leading, spacing: 2) {
                if let source = memory.source {
                    Label("來源：\(source.label)", systemImage: source.isNotion ? "doc.richtext" : "link")
                }
                if let author = memory.author {
                    Label("寫入：\(AgentIdentity(author).displayName)", systemImage: "person.crop.circle")
                }
                if let tool = memory.tool {
                    Label("經由：\(AgentCapability.label(for: tool))", systemImage: "wrench.and.screwdriver")
                }
                if let uses = memory.useCount {
                    Label("使用 \(uses.formatted()) 次\(memory.lastUsedAt.map { "・最後 \(HubTime.relative($0))" } ?? "")", systemImage: "chart.bar")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("graphFocusProvenance")
        }
    }

    private func focusSubtitle(_ node: MemoryGraphScene.Node, index: Int, scene: MemoryGraphScene) -> String {
        switch node.kind {
        case .memory:
            let count = scene.relationNeighbors(of: index).count
            return count == 0 ? "沒有關聯（分類相同不算）" : "\(count) 筆有關聯的記憶"
        case .hub(_, _, let shown, let server):
            if let server, server != shown {
                return "分類：圖上 \(shown) 筆，伺服器記錄 \(server) 筆"
            }
            return "分類：\(shown) 筆記憶"
        }
    }
}

/// 實際畫圖（純計算，方便預覽與測試）。
struct MemoryGraphRenderer {
    let scene: MemoryGraphScene
    let positions: [ForceLayout.Point]
    let scale: CGFloat
    let offset: CGSize
    let focus: Set<Int>?
    let selected: Int?
    var relationFilter: Set<String>? = nil
    var showCategoryLines = true

    private func screen(_ index: Int, in size: CGSize) -> CGPoint {
        let point = positions[index]
        return CGPoint(x: size.width / 2 + point.x * scale + offset.width, y: size.height / 2 + point.y * scale + offset.height)
    }

    private func radius(_ index: Int) -> CGFloat {
        let base = CGFloat(scene.nodes[index].radius) * scale
        return min(max(base, scene.nodes[index].isHub ? 5 : 2.5), 44)
    }

    private func inFocus(_ index: Int) -> Bool {
        focus?.contains(index) ?? true
    }

    func draw(in context: inout GraphicsContext, size: CGSize) {
        guard positions.count == scene.nodes.count else { return }
        let viewport = CGRect(origin: .zero, size: size).insetBy(dx: -60, dy: -60)
        let dimmed = focus != nil

        // 分類連線：虛線、很淡（只表示同分類，不是關聯）。
        var category = Path()
        var categoryFocused = Path()
        for edge in scene.edges where edge.link == nil && showCategoryLines {
            let a = screen(edge.source, in: size), b = screen(edge.target, in: size)
            if dimmed, inFocus(edge.source), inFocus(edge.target) {
                categoryFocused.move(to: a)
                categoryFocused.addLine(to: b)
            } else {
                category.move(to: a)
                category.addLine(to: b)
            }
        }
        let dash = StrokeStyle(lineWidth: 0.8, lineCap: .round, dash: [3, 4])
        context.stroke(category, with: .color(Color.secondary.opacity(dimmed ? 0.08 : 0.3)), style: dash)
        context.stroke(categoryFocused, with: .color(Color.secondary.opacity(0.55)), style: dash)

        // 關聯：實線，有方向的畫箭頭。
        for edge in scene.edges {
            guard let link = edge.link else { continue }
            if let relationFilter, !relationFilter.contains(link.relation.rawValue) { continue }
            let a = screen(edge.source, in: size), b = screen(edge.target, in: size)
            let highlighted = dimmed && inFocus(edge.source) && inFocus(edge.target)
            let color: Color = highlighted ? .accentColor : Color.primary.opacity(dimmed ? 0.1 : 0.42)
            var line = Path()
            line.move(to: a)
            line.addLine(to: b)
            context.stroke(line, with: .color(color), lineWidth: highlighted ? 2 : 1.2)
            if link.isDirected {
                let dx = b.x - a.x, dy = b.y - a.y
                let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
                let ux = dx / length, uy = dy / length
                let tip = CGPoint(x: b.x - ux * (radius(edge.target) + 2), y: b.y - uy * (radius(edge.target) + 2))
                let arrowSize: CGFloat = highlighted ? 8 : 6
                var arrow = Path()
                arrow.move(to: tip)
                arrow.addLine(to: CGPoint(x: tip.x - ux * arrowSize - uy * arrowSize * 0.55, y: tip.y - uy * arrowSize + ux * arrowSize * 0.55))
                arrow.addLine(to: CGPoint(x: tip.x - ux * arrowSize + uy * arrowSize * 0.55, y: tip.y - uy * arrowSize - ux * arrowSize * 0.55))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(color))
            }
        }

        // 節點：共用＝實心加外圈、個人＝實心、私人＝空心；分類中心＝淡底粗框。
        for index in scene.nodes.indices {
            let center = screen(index, in: size)
            guard viewport.contains(center) else { continue }
            let node = scene.nodes[index]
            let r = radius(index)
            let opacity: Double = dimmed && !inFocus(index) ? 0.18 : 1
            let color = MemoryPalette.color(node.groupIndex)
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let circle = Path(ellipseIn: rect)
            switch node.kind {
            case .hub:
                context.fill(circle, with: .color(color.opacity(0.2 * opacity)))
                context.stroke(circle, with: .color(color.opacity(opacity)), lineWidth: 2)
            case .memory(let memory):
                switch memory.visibility {
                case .private?:
                    context.fill(circle, with: .color(Color.hubBackground.opacity(opacity)))
                    context.stroke(circle, with: .color(color.opacity(opacity)), lineWidth: 1.6)
                case .shared?:
                    context.fill(circle, with: .color(color.opacity(opacity)))
                    let ring = Path(ellipseIn: rect.insetBy(dx: -2.5, dy: -2.5))
                    context.stroke(ring, with: .color(color.opacity(0.55 * opacity)), lineWidth: 1.2)
                default:
                    context.fill(circle, with: .color(color.opacity(opacity)))
                }
            }
            if index == selected {
                let ring = Path(ellipseIn: rect.insetBy(dx: -5, dy: -5))
                context.stroke(ring, with: .color(.accentColor), lineWidth: 2.5)
            }
        }

        // 標籤：分類中心一律標；記憶只標聚焦中的，或放大到看得清楚時（最多 80 個）。
        var labeled = 0
        for index in scene.nodes.indices {
            let node = scene.nodes[index]
            let center = screen(index, in: size)
            guard viewport.contains(center) else { continue }
            let show: Bool
            if node.isHub {
                show = scale > 0.22 && (!dimmed || inFocus(index))
            } else if dimmed {
                show = inFocus(index)
            } else {
                show = scale >= 1.25 && labeled < 80
            }
            guard show else { continue }
            if !node.isHub { labeled += 1 }
            let title = node.label.count > 18 ? String(node.label.prefix(17)) + "…" : node.label
            let text = Text(title)
                .font(node.isHub ? .caption.weight(.semibold) : .caption2)
                .foregroundStyle(node.isHub ? Color.primary : Color.secondary)
            context.draw(text, at: CGPoint(x: center.x, y: center.y + radius(index) + 3), anchor: .top)
        }
    }
}

/// 圖例：顏色＝分類、線＝關聯或同分類、形狀＝分享範圍。
struct MemoryGraphLegend: View {
    let scene: MemoryGraphScene

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubSpacing.s) {
                Text("圖例")
                    .font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    legendRow(Image(systemName: "line.diagonal"), "實線：伺服器記錄的關聯")
                    legendRow(Image(systemName: "arrow.up.right"), "箭頭：有方向的關聯（參考、延續、取代）")
                    legendRow(Image(systemName: "ellipsis"), "虛線：同一個分類（不是關聯）")
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    legendRow(Image(systemName: "circle.circle.fill"), "共用：實心加外圈")
                    legendRow(Image(systemName: "circle.fill"), "個人：實心")
                    legendRow(Image(systemName: "circle"), "私人：空心（預設隱藏）")
                    legendRow(Image(systemName: "circle.dashed.inset.filled"), "大圓：分類中心")
                }
                if !scene.groups.isEmpty {
                    Divider()
                    Text("分類")
                        .font(.subheadline.weight(.semibold))
                    ForEach(scene.groups) { group in
                        HStack(spacing: HubSpacing.xs) {
                            Circle()
                                .fill(MemoryPalette.color(group.colorIndex))
                                .frame(width: 10, height: 10)
                            Text(group.title)
                                .lineLimit(1)
                            Spacer(minLength: HubSpacing.s)
                            Text("\(group.shownCount)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(HubSpacing.m)
        }
        .frame(minWidth: 260, idealWidth: 300, maxHeight: 420)
    }

    private func legendRow(_ image: Image, _ text: String) -> some View {
        HStack(spacing: HubSpacing.xs) {
            image
                .frame(width: 20)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
        }
    }
}

/// 節點清單：VoiceOver 和不方便操作畫布時用；點了打開記憶詳情。
struct MemoryGraphNodeList: View {
    let model: MemoryGraphModel
    let open: (String, String) -> Void
    @State private var filter = ""

    var body: some View {
        NavigationStack {
            List {
                if let scene = model.scene {
                    ForEach(scene.groups) { group in
                        let items = memories(in: group.scope, scene: scene)
                        if !items.isEmpty {
                            Section {
                                ForEach(items, id: \.index) { item in
                                    row(item.node, index: item.index, scene: scene)
                                }
                            } header: {
                                Label(group.title, systemImage: "circle.fill")
                                    .foregroundStyle(MemoryPalette.color(group.colorIndex))
                            }
                        }
                    }
                    let orphans = memories(in: nil, scene: scene)
                    if !orphans.isEmpty {
                        Section("沒有分類") {
                            ForEach(orphans, id: \.index) { item in
                                row(item.node, index: item.index, scene: scene)
                            }
                        }
                    }
                }
            }
            .navigationTitle("節點清單")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "在圖上找記憶")
            .overlay {
                if let scene = model.scene, !filter.trimmingCharacters(in: .whitespaces).isEmpty,
                   scene.memoryIndex.values.allSatisfy({ index in scene.nodes[index].memory.map { !matches($0) } ?? true }) {
                    ContentUnavailableView.search(text: filter)
                }
            }
        }
    }

    /// 只在已經畫出來的節點裡找（標題、key、分類）；要找全部記憶請用上方的搜尋。
    private func matches(_ node: MemoryGraphNode) -> Bool {
        let text = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        return [node.displayTitle, node.memoryKey ?? "", node.scope ?? ""].contains { $0.localizedCaseInsensitiveContains(text) }
    }

    private func memories(in scope: String?, scene: MemoryGraphScene) -> [(index: Int, node: MemoryGraphNode)] {
        scene.memoryIndex.values
            .compactMap { index -> (index: Int, node: MemoryGraphNode)? in
                guard let node = scene.nodes[index].memory, matches(node) else { return nil }
                if let scope {
                    return node.scope == scope ? (index: index, node: node) : nil
                }
                let hasGroup = node.scope.map { scene.hubIndex[$0] != nil } ?? false
                return hasGroup ? nil : (index: index, node: node)
            }
            .sorted { $0.node.displayTitle.localizedStandardCompare($1.node.displayTitle) == .orderedAscending }
    }

    private func row(_ node: MemoryGraphNode, index: Int, scene: MemoryGraphScene) -> some View {
        Button {
            open(node.id, node.displayTitle)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(node.displayTitle)
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        MemoryVisibilityBadge(visibility: node.visibility)
                        let count = scene.relationNeighbors(of: index).count
                        if count > 0 {
                            Label("\(count)", systemImage: "link")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("\(count) 個關聯")
                        }
                    }
                }
                Spacer()
            }
        }
        .accessibilityIdentifier("graphNodeRow")
    }
}
