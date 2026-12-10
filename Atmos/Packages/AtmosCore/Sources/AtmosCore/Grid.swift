import Foundation

/// CWA 經緯網格的定義（TWD67，左下角為第一點，先由西向東、再由南往北）。
public struct GridSpec: Sendable, Equatable {
    public var originLongitude: Double
    public var originLatitude: Double
    public var resolution: Double
    public var nx: Int
    public var ny: Int

    public init(originLongitude: Double, originLatitude: Double, resolution: Double, nx: Int, ny: Int) {
        self.originLongitude = originLongitude
        self.originLatitude = originLatitude
        self.resolution = resolution
        self.nx = nx
        self.ny = ny
    }

    /// F-B0046-001（未來 1 小時雷達定量降雨預報）、O-B0045-001（過去 1 小時雷達定量降雨估計）
    public static let rainfall = GridSpec(originLongitude: 118, originLatitude: 20, resolution: 0.0125, nx: 441, ny: 561)
    /// O-A0059-001（雷達合成回波）
    public static let radar = GridSpec(originLongitude: 115, originLatitude: 18, resolution: 0.0125, nx: 921, ny: 881)

    public var count: Int { nx * ny }

    /// WGS84 座標所在的格點（最近的格點中心）；在網格外回傳 nil。
    public func cell(containing c: Coordinate) -> GridCell? {
        let t = Datum.twd67(fromWGS84: c)
        let x = Int(((t.longitude - originLongitude) / resolution).rounded())
        let y = Int(((t.latitude - originLatitude) / resolution).rounded())
        guard x >= 0, x < nx, y >= 0, y < ny else { return nil }
        return GridCell(x: x, y: y)
    }

    /// 格點中心的 WGS84 座標。
    public func coordinate(of cell: GridCell) -> Coordinate {
        Datum.wgs84(fromTWD67: Coordinate(
            latitude: originLatitude + Double(cell.y) * resolution,
            longitude: originLongitude + Double(cell.x) * resolution))
    }

    /// 以某格為中心、半徑 radius 格的方形範圍（裁到網格內）。
    public func window(around cell: GridCell, radius: Int) -> GridWindow {
        let x0 = max(0, cell.x - radius), x1 = min(nx - 1, cell.x + radius)
        let y0 = max(0, cell.y - radius), y1 = min(ny - 1, cell.y + radius)
        return GridWindow(x0: x0, y0: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// 一格大約幾公尺（緯向、經向）。
    public func cellSizeMeters(atLatitude lat: Double) -> (dx: Double, dy: Double) {
        let dy = resolution * 111_320
        return (dy * cos(lat * .pi / 180), dy)
    }
}

public struct GridCell: Sendable, Hashable, Codable {
    public var x: Int
    public var y: Int
    public init(x: Int, y: Int) { self.x = x; self.y = y }
}

public struct GridWindow: Sendable, Equatable, Codable {
    public var x0: Int
    public var y0: Int
    public var width: Int
    public var height: Int

    public init(x0: Int, y0: Int, width: Int, height: Int) {
        self.x0 = x0; self.y0 = y0; self.width = width; self.height = height
    }

    public var x1: Int { x0 + width - 1 }
    public var y1: Int { y0 + height - 1 }

    public func contains(_ c: GridCell) -> Bool {
        c.x >= x0 && c.x <= x1 && c.y >= y0 && c.y <= y1
    }
}

/// 格點產品：決定原始數值怎麼解讀。
public enum GridProduct: String, Sendable, Codable {
    /// O-A0059-001，dBZ。-999＝範圍外或品管移除（缺值）。
    /// -99 文件寫「無效值」，但台灣陸地上大多數格點都是 -99（2026-12-10 實測約 77%），
    /// 實際意思是「沒有回波」，當成 0 dBZ。
    case radarReflectivity
    /// F-B0046-001，未來 1 小時累積雨量 mm。-99 同時代表「預報無雨」和網域外的無效值，
    /// 兩者分不開（實測 22.4 萬格是 -99、只有 94 格是 0），在台灣陸地上當成 0 mm。
    case rainfallForecast1h
    /// O-B0045-001，過去 1 小時累積雨量 mm。-1＝無效值。
    case rainfallEstimate1h

    public var spec: GridSpec {
        switch self {
        case .radarReflectivity: .radar
        case .rainfallForecast1h, .rainfallEstimate1h: .rainfall
        }
    }

    /// nil＝缺值。
    public func interpret(_ raw: Double) -> Double? {
        switch self {
        case .radarReflectivity:
            if raw <= -900 { return nil }
            return raw <= -90 ? 0 : raw
        case .rainfallForecast1h:
            return raw < 0 ? 0 : raw
        case .rainfallEstimate1h:
            return raw < 0 ? nil : raw
        }
    }
}

/// 格點檔的文字格式：每格固定 11 bytes（`-9.990E+02,` 或 ` 1.250E+01,`）。
/// 所以知道值從第幾個 byte 開始，就能用 HTTP Range 只抓需要的幾列。
/// 例外：整串值的第一格如果是正數，前面的空白被去掉了（只有 10 bytes），這時把起點往前算 1。
public enum GridFormat {
    public static let cellWidth = 11

    /// 檔頭裡值開始的位置（UTF-8 byte offset）。JSON 是 `"content": "`、XML 是 `<content>`。
    /// 回傳的是「第 0 格的虛擬起點」：第一格少了前導空白時已經往前調 1。
    public static func valuesBase(header: Data) -> Int? {
        let bytes = [UInt8](header)
        for marker in ["\"content\": \"", "\"content\":\"", "<content>"] {
            let m = [UInt8](marker.utf8)
            guard let i = find(m, in: bytes) else { continue }
            let start = i + m.count
            guard start < bytes.count else { return nil }
            let first = bytes[start]
            let isDigit = first >= 0x30 && first <= 0x39
            return isDigit ? start - 1 : start
        }
        return nil
    }

    /// 第 y 列、x0…x1 欄的 byte 範圍（含頭尾，最後一格不含逗號）。
    public static func byteRange(base: Int, spec: GridSpec, y: Int, x0: Int, x1: Int) -> ClosedRange<Int> {
        let a = base + (y * spec.nx + x0) * cellWidth
        let b = base + (y * spec.nx + x1) * cellWidth + cellWidth - 2
        return a...b
    }

    /// 解出逗號分隔的數值；容許前後的引號、空白、`"`。
    public static func decode(_ data: Data) -> [Double] {
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: ",", omittingEmptySubsequences: false).compactMap { part in
            let t = part.trimmingCharacters(in: CharacterSet(charactersIn: " \"\n\r\t<>"))
            return Double(t)
        }
    }

    private static func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        guard needle.count <= hay.count else { return nil }
        outer: for i in 0...(hay.count - needle.count) {
            for j in 0..<needle.count where hay[i + j] != needle[j] { continue outer }
            return i
        }
        return nil
    }
}

/// 格點檔頭的參數（只讀檔頭前 2 KB 就夠）。
public struct GridHeader: Sendable, Equatable {
    public var dataID: String?
    public var dateTime: Date
    public var spec: GridSpec

    /// 同時支援 JSON（`"DateTime": "…"`）和 XML（`<DateTime>…</DateTime>`）。
    public static func parse(_ header: Data) -> GridHeader? {
        let text = String(decoding: header, as: UTF8.self)
        func field(_ key: String) -> String? {
            if let r = text.range(of: "\"\(key)\": \"") ?? text.range(of: "\"\(key)\":\""),
               let end = text[r.upperBound...].firstIndex(of: "\"") {
                return String(text[r.upperBound..<end])
            }
            if let r = text.range(of: "<\(key)>"), let end = text.range(of: "</\(key)>", range: r.upperBound..<text.endIndex) {
                return String(text[r.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }
        guard let dt = field("DateTime").flatMap(Taipei.parse),
              let lon = field("StartPointLongitude").flatMap(Double.init),
              let lat = field("StartPointLatitude").flatMap(Double.init),
              let res = field("GridResolution").flatMap(Double.init),
              let nx = field("GridDimensionX").flatMap(Int.init),
              let ny = field("GridDimensionY").flatMap(Int.init) else { return nil }
        return GridHeader(dataID: field("dataid"), dateTime: dt,
                          spec: GridSpec(originLongitude: lon, originLatitude: lat, resolution: res, nx: nx, ny: ny))
    }
}

/// 一塊裁下來的格點（已依產品解讀，nil＝缺值）。
public struct GridSlice: Sendable, Equatable {
    public var product: GridProduct
    public var dateTime: Date
    public var window: GridWindow
    /// 列優先（南→北、西→東），長度 width × height。
    public var values: [Double?]

    public init(product: GridProduct, dateTime: Date, window: GridWindow, values: [Double?]) {
        precondition(values.count == window.width * window.height)
        self.product = product
        self.dateTime = dateTime
        self.window = window
        self.values = values
    }

    /// 用網格的絕對座標取值；在範圍外回傳 nil。
    public subscript(x: Int, y: Int) -> Double? {
        guard x >= window.x0, x <= window.x1, y >= window.y0, y <= window.y1 else { return nil }
        return values[(y - window.y0) * window.width + (x - window.x0)]
    }

    public subscript(cell: GridCell) -> Double? { self[cell.x, cell.y] }

    /// 以某格為中心、半徑 r 格內的最大值（雨區邊緣、定位誤差用）。
    public func maximum(around cell: GridCell, radius r: Int) -> Double? {
        var best: Double?
        for y in (cell.y - r)...(cell.y + r) {
            for x in (cell.x - r)...(cell.x + r) {
                if let v = self[x, y] { best = max(best ?? v, v) }
            }
        }
        return best
    }
}

/// 可以讀一段 bytes 的來源：App 用 URLSession＋Range，測試用記憶體。
public protocol ByteRangeSource: Sendable {
    func bytes(_ range: ClosedRange<Int>) async throws -> Data
}

public enum GridReadError: Error, Equatable {
    case badHeader
    case gridMismatch
    case shortRow(y: Int, expected: Int, got: Int)
}

/// 用 Range 讀格點的一小塊：先讀檔頭 2 KB，再每列一個請求（HTTP/2 會共用連線）。
/// 台灣附近半徑 40 格（約 50 公里）一張雷達圖約 70 KB，整檔要 8.9 MB。
public struct GridReader: Sendable {
    public var source: any ByteRangeSource
    public var product: GridProduct
    public var headerLength: Int

    public init(source: any ByteRangeSource, product: GridProduct, headerLength: Int = 2048) {
        self.source = source
        self.product = product
        self.headerLength = headerLength
    }

    public func read(_ window: GridWindow) async throws -> GridSlice {
        let head = try await source.bytes(0...(headerLength - 1))
        guard let header = GridHeader.parse(head), let base = GridFormat.valuesBase(header: head) else {
            throw GridReadError.badHeader
        }
        guard header.spec == product.spec else { throw GridReadError.gridMismatch }
        let spec = header.spec
        let rows = try await withThrowingTaskGroup(of: (Int, [Double]).self) { group in
            for y in window.y0...window.y1 {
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
        values.reserveCapacity(window.width * window.height)
        for y in window.y0...window.y1 {
            let row = rows[y] ?? []
            guard row.count == window.width else {
                throw GridReadError.shortRow(y: y, expected: window.width, got: row.count)
            }
            values.append(contentsOf: row.map(product.interpret))
        }
        return GridSlice(product: product, dateTime: header.dateTime, window: window, values: values)
    }
}
