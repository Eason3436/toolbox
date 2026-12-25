import Foundation

/// 字元矩陣的資料：把縮圖降採樣成格子，每格記顏色、濃淡和要畫哪個字元。
///
/// 字元是固定種子的亂數，跟文件內容無關；使用者認得出文件靠的是濃淡和顏色，不是字。
/// 只用 Foundation，取樣規則可以單元測試。
struct CharacterMatrix: Equatable, Sendable {
    static let glyphs: [Character] = Array("0123456789ABCDEF")
    /// 每格往橫、直各取幾個樣本：細字才不會被平均掉
    static let oversampling = 4

    struct RGB: Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        var luminance: Double { 0.299 * red + 0.587 * green + 0.114 * blue }
        var chroma: Double { max(red, green, blue) - min(red, green, blue) }

        func mixed(with other: RGB, by amount: Double) -> RGB {
            let t = min(max(amount, 0), 1)
            return RGB(red: red + (other.red - red) * t,
                       green: green + (other.green - green) * t,
                       blue: blue + (other.blue - blue) * t)
        }
    }

    struct Cell: Equatable, Sendable {
        var column: Int
        var row: Int
        var glyph: Int
        var color: RGB
        /// 跟紙張底色差多少：0 是空白處，1 是最濃的字或圖
        var strength: Double
        /// 原圖這一格的不透明度
        var coverage: Double
    }

    let columns: Int
    let rows: Int
    /// 一列接一列，由上到下、由左到右；全透明的格子不收
    let cells: [Cell]

    /// - Parameter pixels: RGBA（預乘透明度），大小是 `columns × rows` 再乘上 `oversampling`
    init(pixels: [UInt8], columns: Int, rows: Int, seed: UInt64) {
        self.columns = columns
        self.rows = rows
        let k = Self.oversampling
        let width = columns * k
        guard columns > 0, rows > 0, pixels.count >= width * rows * k * 4 else {
            cells = []
            return
        }

        func sample(_ x: Int, _ y: Int) -> (RGB, Double) {
            let i = (y * width + x) * 4
            let alpha = Double(pixels[i + 3]) / 255
            guard alpha > 0.01 else { return (RGB(red: 1, green: 1, blue: 1), 0) }
            func channel(_ offset: Int) -> Double { min(Double(pixels[i + offset]) / 255 / alpha, 1) }
            return (RGB(red: channel(0), green: channel(1), blue: channel(2)), alpha)
        }

        // 紙張底色取亮度的中位數：白底發票是接近 1，深色模式的截圖是接近 0
        var luminances: [Double] = []
        luminances.reserveCapacity(columns * rows)
        for y in stride(from: k / 2, to: rows * k, by: k) {
            for x in stride(from: k / 2, to: width, by: k) {
                let (color, alpha) = sample(x, y)
                if alpha > 0.5 { luminances.append(color.luminance) }
            }
        }
        luminances.sort()
        let paper = luminances.isEmpty ? 1 : luminances[luminances.count / 2]

        var random = SeededRandom(seed: seed)
        var result: [Cell] = []
        result.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let glyph = Int(random.next() % UInt64(Self.glyphs.count))
                var red = 0.0, green = 0.0, blue = 0.0, weightSum = 0.0
                var coverage = 0.0, inkSum = 0.0, inkMax = 0.0
                for dy in 0..<k {
                    for dx in 0..<k {
                        let (color, alpha) = sample(column * k + dx, row * k + dy)
                        guard alpha > 0 else { continue }
                        // 有顏色的樣本加重，紅章、商標的顏色才不會被白底沖淡
                        let ink = min(abs(color.luminance - paper) * 1.25 + color.chroma * 0.6, 1) * alpha
                        let weight = alpha * (0.05 + color.chroma + ink)
                        red += color.red * weight
                        green += color.green * weight
                        blue += color.blue * weight
                        weightSum += weight
                        coverage += alpha
                        inkSum += ink
                        inkMax = max(inkMax, ink)
                    }
                }
                let count = Double(k * k)
                guard coverage / count > 0.3, weightSum > 0 else { continue }
                result.append(Cell(column: column, row: row, glyph: glyph,
                                   color: RGB(red: red / weightSum, green: green / weightSum, blue: blue / weightSum),
                                   strength: min(inkSum / count * 0.5 + inkMax * 0.5, 1),
                                   coverage: coverage / count))
            }
        }
        cells = result
    }

    /// 這一格在淺色或深色畫面上實際要畫的顏色與不透明度
    static func ink(for cell: Cell, dark: Bool) -> (color: RGB, opacity: Double) {
        let neutral = dark ? RGB(red: 0.92, green: 0.92, blue: 0.95) : RGB(red: 0.16, green: 0.16, blue: 0.19)
        var vivid = cell.color
        // 保留色相，只調到在底色上看得清楚的明度
        if dark, vivid.luminance < 0.6 {
            let white = RGB(red: 1, green: 1, blue: 1)
            vivid = vivid.mixed(with: white, by: (0.6 - vivid.luminance) / max(1 - vivid.luminance, 0.01))
        } else if !dark, vivid.luminance > 0.5 {
            let scale = 0.5 / vivid.luminance
            vivid = RGB(red: vivid.red * scale, green: vivid.green * scale, blue: vivid.blue * scale)
        }
        let color = neutral.mixed(with: vivid, by: ScanMotion.smoothstep((cell.color.chroma - 0.08) / 0.25))
        return (color, cell.coverage * (0.2 + 0.75 * cell.strength))
    }
}

/// 固定種子的亂數（SplitMix64）：同一份文件每次畫出來都一樣，預覽和測試才穩定
struct SeededRandom: Sendable {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0…1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
