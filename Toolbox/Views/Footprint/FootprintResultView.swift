import SwiftUI
import MapKit
import FootprintCore

/// 修復結果：修復前／後／疊加比較、逐段檢查、拖曳修正、匯出 GPX。
struct FootprintResultView: View {
    @Bindable var model: FootprintModel
    @State private var compare = "both"
    @State private var segmentIndex = 0
    @State private var editing = false
    @State private var selectedLeg: Int?
    @State private var camera: MapCameraPosition = .automatic
    @State private var cameraTick = 0
    @State private var showIssues = false
    @State private var includeTags = true
    @State private var exported: URL?
    @State private var exportError: String?

    private var result: RepairResult? { model.result }

    private var segment: SegmentResult? {
        guard let r = result, r.segments.indices.contains(segmentIndex) else { return nil }
        return r.segments[segmentIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            if let result, !result.segments.isEmpty {
                mapArea
                    .overlay(alignment: .top) { compareBar }
                panel(result)
            } else {
                ContentUnavailableView("沒有可以修復的路段", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                       description: Text("這份足跡沒有可以修復的移動段落。"))
            }
        }
        .tbGroundBackground()
        .navigationTitle("修復結果")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.undo()
                    selectedLeg = nil
                } label: {
                    Label("復原", systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.canUndo)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(editing ? "完成" : "修正") {
                    withAnimation(.snappy) {
                        editing.toggle()
                        if !editing { selectedLeg = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $showIssues) { issuesSheet }
        .sheet(isPresented: Binding(get: { exported != nil }, set: { if !$0 { exported = nil } })) {
            if let exported { ExportSheet(url: exported) }
        }
        .alert("無法匯出", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .onAppear { focus(on: segmentIndex) }
        .onDisappear { model.clearReference() }
        .onChange(of: selectedLeg) { model.clearReference() }
        .onChange(of: segmentIndex) { model.clearReference() }
        .sensoryFeedback(.selection, trigger: selectedLeg)
        .sensoryFeedback(.impact(weight: .light), trigger: model.history.count)
    }

    // MARK: 地圖

    private var mapArea: some View {
        MapReader { proxy in
            ZStack {
                Map(position: $camera, interactionModes: .all) {
                    mapContent
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .onMapCameraChange(frequency: .continuous) { _ in cameraTick &+= 1 }
                .onTapGesture { location in
                    guard editing, let c = proxy.convert(location, from: .local) else { return }
                    selectLeg(near: Coordinate(latitude: c.latitude, longitude: c.longitude), proxy: proxy)
                }
                if editing, let segment {
                    handles(segment, proxy: proxy)
                        .id(cameraTick)
                }
            }
            .coordinateSpace(.named("map"))
        }
    }

    @MapContentBuilder
    private var mapContent: some MapContent {
        if let segment {
            if compare != "after" {
                MapPolyline(coordinates: segment.anchors.map { $0.point.coordinate.clLocation })
                    .stroke(Color.tbInkSecondary.opacity(0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [6, 5]))
            }
            if compare != "before" {
                ForEach(Array(segment.legs.enumerated()), id: \.offset) { k, leg in
                    MapPolyline(coordinates: leg.geometry.map(\.clLocation))
                        .stroke(color(for: leg, selected: selectedLeg == k),
                                style: StrokeStyle(lineWidth: selectedLeg == k ? 7 : 5, lineCap: .round, lineJoin: .round,
                                                   dash: leg.status.isRepaired ? [] : [2, 6]))
                }
            }
            if let ref = model.reference, ref.segment == segmentIndex {
                // Apple 地圖參考線：只暫時顯示，跟修復結果分開畫。
                MapPolyline(coordinates: ref.coordinates.map(\.clLocation))
                    .stroke(Color.tbInk.opacity(0.55), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [10, 6]))
            }
            if !editing {
                ForEach(Array(segment.anchors.enumerated()).filter { $0.offset == 0 || $0.offset == segment.anchors.count - 1 }, id: \.offset) { i, a in
                    Annotation(i == 0 ? "起點" : "終點", coordinate: (compare == "before" ? a.point.coordinate : a.corrected).clLocation) {
                        Circle()
                            .fill(i == 0 ? Color.tbAccent : Color.tbInk)
                            .stroke(Color.tbSurface, lineWidth: 2)
                            .frame(width: 12, height: 12)
                    }
                }
            }
        }
    }

    private func color(for leg: LegResult, selected: Bool) -> Color {
        if selected { return .tbInk }
        switch leg.status {
        case .repaired: return leg.isManual ? .tbAccent.opacity(0.75) : .tbAccent
        case .lowConfidence: return .tbWarning
        case .unchanged: return .tbInkTertiary
        }
    }

    /// 編輯時的拖曳把手：原始點（可拖到正確位置，時間不變）和選取路段的中點（拖了加經過點）。
    @ViewBuilder
    private func handles(_ segment: SegmentResult, proxy: MapProxy) -> some View {
        let anchors = visibleAnchors(segment, proxy: proxy)
        ForEach(anchors, id: \.self) { i in
            if let p = proxy.convert(segment.anchors[i].corrected.clLocation, to: .named("map")) {
                DragHandle(position: p, style: segment.anchors[i].status == .manual ? .manual : .anchor) { end in
                    guard let c = proxy.convert(end, from: .named("map")) else { return }
                    model.moveAnchor(segment: segmentIndex, anchor: i, to: Coordinate(latitude: c.latitude, longitude: c.longitude))
                }
                .accessibilityLabel("原始定位點，\(segment.anchors[i].point.time.formatted(date: .omitted, time: .standard))")
            }
        }
        if let k = selectedLeg, segment.legs.indices.contains(k) {
            let leg = segment.legs[k]
            ForEach(leg.vias.indices, id: \.self) { v in
                if let p = proxy.convert(leg.vias[v].clLocation, to: .named("map")) {
                    DragHandle(position: p, style: .via) { end in
                        guard let c = proxy.convert(end, from: .named("map")) else { return }
                        model.moveVia(segment: segmentIndex, leg: k, via: v, to: Coordinate(latitude: c.latitude, longitude: c.longitude))
                    }
                    .contextMenu {
                        Button("移除控制點", systemImage: "minus.circle", role: .destructive) {
                            model.removeVia(segment: segmentIndex, leg: k, via: v)
                        }
                    }
                    .accessibilityLabel("控制點 \((v + 1).formatted())")
                    .accessibilityAction(named: "移除控制點") { model.removeVia(segment: segmentIndex, leg: k, via: v) }
                }
            }
            let mid = midpoint(of: leg.geometry)
            if let p = proxy.convert(mid.clLocation, to: .named("map")) {
                DragHandle(position: p, style: .newVia) { end in
                    guard let c = proxy.convert(end, from: .named("map")) else { return }
                    model.addVia(segment: segmentIndex, leg: k, near: mid, to: Coordinate(latitude: c.latitude, longitude: c.longitude))
                }
                .accessibilityLabel("拖曳路線，加一個控制點")
            }
        }
    }

    /// 只畫畫面上看得到的把手，太多時只畫選取路段的兩端。
    private func visibleAnchors(_ segment: SegmentResult, proxy: MapProxy) -> [Int] {
        var visible: [Int] = []
        for (i, a) in segment.anchors.enumerated() {
            if let p = proxy.convert(a.corrected.clLocation, to: .named("map")), p.x > -20, p.y > -20, p.x < 2000, p.y < 2000 {
                visible.append(i)
            }
        }
        if visible.count <= 120 { return visible }
        if let k = selectedLeg { return [k, k + 1] }
        return []
    }

    private func midpoint(of g: [Coordinate]) -> Coordinate {
        let total = Geo.length(g)
        var acc = 0.0
        for (a, b) in zip(g, g.dropFirst()) {
            let d = Geo.distance(a, b)
            if acc + d >= total / 2, d > 0 { return Geo.interpolate(a, b, (total / 2 - acc) / d) }
            acc += d
        }
        return g.first ?? Coordinate(latitude: 0, longitude: 0)
    }

    private func selectLeg(near c: Coordinate, proxy: MapProxy) {
        guard let segment else { return }
        // 點擊容許範圍：畫面上約 24 pt。
        var tolerance = 60.0
        if let p = proxy.convert(c.clLocation, to: .local),
           let q = proxy.convert(CGPoint(x: p.x + 24, y: p.y), from: .local) {
            tolerance = Geo.distance(c, Coordinate(latitude: q.latitude, longitude: q.longitude))
        }
        var best: (Int, Double)?
        for (k, leg) in segment.legs.enumerated() {
            let d = Geo.distance(c, toPolyline: leg.geometry)
            if d < tolerance, d < (best?.1 ?? .infinity) { best = (k, d) }
        }
        withAnimation(.snappy) { selectedLeg = best?.0 }
    }

    private var compareBar: some View {
        CapsuleSegments(options: [ParamOption(value: "before", label: "修復前"),
                                  ParamOption(value: "after", label: "修復後"),
                                  ParamOption(value: "both", label: "疊加")],
                        selection: $compare)
            .padding(.horizontal, 20)
            .padding(.top, 8)
    }

    // MARK: 下方面板

    @ViewBuilder
    private func panel(_ result: RepairResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            segmentPicker(result)
            if editing {
                editPanel
            } else {
                statsRow(result)
                actions(result)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(Color.tbGround)
        .animation(.snappy, value: editing)
    }

    private func segmentPicker(_ result: RepairResult) -> some View {
        HStack {
            Menu {
                ForEach(Array(result.segments.enumerated()), id: \.offset) { i, s in
                    Button(title(for: s)) {
                        segmentIndex = i
                        selectedLeg = nil
                        focus(on: i)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(title(for: result.segments[min(segmentIndex, result.segments.count - 1)]))
                        .font(.headline)
                        .foregroundStyle(Color.tbInk)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.tbInkSecondary)
                }
            }
            Spacer()
            Text("\((segmentIndex + 1).formatted()) / \(result.segments.count.formatted())")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Color.tbInkSecondary)
        }
    }

    private func title(for s: SegmentResult) -> String {
        guard let first = s.anchors.first?.point.time, let last = s.anchors.last?.point.time else { return "路段" }
        let modes = Set(s.legs.compactMap { $0.mode?.label })
        let day = first.formatted(.dateTime.month(.abbreviated).day())
        let span = first.formatted(date: .omitted, time: .shortened) + "–" + last.formatted(date: .omitted, time: .shortened)
        return "\(day) \(span)" + (modes.isEmpty ? "" : " · " + modes.sorted().joined(separator: "、"))
    }

    private func statsRow(_ result: RepairResult) -> some View {
        let r = result.report
        return HStack(spacing: 0) {
            stat("\(r.repairedLegs.formatted())/\(r.legs.formatted())", "修好的段")
            stat("\(r.snapped.formatted())", "吸回路網的點")
            stat(Measurement(value: r.medianOffset, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))), "中位偏移")
            stat("\(r.inferredPoints.formatted())", "補上的點")
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(Color.tbInk)
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.tbInkSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func actions(_ result: RepairResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let issues = result.issues
            if !issues.isEmpty {
                Button {
                    showIssues = true
                } label: {
                    Label("\(issues.count.formatted()) 段需要確認", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.tbWarning)
                }
            }
            Toggle("附上修復標記", isOn: $includeTags)
                .font(.subheadline)
                .foregroundStyle(Color.tbInk)
            PrimaryButton(title: "匯出 GPX", systemImage: "square.and.arrow.up") { export() }
            Text("原始點的時間不變；補上的點是推估的路線，時間依預估通行時間分配，不是實際紀錄或當時的速度。飛機、渡輪和沒有路網的地方保留原軌跡。" + (model.roadNote.isEmpty ? "" : "\n" + model.roadNote))
                .font(.caption)
                .foregroundStyle(Color.tbInkSecondary)
        }
    }

    @ViewBuilder
    private var editPanel: some View {
        if let segment, let k = selectedLeg, segment.legs.indices.contains(k) {
            FootprintLegEditor(model: model, segmentIndex: segmentIndex, leg: k) {
                withAnimation(.snappy) { selectedLeg = nil }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("拖曳圓點把原始點移到正確位置（時間不變）。點一下路線選取那段，可以改交通方式、手繪，或拖中間的方塊加控制點。")
                    .font(.subheadline)
                    .foregroundStyle(Color.tbInkSecondary)
                Button("整段重設") { model.resetSegment(segmentIndex) }
                    .buttonStyle(.glass)
                    .font(.subheadline.weight(.medium))
            }
        }
    }

    private var issuesSheet: some View {
        NavigationStack {
            List {
                if let result {
                    ForEach(Array(result.issues.enumerated()), id: \.offset) { _, issue in
                        Button {
                            showIssues = false
                            segmentIndex = issue.segment
                            focus(on: issue.segment, leg: issue.leg)
                            editing = true
                            selectedLeg = issue.leg
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.note).foregroundStyle(Color.tbInk)
                                Text(FootprintLegEditor.summary(result.segments[issue.segment], issue.leg))
                                    .font(.subheadline)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.tbInkSecondary)
                            }
                        }
                        .listRowBackground(Color.tbSurface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .tbGroundBackground()
            .navigationTitle("需要確認")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { showIssues = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: 動作

    private func focus(on s: Int, leg: Int? = nil) {
        guard let result, result.segments.indices.contains(s) else { return }
        let seg = result.segments[s]
        let coords: [Coordinate]
        if let leg, seg.legs.indices.contains(leg) {
            coords = seg.legs[leg].geometry + [seg.anchors[leg].point.coordinate, seg.anchors[leg + 1].point.coordinate]
        } else {
            coords = seg.anchors.map(\.corrected) + seg.anchors.map(\.point.coordinate)
        }
        guard let box = Geo.bounds(of: coords, margin: 0) else { return }
        let center = CLLocationCoordinate2D(latitude: (box.minLatitude + box.maxLatitude) / 2,
                                            longitude: (box.minLongitude + box.maxLongitude) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((box.maxLatitude - box.minLatitude) * 1.4, 0.004),
                                    longitudeDelta: max((box.maxLongitude - box.minLongitude) * 1.4, 0.004))
        withAnimation(.snappy) { camera = .region(MKCoordinateRegion(center: center, span: span)) }
    }

    private func export() {
        do {
            exported = try model.exportGPX(includeTags: includeTags)
        } catch {
            exportError = error.localizedDescription
        }
    }
}

/// 可以拖曳的把手。拖曳時跟著手指，放開才回報（一次重新找路）。
private struct DragHandle: View {
    enum Style { case anchor, manual, via, newVia }
    let position: CGPoint
    let style: Style
    let onDrop: (CGPoint) -> Void
    @State private var offset: CGSize = .zero

    var body: some View {
        shape
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(x: position.x + offset.width, y: position.y + offset.height)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("map"))
                    .onChanged { offset = $0.translation }
                    .onEnded { value in
                        offset = .zero
                        onDrop(CGPoint(x: position.x + value.translation.width, y: position.y + value.translation.height))
                    }
            )
    }

    @ViewBuilder
    private var shape: some View {
        switch style {
        case .anchor:
            Circle().fill(Color.tbSurface).stroke(Color.tbAccent, lineWidth: 2.5).frame(width: 14, height: 14)
        case .manual:
            Circle().fill(Color.tbAccent).stroke(Color.tbSurface, lineWidth: 2).frame(width: 16, height: 16)
        case .via:
            RoundedRectangle(cornerRadius: 4).fill(Color.tbInk).stroke(Color.tbSurface, lineWidth: 2).frame(width: 18, height: 18)
        case .newVia:
            RoundedRectangle(cornerRadius: 4).fill(Color.tbSurface).stroke(Color.tbInk, lineWidth: 2).frame(width: 16, height: 16)
        }
    }
}

/// 匯出後：存到「檔案」或分享（例如給人生點點匯入）。
private struct ExportSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(url.lastPathComponent, systemImage: "doc")
                        .foregroundStyle(Color.tbInk)
                        .listRowBackground(Color.tbSurface)
                } footer: {
                    Text(Workspace.formattedSize(Workspace.fileSize(url)))
                        .foregroundStyle(Color.tbInkSecondary)
                }
                Section {
                    Button {
                        do {
                            try Workspace.saveToDocuments([url])
                            notice = "已存到「檔案」App › 我的 iPhone › 工具箱 › 輸出"
                        } catch {
                            notice = error.localizedDescription
                        }
                    } label: {
                        ExportLabel(title: "存到「檔案」", systemImage: "folder.badge.plus")
                    }
                    .listRowBackground(Color.tbSurface)
                    ShareLink(item: url) {
                        ExportLabel(title: "分享或用其他 App 打開", systemImage: "square.and.arrow.up")
                    }
                    .listRowBackground(Color.tbSurface)
                } footer: {
                    if let notice { Text(notice).foregroundStyle(Color.tbInkSecondary) }
                }
            }
            .scrollContentBackground(.hidden)
            .tbGroundBackground()
            .navigationTitle("匯出 GPX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .sensoryFeedback(.success, trigger: notice)
    }
}

extension Coordinate {
    var clLocation: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
