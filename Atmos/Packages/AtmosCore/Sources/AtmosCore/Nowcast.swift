import Foundation

/// 回波 → 雨強。Marshall–Palmer（Z = 200·R^1.6），常見的層狀降水關係式。
/// 這是 App 的估計，不是 CWA 的官方雨量；對流性降雨、山區、亮帶誤差都會比較大。
public enum ReflectivityRain {
    /// 低於這個回波當成沒有雨（雲、地形雜波、毛毛雨都在這附近）。
    public static let minimumDBZ = 15.0

    public static func rate(dBZ: Double) -> Double {
        guard dBZ >= minimumDBZ else { return 0 }
        let z = pow(10, dBZ / 10)
        return pow(z / 200, 1 / 1.6)
    }

    public static func dBZ(rate: Double) -> Double {
        guard rate > 0 else { return 0 }
        return 10 * log10(200 * pow(rate, 1.6))
    }
}

/// 雨區移動（格／10 分鐘；x 往東、y 往北為正）。
public struct MotionVector: Sendable, Equatable, Codable {
    public var dx: Double
    public var dy: Double
    /// 比對用到的有回波格點數；太少表示估計不可靠。
    public var support: Int

    public init(dx: Double, dy: Double, support: Int) {
        self.dx = dx; self.dy = dy; self.support = support
    }

    /// 每 10 分鐘移動幾公里（顯示用）。
    public func speedKmPer10Min(spec: GridSpec, latitude: Double) -> Double {
        let s = spec.cellSizeMeters(atLatitude: latitude)
        return hypot(dx * s.dx, dy * s.dy) / 1000
    }
}

/// 最基本的雷達外延：假設附近的雨區整體等速平移（不處理生成、消散、地形）。
/// 階段 0 回推驗證（tools/hindcast.py）的結果見 docs/PHASE0.md。
public enum Nowcaster {
    /// 用相隔 `minutesApart` 分鐘的兩張回波估計平均移動。
    /// 間隔越長（例如 30 分鐘）次格點精度越好，但雨區變形也越多。
    public static func motion(previous: GridSlice, current: GridSlice, minutesApart: Double,
                              maxShiftCells: Int = 18, echoDBZ: Double = 10) -> MotionVector? {
        guard previous.window == current.window, minutesApart > 0 else { return nil }
        let w = current.window
        let m = maxShiftCells
        var best: (score: Double, dx: Int, dy: Int, n: Int)?
        for dy in -m...m {
            for dx in -m...m {
                var sum = 0.0, n = 0
                var y = w.y0 + m
                while y <= w.y1 - m {
                    var x = w.x0 + m
                    while x <= w.x1 - m {
                        if let a = previous[x - dx, y - dy], let b = current[x, y], a >= echoDBZ || b >= echoDBZ {
                            let d = max(a, 0) - max(b, 0)
                            sum += d * d
                            n += 1
                        }
                        x += 2
                    }
                    y += 2
                }
                guard n >= 30 else { continue }
                let score = sum / Double(n)
                if best == nil || score < best!.score { best = (score, dx, dy, n) }
            }
        }
        guard let b = best else { return nil }
        let per10 = 10 / minutesApart
        return MotionVector(dx: Double(b.dx) * per10, dy: Double(b.dy) * per10, support: b.n)
    }

    /// 某一格未來每 10 分鐘的回波（index 0＝資料時間的觀測，1…leads＝外延）。
    /// 取來源點附近 `radius` 格的最大值，吸收定位誤差與雨區邊緣抖動。
    public static func reflectivitySeries(current: GridSlice, motion: MotionVector?, at cell: GridCell,
                                          leads: Int = 6, radius: Int = 1) -> [Double?] {
        (0...leads).map { k in
            let v = motion ?? MotionVector(dx: 0, dy: 0, support: 0)
            let sx = Int((Double(cell.x) - v.dx * Double(k)).rounded())
            let sy = Int((Double(cell.y) - v.dy * Double(k)).rounded())
            let src = GridCell(x: sx, y: sy)
            guard current.window.contains(src) else { return nil }  // 上游出了裁切範圍：不知道
            return current.maximum(around: src, radius: radius)
        }
    }
}
