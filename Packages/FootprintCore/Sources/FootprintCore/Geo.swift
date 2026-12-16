import Foundation

/// WGS84 經緯度。
public struct Coordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }
}

public enum Geo {
    public static let earthRadius = 6_371_008.8

    /// 大圓距離（公尺）。
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let φ1 = a.latitude * .pi / 180, φ2 = b.latitude * .pi / 180
        let dφ = φ2 - φ1, dλ = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    public static func interpolate(_ a: Coordinate, _ b: Coordinate, _ f: Double) -> Coordinate {
        Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * f,
                   longitude: a.longitude + (b.longitude - a.longitude) * f)
    }

    /// 點到線段的投影：回傳距離（公尺）與線段上的比例 0…1。
    /// 用局部等距投影，幾十公里內誤差遠小於 GPS 誤差。
    public static func project(_ p: Coordinate, onto a: Coordinate, _ b: Coordinate) -> (distance: Double, fraction: Double) {
        let k = metersPerDegreeLongitude(at: p.latitude)
        let ax = (a.longitude - p.longitude) * k, ay = (a.latitude - p.latitude) * metersPerDegreeLatitude
        let bx = (b.longitude - p.longitude) * k, by = (b.latitude - p.latitude) * metersPerDegreeLatitude
        let dx = bx - ax, dy = by - ay
        let l2 = dx * dx + dy * dy
        let f = l2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / l2))
        let px = ax + f * dx, py = ay + f * dy
        return ((px * px + py * py).squareRoot(), f)
    }

    public static let metersPerDegreeLatitude = 111_320.0

    public static func metersPerDegreeLongitude(at latitude: Double) -> Double {
        max(1, 111_320 * cos(latitude * .pi / 180))
    }

    /// 往外擴 `meters` 公尺的範圍。
    public static func bounds(of coordinates: [Coordinate], margin meters: Double) -> BoundingBox? {
        guard let first = coordinates.first else { return nil }
        var box = BoundingBox(minLatitude: first.latitude, minLongitude: first.longitude,
                              maxLatitude: first.latitude, maxLongitude: first.longitude)
        for c in coordinates.dropFirst() { box.include(c) }
        return box.expanded(by: meters)
    }

    /// 折線長度。
    public static func length(_ line: [Coordinate]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// 點到折線的最近距離。
    public static func distance(_ p: Coordinate, toPolyline line: [Coordinate]) -> Double {
        guard line.count > 1 else { return line.first.map { distance(p, $0) } ?? .infinity }
        var best = Double.infinity
        for (a, b) in zip(line, line.dropFirst()) { best = min(best, project(p, onto: a, b).distance) }
        return best
    }

    /// Douglas–Peucker：只留下偏離直線超過 `tolerance` 公尺的轉折點（頭尾一定留）。
    public static func simplifyIndices(_ line: [Coordinate], tolerance: Double) -> [Int] {
        guard line.count > 2 else { return Array(line.indices) }
        var keep = [Bool](repeating: false, count: line.count)
        keep[0] = true; keep[line.count - 1] = true
        var stack = [(0, line.count - 1)]
        while let (s, e) = stack.popLast() {
            guard e > s + 1 else { continue }
            var worst = 0.0, index = s
            for i in (s + 1)..<e {
                let d = project(line[i], onto: line[s], line[e]).distance
                if d > worst { worst = d; index = i }
            }
            if worst > tolerance {
                keep[index] = true
                stack.append((s, index)); stack.append((index, e))
            }
        }
        return keep.indices.filter { keep[$0] }
    }
}

public struct BoundingBox: Hashable, Codable, Sendable {
    public var minLatitude: Double
    public var minLongitude: Double
    public var maxLatitude: Double
    public var maxLongitude: Double

    public init(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        self.minLatitude = minLatitude
        self.minLongitude = minLongitude
        self.maxLatitude = maxLatitude
        self.maxLongitude = maxLongitude
    }

    public mutating func include(_ c: Coordinate) {
        minLatitude = min(minLatitude, c.latitude); maxLatitude = max(maxLatitude, c.latitude)
        minLongitude = min(minLongitude, c.longitude); maxLongitude = max(maxLongitude, c.longitude)
    }

    public func expanded(by meters: Double) -> BoundingBox {
        let dLat = meters / Geo.metersPerDegreeLatitude
        let dLon = meters / Geo.metersPerDegreeLongitude(at: max(abs(minLatitude), abs(maxLatitude)))
        return BoundingBox(minLatitude: minLatitude - dLat, minLongitude: minLongitude - dLon,
                           maxLatitude: maxLatitude + dLat, maxLongitude: maxLongitude + dLon)
    }

    public func contains(_ c: Coordinate) -> Bool {
        c.latitude >= minLatitude && c.latitude <= maxLatitude && c.longitude >= minLongitude && c.longitude <= maxLongitude
    }

    @inlinable public func contains(latitude: Double, longitude: Double) -> Bool {
        latitude >= minLatitude && latitude <= maxLatitude && longitude >= minLongitude && longitude <= maxLongitude
    }

    public func intersects(_ other: BoundingBox) -> Bool {
        !(other.minLatitude > maxLatitude || other.maxLatitude < minLatitude
          || other.minLongitude > maxLongitude || other.maxLongitude < minLongitude)
    }

    public var center: Coordinate {
        Coordinate(latitude: (minLatitude + maxLatitude) / 2, longitude: (minLongitude + maxLongitude) / 2)
    }
}
