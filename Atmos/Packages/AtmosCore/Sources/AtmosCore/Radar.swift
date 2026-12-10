import Foundation

// MARK: - 色階

/// 一個 RGBA 顏色（0…255）。
public struct RGBA: Sendable, Equatable, Hashable {
    public var r: UInt8, g: UInt8, b: UInt8, a: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) { self.r = r; self.g = g; self.b = b; self.a = a }
}

/// 雷達回波色階。0–40 dBZ 是從 CWA 官方雷達圖（O-A0058-006）和同一時間的格點（O-A0059-001）
/// 逐格對照出來的（2026-12-10 22:40，每 1 dBZ 一個顏色）；40 dBZ 以上樣本太少，依 CWA 色條的走向補（標示為近似）。
public enum RadarColorScale {
    /// (dBZ, 顏色)：兩點之間線性內插、取整數 dBZ。
    static let stops: [(Double, RGBA)] = [
        (0, RGBA(0, 255, 255)), (14, RGBA(0, 0, 255)),
        (15, RGBA(0, 255, 0)), (25, RGBA(0, 150, 0)),
        (26, RGBA(51, 171, 0)), (30, RGBA(255, 255, 0)),
        (35, RGBA(255, 200, 0)), (36, RGBA(255, 184, 0)), (39, RGBA(255, 136, 0)),
        (43, RGBA(255, 72, 0)), (46, RGBA(255, 0, 0)), (50, RGBA(204, 0, 0)), (55, RGBA(150, 0, 0)),
        (56, RGBA(255, 0, 255)), (60, RGBA(153, 0, 255)), (65, RGBA(255, 255, 255)),
    ]

    /// 已經確認跟 CWA 一致的上限。
    public static let verifiedUpTo = 40.0
    /// 低於這個不畫（CWA 官方圖從 0 dBZ 開始畫）。
    public static let minimumDBZ = 0.0

    /// App 地圖上從這裡開始畫：10 dBZ 以下大多是晴空回波、地形與雜訊，整片青色會蓋掉地圖（CWA 官方圖從 0 開始）。
    public static let displayMinimumDBZ = 10.0

    /// 地圖用：低於 `displayMinimumDBZ` 透明。
    public static func displayColor(dBZ: Double) -> RGBA? {
        dBZ >= displayMinimumDBZ ? color(dBZ: dBZ) : nil
    }

    public static func color(dBZ: Double) -> RGBA? {
        guard dBZ >= minimumDBZ else { return nil }
        let v = dBZ.rounded()
        return interpolate(stops, v)
    }

    /// 圖例用的刻度。
    public static let legend: [Double] = [0, 10, 20, 30, 40, 50, 60]
}

/// 雨量色階（mm），門檻沿用 CWA 雨量圖的分級，顏色是 App 自訂的近似。
public enum RainfallColorScale {
    public static let thresholds: [(Double, RGBA)] = [
        (1, RGBA(155, 255, 255)), (2, RGBA(0, 207, 255)), (6, RGBA(1, 152, 255)), (10, RGBA(1, 101, 254)),
        (15, RGBA(48, 153, 1)), (20, RGBA(50, 255, 0)), (30, RGBA(248, 255, 0)), (40, RGBA(255, 203, 0)),
        (50, RGBA(255, 154, 0)), (70, RGBA(250, 3, 0)), (90, RGBA(204, 0, 3)), (110, RGBA(160, 0, 0)),
        (130, RGBA(152, 0, 154)), (150, RGBA(195, 4, 204)), (200, RGBA(248, 5, 243)), (300, RGBA(254, 203, 255)),
    ]

    public static func color(mm: Double) -> RGBA? {
        guard let c = thresholds.last(where: { mm >= $0.0 }) else { return nil }
        return c.1
    }
}

private func interpolate(_ stops: [(Double, RGBA)], _ v: Double) -> RGBA? {
    guard let first = stops.first, let last = stops.last else { return nil }
    if v <= first.0 { return first.1 }
    if v >= last.0 { return last.1 }
    for i in 0..<(stops.count - 1) {
        let (a, ca) = stops[i], (b, cb) = stops[i + 1]
        guard v >= a, v <= b else { continue }
        let t = b > a ? (v - a) / (b - a) : 0
        func mix(_ x: UInt8, _ y: UInt8) -> UInt8 { UInt8((Double(x) + (Double(y) - Double(x)) * t).rounded()) }
        return RGBA(mix(ca.r, cb.r), mix(ca.g, cb.g), mix(ca.b, cb.b), 255)
    }
    return last.1
}

// MARK: - 投影

/// Web Mercator 的 y（0…1，北在上）。MapKit 的 MKMapPoint 也是這個投影。
public enum Mercator {
    public static func y(latitude: Double) -> Double {
        let s = sin(latitude * .pi / 180)
        return 0.5 - log((1 + s) / (1 - s)) / (4 * .pi)
    }

    public static func latitude(y: Double) -> Double {
        let n = .pi - 2 * .pi * y
        return 180 / .pi * atan(0.5 * (exp(n) - exp(-n)))
    }
}

// MARK: - 稀疏讀取

/// 每 `stride` 列、每 `stride` 欄取一格的格點（雷達地圖用；台灣附近 480×480 格全讀要 2.5 MB）。
public struct SparseGrid: Sendable, Equatable {
    public var product: GridProduct
    public var dateTime: Date
    public var window: GridWindow
    public var stride: Int
    public var width: Int
    public var height: Int
    /// 南→北、西→東；nil＝缺值。
    public var values: [Double?]

    public init(product: GridProduct, dateTime: Date, window: GridWindow, stride: Int, width: Int, height: Int, values: [Double?]) {
        self.product = product
        self.dateTime = dateTime
        self.window = window
        self.stride = stride
        self.width = width
        self.height = height
        self.values = values
    }

    public subscript(col: Int, row: Int) -> Double? {
        guard col >= 0, col < width, row >= 0, row < height else { return nil }
        return values[row * width + col]
    }

    /// WGS84 邊界（格點中心往外半格，再從 TWD67 換回 WGS84）。
    public var bounds: GeoBounds {
        let spec = product.spec
        let res = spec.resolution
        let south = spec.originLatitude + Double(window.y0) * res - res * Double(stride) / 2
        let north = spec.originLatitude + Double(window.y0 + (height - 1) * stride) * res + res * Double(stride) / 2
        let west = spec.originLongitude + Double(window.x0) * res - res * Double(stride) / 2
        let east = spec.originLongitude + Double(window.x0 + (width - 1) * stride) * res + res * Double(stride) / 2
        let sw = Datum.wgs84(fromTWD67: Coordinate(latitude: south, longitude: west))
        let ne = Datum.wgs84(fromTWD67: Coordinate(latitude: north, longitude: east))
        return GeoBounds(south: sw.latitude, west: sw.longitude, north: ne.latitude, east: ne.longitude)
    }

    /// 某個 WGS84 座標上的值（地圖上點一下查詢用）。
    public func value(at c: Coordinate) -> Double? {
        let spec = product.spec
        let t = Datum.twd67(fromWGS84: c)
        let col = Int((((t.longitude - spec.originLongitude) / spec.resolution - Double(window.x0)) / Double(stride)).rounded())
        let row = Int((((t.latitude - spec.originLatitude) / spec.resolution - Double(window.y0)) / Double(stride)).rounded())
        return self[col, row]
    }
}

public struct GeoBounds: Sendable, Equatable, Codable {
    public var south: Double, west: Double, north: Double, east: Double
    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = south; self.west = west; self.north = north; self.east = east
    }
    public func contains(_ c: Coordinate) -> Bool {
        c.latitude >= south && c.latitude <= north && c.longitude >= west && c.longitude <= east
    }
}

extension GridReader {
    /// 每 `stride` 列讀一列（每列一個 Range 請求），每列再每 `stride` 格取一格。
    public func readSparse(_ window: GridWindow, stride: Int) async throws -> SparseGrid {
        let s = max(1, stride)
        let head = try await source.bytes(0...(headerLength - 1))
        guard let header = GridHeader.parse(head), let base = GridFormat.valuesBase(header: head) else {
            throw GridReadError.badHeader
        }
        guard header.spec == product.spec else { throw GridReadError.gridMismatch }
        let spec = header.spec
        let rowsY = Array(Swift.stride(from: window.y0, through: window.y1, by: s))
        let colsCount = (window.width - 1) / s + 1
        let rows = try await withThrowingTaskGroup(of: (Int, [Double]).self) { group in
            for y in rowsY {
                let range = GridFormat.byteRange(base: base, spec: spec, y: y, x0: window.x0, x1: window.x1)
                group.addTask {
                    let data = try await source.bytes(range)
                    return (y, GridFormat.decode(data))
                }
            }
            var out: [Int: [Double]] = [:]
            for try await (y, row) in group { out[y] = row }
            return out
        }
        var values: [Double?] = []
        values.reserveCapacity(rowsY.count * colsCount)
        for y in rowsY {
            let row = rows[y] ?? []
            guard row.count == window.width else {
                throw GridReadError.shortRow(y: y, expected: window.width, got: row.count)
            }
            for c in 0..<colsCount { values.append(product.interpret(row[c * s])) }
        }
        return SparseGrid(product: product, dateTime: header.dateTime, window: window, stride: s,
                          width: colsCount, height: rowsY.count, values: values)
    }
}

// MARK: - 點陣

/// 把格點畫成 RGBA 點陣，列已經換成 Mercator 間距（北在上），可以直接貼在 MapKit 的地圖矩形上。
public struct RadarRaster: Sendable, Equatable {
    public var width: Int
    public var height: Int
    /// RGBA，未預乘 alpha，北在上。
    public var pixels: [UInt8]
    public var bounds: GeoBounds

    /// - Parameters:
    ///   - grid: 稀疏格點
    ///   - scale: 數值 → 顏色（nil＝透明）
    ///   - alpha: 整體不透明度（0…255）
    public static func render(_ grid: SparseGrid, alpha: UInt8 = 255, scale: (Double) -> RGBA?) -> RadarRaster {
        let b = grid.bounds
        let w = grid.width
        // 輸出高度：讓 Mercator 下每列的高度接近一格
        let yN = Mercator.y(latitude: b.north), yS = Mercator.y(latitude: b.south)
        let h = max(1, grid.height)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let latSpan = b.north - b.south
        for j in 0..<h {
            // 第 j 列（從北往南）中心的 Mercator y → 緯度 → 來源列（南→北）
            let my = yN + (Double(j) + 0.5) / Double(h) * (yS - yN)
            let lat = Mercator.latitude(y: my)
            let srcRow = Int(((lat - b.south) / latSpan * Double(grid.height)).rounded(.down))
            let row = min(grid.height - 1, max(0, srcRow))
            for i in 0..<w {
                guard let v = grid.values[row * w + i], let c = scale(v) else { continue }
                let o = (j * w + i) * 4
                pixels[o] = c.r
                pixels[o + 1] = c.g
                pixels[o + 2] = c.b
                pixels[o + 3] = UInt8((Int(c.a) * Int(alpha)) / 255)
            }
        }
        return RadarRaster(width: w, height: h, pixels: pixels, bounds: b)
    }
}

// MARK: - 範圍與時間

/// 雷達地圖讀的範圍。全台（含金馬澎湖附近）用每 2 格取 1 格（約 2.8 公里），一張約 0.5 MB。
public struct RadarRegion: Sendable, Equatable, Hashable {
    public var window: GridWindow
    public var stride: Int
    public var name: String

    public init(window: GridWindow, stride: Int, name: String) {
        self.window = window
        self.stride = stride
        self.name = name
    }

    /// 118.6–122.6°E、21.7–26.4°N。
    public static let taiwan: RadarRegion = {
        let spec = GridSpec.radar
        let x0 = Int(((118.6 - spec.originLongitude) / spec.resolution).rounded())
        let x1 = Int(((122.6 - spec.originLongitude) / spec.resolution).rounded())
        let y0 = Int(((21.7 - spec.originLatitude) / spec.resolution).rounded())
        let y1 = Int(((26.4 - spec.originLatitude) / spec.resolution).rounded())
        return RadarRegion(window: GridWindow(x0: x0, y0: y0, width: x1 - x0 + 1, height: y1 - y0 + 1), stride: 2, name: "taiwan")
    }()

    /// 同一個範圍、換成雨量格點（441×561，原點不同）。
    public static let taiwanRainfall: RadarRegion = {
        let spec = GridSpec.rainfall
        let x0 = Int(((118.6 - spec.originLongitude) / spec.resolution).rounded())
        let x1 = Int(((122.6 - spec.originLongitude) / spec.resolution).rounded())
        let y0 = Int(((21.7 - spec.originLatitude) / spec.resolution).rounded())
        let y1 = Int(((26.4 - spec.originLatitude) / spec.resolution).rounded())
        return RadarRegion(window: GridWindow(x0: x0, y0: y0, width: x1 - x0 + 1, height: y1 - y0 + 1), stride: 2, name: "taiwan-rain")
    }()

    public var cacheKey: String { "\(name)-\(window.x0)-\(window.y0)-\(window.width)x\(window.height)-s\(stride)" }
}

public enum RadarTimeline {
    /// 雷達每 10 分鐘一張。從 `latest` 往回 `hours` 小時（含 latest），舊到新。
    public static func history(latest: Date, hours: Double) -> [Date] {
        let count = Int((hours * 6).rounded())
        return (0...count).reversed().map { latest.addingTimeInterval(-Double($0) * 600) }
    }

    /// 外延的未來時間（+10…+60 分鐘）。
    public static func future(from latest: Date, minutes: Int = 60) -> [Date] {
        Swift.stride(from: 10, through: minutes, by: 10).map { latest.addingTimeInterval(Double($0) * 60) }
    }
}

extension Nowcaster {
    /// 把整張稀疏格點照移動向量平移 `steps` 個 10 分鐘（外延畫面用；向量單位是原始格／10 分鐘）。
    /// 上游出了範圍的地方是 nil（不知道），不是 0。
    public static func advect(_ grid: SparseGrid, motion: MotionVector, steps: Int) -> SparseGrid {
        let dx = motion.dx * Double(steps) / Double(grid.stride)
        let dy = motion.dy * Double(steps) / Double(grid.stride)
        var out = [Double?](repeating: nil, count: grid.values.count)
        for row in 0..<grid.height {
            for col in 0..<grid.width {
                let sc = Int((Double(col) - dx).rounded()), sr = Int((Double(row) - dy).rounded())
                out[row * grid.width + col] = grid[sc, sr]
            }
        }
        var g = grid
        g.values = out
        g.dateTime = grid.dateTime.addingTimeInterval(Double(steps) * 600)
        return g
    }

    /// 稀疏格點的移動向量（回傳原始格／10 分鐘）。
    public static func motion(previous: SparseGrid, current: SparseGrid, minutesApart: Double, maxShiftCells: Int = 9) -> MotionVector? {
        guard previous.width == current.width, previous.height == current.height, minutesApart > 0 else { return nil }
        let w = GridWindow(x0: 0, y0: 0, width: current.width, height: current.height)
        let a = GridSlice(product: .radarReflectivity, dateTime: previous.dateTime, window: w, values: previous.values)
        let b = GridSlice(product: .radarReflectivity, dateTime: current.dateTime, window: w, values: current.values)
        guard let v = motion(previous: a, current: b, minutesApart: minutesApart, maxShiftCells: maxShiftCells) else { return nil }
        return MotionVector(dx: v.dx * Double(current.stride), dy: v.dy * Double(current.stride), support: v.support)
    }
}
