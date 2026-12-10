import AtmosCore
import CoreGraphics
import Foundation

/// 雷達地圖的資料：CWA 雷達合成回波（O-A0059-001 最新、history/ 的歷史檔）、
/// QPESUMS 過去 1 小時雨量（O-B0045-001）、未來 1 小時雨量預報（F-B0046-001）。
///
/// 只用 HTTP Range 讀台灣附近、每 2 格取 1 格（一張約 0.5 MB，全檔 8.9 MB）。
/// 歷史檔不會變：存成很小的二進位檔（每格 1 byte）放在 Caches，下次打開只抓新的那幾張。
actor RadarProvider {
    static let shared = RadarProvider()

    enum Layer: String, CaseIterable, Identifiable, Sendable {
        case reflectivity, rainfallPast, rainfallNext
        var id: String { rawValue }
        var title: String {
            switch self {
            case .reflectivity: "雷達回波"
            case .rainfallPast: "過去 1 小時雨量"
            case .rainfallNext: "未來 1 小時雨量"
            }
        }
        var detail: String {
            switch self {
            case .reflectivity: "CWA 雷達整合回波，每 10 分鐘"
            case .rainfallPast: "CWA QPESUMS 雷達估計，不是雨量站實測"
            case .rainfallNext: "CWA 雷達定量降雨預報（官方）"
            }
        }
        var systemImage: String {
            switch self {
            case .reflectivity: "dot.radiowaves.left.and.right"
            case .rainfallPast: "drop.fill"
            case .rainfallNext: "drop.circle"
            }
        }
    }

    private let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Atmos/Radar", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private var memory: [String: SparseGrid] = [:]
    private var latestChecked: (time: Date, at: Date)?

    /// 最新一張雷達圖的時間（只讀檔頭 2 KB）。2 分鐘內問過就不再問。
    func latestTime() async throws -> Date {
        if let l = latestChecked, Date().timeIntervalSince(l.at) < 120 { return l.time }
        let src = HTTPRangeSource(url: Endpoints.s3("Observation/O-A0059-001.json"))
        let head = try await src.bytes(0...2047)
        Usage.shared.add(head.count, source: "radar-head")
        guard let h = GridHeader.parse(head) else { throw GridReadError.badHeader }
        latestChecked = (h.dateTime, Date())
        return h.dateTime
    }

    /// 某個時間的回波。`isLatest` 用即時檔（JSON），其他用歷史檔（XML）。
    func reflectivity(at time: Date, isLatest: Bool, region: RadarRegion = .taiwan) async throws -> SparseGrid {
        let key = "dbz-\(region.cacheKey)-\(Int(time.timeIntervalSince1970))"
        if let hit = memory[key] { return hit }
        if let disk = load(key, product: .radarReflectivity, region: region, time: time) {
            memory[key] = disk
            return disk
        }
        let url = isLatest ? Endpoints.s3("Observation/O-A0059-001.json") : Endpoints.radarHistory(at: time)
        let grid = try await readSparse(.radarReflectivity, url: url, region: region, headerLength: isLatest ? 2048 : 4096)
        // 即時檔可能在讀的時候換成下一張：時間不對就不要存成這個時間
        guard abs(grid.dateTime.timeIntervalSince(time)) < 60 else { return grid }
        memory[key] = grid
        save(key, grid)
        trimMemory()
        return grid
    }

    /// 過去 1 小時雨量或未來 1 小時雨量（各只有最新一張）。
    func rainfall(_ layer: Layer) async throws -> SparseGrid {
        let (product, path): (GridProduct, String) = layer == .rainfallPast
            ? (.rainfallEstimate1h, "Observation/O-B0045-001.json")
            : (.rainfallForecast1h, "Forecast/F-B0046-001.json")
        return try await readSparse(product, url: Endpoints.s3(path), region: .taiwanRainfall, headerLength: 2048)
    }

    private func readSparse(_ product: GridProduct, url: URL, region: RadarRegion, headerLength: Int) async throws -> SparseGrid {
        var lastError: Error = NetError.changed
        for _ in 0..<2 {
            let source = HTTPRangeSource(url: url)
            do {
                let g = try await GridReader(source: source, product: product, headerLength: headerLength)
                    .readSparse(region.window, stride: region.stride)
                Usage.shared.add(source.bytesReceived, source: "radar")
                return g
            } catch NetError.changed {
                lastError = NetError.changed
            }
        }
        throw lastError
    }

    // MARK: - 快取（每格 1 byte：dBZ 取整，-128＝缺值）

    private func save(_ key: String, _ g: SparseGrid) {
        var bytes = [UInt8](repeating: 0, count: g.values.count)
        for (i, v) in g.values.enumerated() {
            let b: Int8 = v.map { Int8(clamping: Int($0.rounded())) } ?? -128
            bytes[i] = UInt8(bitPattern: b == -128 && v != nil ? -127 : b)
        }
        try? Data(bytes).write(to: cacheDir.appendingPathComponent(key + ".bin"), options: .atomic)
    }

    private func load(_ key: String, product: GridProduct, region: RadarRegion, time: Date) -> SparseGrid? {
        guard let data = try? Data(contentsOf: cacheDir.appendingPathComponent(key + ".bin")) else { return nil }
        let width = (region.window.width - 1) / region.stride + 1
        let height = (region.window.height - 1) / region.stride + 1
        guard data.count == width * height else { return nil }
        let values: [Double?] = data.map { b in
            let v = Int8(bitPattern: b)
            return v == -128 ? nil : Double(v)
        }
        return SparseGrid(product: product, dateTime: time, window: region.window, stride: region.stride,
                          width: width, height: height, values: values)
    }

    private func trimMemory() {
        if memory.count > 30 { memory.removeAll() }
    }

    /// 刪掉超過 1 天的快取檔。
    func pruneDisk() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-86400)
        for f in files {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if d < cutoff { try? fm.removeItem(at: f) }
        }
    }
}

/// 點陣 → CGImage（未預乘 alpha 的 RGBA）。
enum RadarImage {
    static func cgImage(_ r: RadarRaster) -> CGImage? {
        guard r.width > 0, r.height > 0,
              let provider = CGDataProvider(data: Data(r.pixels) as CFData) else { return nil }
        return CGImage(width: r.width, height: r.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: r.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func reflectivity(_ g: SparseGrid) -> (CGImage, GeoBounds)? {
        let r = RadarRaster.render(g) { RadarColorScale.displayColor(dBZ: $0) }
        return cgImage(r).map { ($0, r.bounds) }
    }

    static func rainfall(_ g: SparseGrid) -> (CGImage, GeoBounds)? {
        let r = RadarRaster.render(g) { RainfallColorScale.color(mm: $0) }
        return cgImage(r).map { ($0, r.bounds) }
    }
}
