import Foundation

/// 足跡經過的方格（固定經緯度大小）。讀 OSM 檔時只留這些方格裡的節點；下載道路時也只要這些方格。
public struct CoverageTiles: Sendable, Hashable {
    /// 方格大小（度）。
    public let size: Double
    public private(set) var keys: Set<Int64> = []

    public init(size: Double, keys: Set<Int64> = []) {
        self.size = size
        self.keys = keys
    }

    /// 涵蓋每個點，以及會修的相鄰兩點之間的連線；再往外擴 `margin` 公尺。
    /// 兩點距離很遠時（時間軸常常整段只剩頭尾兩點），實際路線可能偏離直線很多，
    /// 走廊寬度跟著距離放大（`corridor` × 距離，最多 `maxCorridor` 公尺）。
    public init(document: FootprintDocument, size: Double, margin: Double, maxGap: TimeInterval = RepairOptions.maxActivityGap,
                corridor: Double = 0.15, maxCorridor: Double = 8000) {
        self.size = size
        for track in document.tracks {
            for segment in track.segments {
                let pts = segment.points.filter { $0.kind == .original }
                for (i, p) in pts.enumerated() {
                    cover(p.coordinate, margin: margin)
                    guard i + 1 < pts.count else { continue }
                    let q = pts[i + 1]
                    guard q.time.timeIntervalSince(p.time) <= maxGap else { continue }
                    let d = Geo.distance(p.coordinate, q.coordinate)
                    let width = max(margin, min(maxCorridor, corridor * d))
                    let steps = Int(d / max(200, width))
                    if steps > 0 {
                        for s in 1...steps { cover(Geo.interpolate(p.coordinate, q.coordinate, Double(s) / Double(steps + 1)), margin: width) }
                    }
                }
            }
        }
    }

    public var count: Int { keys.count }

    @inline(__always) func key(_ latitude: Double, _ longitude: Double) -> Int64 {
        let y = Int64((latitude / size).rounded(.down)), x = Int64((longitude / size).rounded(.down))
        return y << 32 | (x & 0xFFFF_FFFF)
    }

    public func contains(latitude: Double, longitude: Double) -> Bool {
        keys.contains(key(latitude, longitude))
    }

    mutating func cover(_ c: Coordinate, margin: Double) {
        let dLat = margin / Geo.metersPerDegreeLatitude
        let dLon = margin / Geo.metersPerDegreeLongitude(at: c.latitude)
        let y0 = Int64(((c.latitude - dLat) / size).rounded(.down)), y1 = Int64(((c.latitude + dLat) / size).rounded(.down))
        let x0 = Int64(((c.longitude - dLon) / size).rounded(.down)), x1 = Int64(((c.longitude + dLon) / size).rounded(.down))
        for y in y0...y1 {
            for x in x0...x1 { keys.insert(y << 32 | (x & 0xFFFF_FFFF)) }
        }
    }

    /// 每個方格的範圍。
    public var boxes: [BoundingBox] {
        keys.sorted().map { k in
            let y = Double(k >> 32), x = Double(Int32(truncatingIfNeeded: k))
            return BoundingBox(minLatitude: y * size, minLongitude: x * size, maxLatitude: (y + 1) * size, maxLongitude: (x + 1) * size)
        }
    }

    /// 換成比較大的方格（下載用，請求數少一點）。
    public func coarsened(to newSize: Double) -> CoverageTiles {
        var out = CoverageTiles(size: newSize)
        for box in boxes {
            out.keys.insert(out.key(box.minLatitude + size / 2, box.minLongitude + size / 2))
        }
        return out
    }
}

/// Overpass API 查詢：某個方格裡的道路（只送出方格範圍，不含足跡）。
public enum OverpassQuery {
    public static func roads(in box: BoundingBox) -> String {
        let s = String(format: "%.5f,%.5f,%.5f,%.5f", box.minLatitude, box.minLongitude, box.maxLatitude, box.maxLongitude)
        // 道路、客運軌道，以及航廈、車站、廣場範圍（用來避免把室內步行吸到旁邊的公路）。
        let rail = "subway|rail|narrow_gauge|light_rail|monorail|tram|funicular"
        return "[out:xml][timeout:90];(way[\"highway\"](\(s));way[\"railway\"~\"^(\(rail)|station)$\"](\(s));"
            + "way[\"aeroway\"~\"^(terminal|aerodrome)$\"](\(s));way[\"building\"~\"^(train_station|transportation|terminal)$\"](\(s));"
            + "way[\"public_transport\"=\"station\"](\(s));way[\"place\"=\"square\"](\(s)););(._;>;);out body;"
    }

    /// 快取檔名（方格的左下角）。
    public static func cacheName(for box: BoundingBox) -> String {
        // v2：加了軌道與車站範圍，舊快取（只有道路）不再使用。
        String(format: "roads2_%.3f_%.3f_%.3f.osm", box.minLatitude, box.minLongitude, box.maxLatitude - box.minLatitude)
    }
}
