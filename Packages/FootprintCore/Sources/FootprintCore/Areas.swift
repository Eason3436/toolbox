import Foundation

/// 航廈、機場、車站、廣場的範圍（OSM 封閉路），查一個點在不在裡面。
/// 用來限制步行點：在這些範圍裡只能吸附人行步道、室內通道，不會被吸到旁邊的汽車道路。
public struct AreaIndex: Sendable {
    struct Polygon: Sendable {
        var kind: OSMArea.Kind
        var ring: [Coordinate]
        var box: BoundingBox
    }

    private var polygons: [Polygon] = []
    private var grid: [Int64: [Int32]] = [:]
    static let cellSize = 0.005

    public var count: Int { polygons.count }

    public init() {}

    /// 只用節點大部分都讀到的範圍（讀檔時只留足跡附近的方格，太大的範圍可能缺一角，形狀會錯）。
    public init(extract: OSMExtract) {
        for area in extract.areas {
            let ring = area.nodes.compactMap { extract.nodes[$0] }
            guard ring.count >= 4, Double(ring.count) >= 0.9 * Double(area.nodes.count),
                  let box = Geo.bounds(of: ring, margin: 0) else { continue }
            add(Polygon(kind: area.kind, ring: ring, box: box))
        }
    }

    /// 測試用：直接給多邊形。
    public mutating func add(kind: OSMArea.Kind, ring: [Coordinate]) {
        guard ring.count >= 3, let box = Geo.bounds(of: ring, margin: 0) else { return }
        add(Polygon(kind: kind, ring: ring, box: box))
    }

    private mutating func add(_ p: Polygon) {
        let i = Int32(polygons.count)
        polygons.append(p)
        let y0 = Int64((p.box.minLatitude / Self.cellSize).rounded(.down)), y1 = Int64((p.box.maxLatitude / Self.cellSize).rounded(.down))
        let x0 = Int64((p.box.minLongitude / Self.cellSize).rounded(.down)), x1 = Int64((p.box.maxLongitude / Self.cellSize).rounded(.down))
        for y in y0...y1 {
            for x in x0...x1 { grid[y << 32 | (x & 0xFFFF_FFFF), default: []].append(i) }
        }
    }

    /// 這個點在哪一種範圍裡（重疊時，航廈、車站比機場、廣場優先）。
    public func kind(at c: Coordinate) -> OSMArea.Kind? {
        let y = Int64((c.latitude / Self.cellSize).rounded(.down)), x = Int64((c.longitude / Self.cellSize).rounded(.down))
        guard let list = grid[y << 32 | (x & 0xFFFF_FFFF)] else { return nil }
        var found: OSMArea.Kind?
        for i in list {
            let p = polygons[Int(i)]
            guard p.box.contains(c), Self.contains(p.ring, c) else { continue }
            switch p.kind {
            case .terminal, .station: return p.kind
            case .airport, .plaza: found = found ?? p.kind
            }
        }
        return found
    }

    /// 射線法。
    static func contains(_ ring: [Coordinate], _ p: Coordinate) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.latitude > p.latitude) != (b.latitude > p.latitude) {
                let x = (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude
                if p.longitude < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }
}
