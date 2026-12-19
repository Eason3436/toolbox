import Foundation
import Observation
import FootprintCore

/// 足跡修復器的狀態：匯入 → 路網 → 修復 → 比較／手動修正 → 匯出。
/// 足跡只在這台裝置上處理；只有使用者按「下載道路」並同意後，才會送出方格範圍（不含足跡）；
/// 使用者要求看 Apple 地圖參考路線並同意後，才會送出那一段的兩個端點（不含時間）。
@Observable
@MainActor
final class FootprintModel {
    enum Phase: Equatable {
        case setup
        case working
        case done
    }

    enum SpacingChoice: String, CaseIterable {
        case corners, every20, every10
        var label: String {
            switch self {
            case .corners: return "轉折點"
            case .every20: return "每 20 m"
            case .every10: return "每 10 m"
            }
        }
        var spacing: RepairOptions.Spacing {
            switch self {
            case .corners: return .corners
            case .every20: return .every(20)
            case .every10: return .every(10)
            }
        }
    }

    enum FallbackChoice: String, CaseIterable {
        case automatic, car, walking, cycling, train
        var label: String {
            switch self {
            case .automatic: return "依速度判斷"
            case .car: return "都當汽機車"
            case .walking: return "都當步行"
            case .cycling: return "都當自行車"
            case .train: return "都當火車"
            }
        }
        var fallback: RepairOptions.Fallback {
            switch self {
            case .automatic: return .automatic
            case .car: return .fixed(.car)
            case .walking: return .fixed(.walking)
            case .cycling: return .fixed(.cycling)
            case .train: return .fixed(.train)
            }
        }
    }

    enum RoadSourceChoice: String {
        case file, download
    }

    // 匯入
    var sources: [URL] = []
    var document: FootprintDocument?
    var importNotes: [String] = []

    // 路網
    var roadSource: RoadSourceChoice = .file
    var mapFiles: [RoadMapFile] = []
    var selectedMap: URL?

    // 設定
    var spacing: SpacingChoice = .corners
    var fallback: FallbackChoice = .automatic
    var relocateOutliers = true

    // 執行
    var phase: Phase = .setup
    var progress: Double = 0
    var status = ""
    var errorMessage: String?
    var task: Task<Void, Never>?

    // 結果
    var result: RepairResult?
    private(set) var history: [RepairResult] = []
    private var engine: RepairEngine?
    /// 這次用的路網說明（顯示 OSM 授權用）。
    var roadNote = ""
    /// Apple 地圖參考路線：只暫時顯示，不放進修復結果、復原紀錄或匯出的檔案。
    var reference: AppleMapsReference.Route?
    var referenceLoading = false
    var referenceError: String?
    private var referenceTask: Task<Void, Never>?

    var options: RepairOptions {
        var o = RepairOptions()
        o.spacing = spacing.spacing
        o.fallback = fallback.fallback
        o.relocateOutliers = relocateOutliers
        return o
    }

    init() {
        reloadMaps()
    }

    // MARK: 匯入

    /// GPX 和時間軸 JSON 可以一起匯入：有 GPX 時，時間軸只用來判斷交通方式。
    func importFiles(_ urls: [URL]) {
        var gpxDocs: [FootprintDocument] = []
        var timelines: [FootprintDocument] = []
        var notes: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                if FootprintFiles.isGPX(url: url, data: data) {
                    let r = try GPX.read(data)
                    gpxDocs.append(r.document)
                    if r.skippedWithoutTime > 0 { notes.append("「\(url.lastPathComponent)」有 \(r.skippedWithoutTime) 個點沒有時間，略過。") }
                } else {
                    timelines.append(try GoogleTimeline.read(data))
                }
            } catch {
                notes.append("「\(url.lastPathComponent)」：\(error.localizedDescription)")
            }
        }
        var doc: FootprintDocument?
        if !gpxDocs.isEmpty {
            var d = gpxDocs[0]
            for other in gpxDocs.dropFirst() { d.merge(other) }
            d.activities = timelines.flatMap(\.activities).sorted { $0.start < $1.start }
            if !timelines.isEmpty { notes.append("有 GPX 時，時間軸只用來判斷每一段的交通方式。") }
            doc = d
        } else if !timelines.isEmpty {
            var d = timelines[0]
            for other in timelines.dropFirst() { d.merge(other) }
            doc = d
        }
        sources = urls
        document = doc
        importNotes = notes
        result = nil
        history = []
        engine = nil
        phase = .setup
    }

    var documentSummary: String {
        guard let d = document else { return "" }
        let days = d.tracks.count
        return "\(days) 條軌跡 · \(d.pointCount.formatted()) 個點" + (d.activities.isEmpty ? "" : " · \(d.activities.count.formatted()) 段移動")
    }

    // MARK: 路網檔案

    func reloadMaps() {
        mapFiles = RoadMapStore.list()
        if selectedMap == nil || !mapFiles.contains(where: { $0.url == selectedMap }) {
            selectedMap = mapFiles.first?.url
        }
    }

    func importMap(_ urls: [URL]) {
        for url in urls {
            do {
                let saved = try RoadMapStore.add(url)
                selectedMap = saved
            } catch {
                errorMessage = "無法加入路網檔：\(error.localizedDescription)"
            }
        }
        reloadMaps()
    }

    func deleteMap(_ file: RoadMapFile) {
        try? FileManager.default.removeItem(at: file.url)
        reloadMaps()
    }

    /// 下載道路會送出的方格數。
    var downloadTileCount: Int {
        guard let d = document else { return 0 }
        return RoadDownloader.tiles(for: d).count
    }

    // MARK: 修復

    var canRun: Bool {
        document != nil && (roadSource == .download || selectedMap != nil) && phase != .working
    }

    func run() {
        guard let document else { return }
        let options = options
        let source = roadSource
        let map = selectedMap
        phase = .working
        progress = 0
        status = "讀取路網…"
        errorMessage = nil
        task = Task {
            do {
                let profiles = RepairEngine.profiles(for: document, options: options)
                let extract: OSMExtract
                switch source {
                case .file:
                    guard let map else { throw FootprintError("請先選路網檔。") }
                    extract = try await RoadMapStore.load(map, for: document) { p in
                        Task { @MainActor in self.progress = p * 0.8 }
                    }
                    roadNote = "路網：\(map.lastPathComponent)（道路、軌道 © OpenStreetMap 貢獻者）"
                case .download:
                    extract = try await RoadDownloader.download(for: document) { done, total in
                        Task { @MainActor in
                            self.progress = Double(done) / Double(max(total, 1)) * 0.8
                            self.status = "下載道路 \(done)/\(total)…"
                        }
                    }
                    roadNote = "路網：OpenStreetMap 道路與軌道（© OpenStreetMap 貢獻者）"
                }
                try Task.checkCancellation()
                status = "比對道路…"
                progress = 0.85
                let (engine, result) = try await Task.detached(priority: .userInitiated) { () throws -> (RepairEngine, RepairResult) in
                    let engine = RepairEngine(extract: extract, profiles: profiles)
                    guard engine.edgeCount > 0 else {
                        throw FootprintError("路網檔裡沒有足跡經過的道路。請確認路網檔涵蓋這段足跡的地區。")
                    }
                    let result = engine.repair(document, options: options, isCancelled: { Task.isCancelled })
                    return (engine, result)
                }.value
                try Task.checkCancellation()
                self.engine = engine
                self.result = result
                self.history = []
                self.reference = nil
                phase = .done
                progress = 1
            } catch is CancellationError {
                phase = .setup
            } catch {
                errorMessage = error.localizedDescription
                phase = .setup
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .setup
    }

    /// 換了設定（補點方式）只要重算輸出，不用重新匹配。
    func applySpacing() {
        result?.options.spacing = spacing.spacing
    }

    // MARK: 手動修正（每一步都可以復原）

    private func edit(_ change: (RepairEngine, inout RepairResult) -> Void) {
        guard let engine, var r = result else { return }
        history.append(r)
        if history.count > 50 { history.removeFirst() }
        change(engine, &r)
        result = r
    }

    /// 改交通方式：只改這幾段，用對應的路網（道路或軌道）重新匹配。
    func setMode(segment: Int, legs: ClosedRange<Int>, mode: TravelMode) {
        edit { $0.setMode(&$1, segment: segment, legs: legs, mode: mode) }
        clearReference()
    }

    /// 跟這段相鄰、交通方式一樣的連續段（一起改用）。
    func sameModeRun(segment s: Int, containing k: Int) -> ClosedRange<Int> {
        guard let legs = result?.segments[s].legs, legs.indices.contains(k) else { return k...k }
        let mode = legs[k].mode
        var lo = k, hi = k
        while lo > 0, legs[lo - 1].mode == mode { lo -= 1 }
        while hi + 1 < legs.count, legs[hi + 1].mode == mode { hi += 1 }
        return lo...hi
    }

    func drawManually(segment: Int, leg: Int) {
        edit { $0.drawManually(&$1, segment: segment, leg: leg) }
    }

    func followNetwork(segment: Int, leg: Int) {
        edit { $0.followNetwork(&$1, segment: segment, leg: leg) }
    }

    func moveVia(segment: Int, leg: Int, via: Int, to c: Coordinate) {
        edit { $0.moveVia(&$1, segment: segment, leg: leg, via: via, to: c) }
    }

    func removeVia(segment: Int, leg: Int, via: Int) {
        edit { $0.removeVia(&$1, segment: segment, leg: leg, via: via) }
    }

    // MARK: Apple 地圖參考路線（只顯示，不儲存）

    /// 這段可以向 Apple 地圖要參考路線嗎（只有開車、步行、自行車；軌道、飛機、船沒有）。
    func canRequestReference(segment s: Int, leg k: Int) -> Bool {
        guard let segs = result?.segments, segs.indices.contains(s), segs[s].legs.indices.contains(k) else { return false }
        return AppleMapsReference.transportType(for: segs[s].legs[k].mode) != nil
    }

    /// 使用者同意後才呼叫：送出這段兩端的座標（修正後的位置，不含時間）給 Apple 地圖。
    func requestReference(segment s: Int, leg k: Int) {
        guard let segs = result?.segments, segs.indices.contains(s), segs[s].legs.indices.contains(k),
              let type = AppleMapsReference.transportType(for: segs[s].legs[k].mode) else { return }
        let a = segs[s].anchors[k].corrected, b = segs[s].anchors[k + 1].corrected
        referenceTask?.cancel()
        reference = nil
        referenceError = nil
        referenceLoading = true
        referenceTask = Task {
            do {
                let route = try await AppleMapsReference.route(from: a, to: b, type: type, segment: s, leg: k)
                try Task.checkCancellation()
                reference = route
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                referenceError = AppleMapsReference.message(for: error)
            }
            referenceLoading = false
        }
    }

    /// 修正、復原、換段或離開畫面時清掉（參考線不跟著存）。
    func clearReference() {
        referenceTask?.cancel()
        referenceTask = nil
        referenceLoading = false
        reference = nil
        referenceError = nil
    }

    func moveAnchor(segment: Int, anchor: Int, to c: Coordinate) {
        edit { $0.moveAnchor(&$1, segment: segment, anchor: anchor, to: c) }
        clearReference()  // 端點換了，參考線對不上
    }

    func addVia(segment: Int, leg: Int, near: Coordinate, to c: Coordinate) {
        edit { $0.addVia(&$1, segment: segment, leg: leg, near: near, to: c) }
    }

    func keepStraight(segment: Int, leg: Int) {
        edit { $0.keepStraight(&$1, segment: segment, leg: leg) }
    }

    func resetLeg(segment: Int, leg: Int) {
        edit { $0.resetLeg(&$1, segment: segment, leg: leg) }
    }

    func resetSegment(_ segment: Int) {
        edit { $0.resetSegment(&$1, segment: segment) }
        clearReference()
    }

    var canUndo: Bool { !history.isEmpty }

    func undo() {
        guard let last = history.popLast() else { return }
        result = last
        clearReference()
    }

    // MARK: 匯出

    /// 寫成新的 GPX（原檔不動）。
    func exportGPX(includeTags: Bool) throws -> URL {
        guard let result else { throw FootprintError("還沒有修復結果。") }
        var r = result
        r.options.spacing = spacing.spacing
        let data = GPX.write(r.output(), options: GPX.WriteOptions(includeRepairTags: includeTags))
        let dir = try Workspace.newDirectory("Footprint")
        let base = (sources.first?.deletingPathExtension().lastPathComponent ?? "足跡") + "-修復"
        let url = Workspace.uniqueURL(in: dir, base: base, ext: "gpx")
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// 判斷檔案是不是足跡（首頁「可以做的事」用）。
enum FootprintFiles {
    static func isGPX(url: URL, data: Data? = nil) -> Bool {
        if url.pathExtension.lowercased() == "gpx" { return true }
        guard let data else { return false }
        let head = String(decoding: data.prefix(512), as: UTF8.self)
        return head.contains("<gpx")
    }

    /// GPX，或看起來像 Google 時間軸的 JSON。
    static func isCandidate(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "gpx" { return true }
        guard ext == "json", let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 64 * 1024)) ?? Data(), as: UTF8.self)
        return ["semanticSegments", "timelinePath", "timelineObjects", "latitudeE7", "\"activity\"", "\"visit\""].contains { head.contains($0) }
    }
}
