import SwiftUI
import UIKit

/// 掃描線：清楚的細線、貼著線的光、往外散開的光，左右自然淡出。
/// 整條先畫成一張圖，播放時只移動位置，不在每一幀跑模糊濾鏡。
enum ScanningBeam {
    static let height = 64.0
    static let trailHeight = 40.0

    /// 線的剖面：距離中心 `distance` pt 的不透明度
    static func profile(distance: Double) -> Double {
        func gaussian(_ sigma: Double) -> Double { exp(-distance * distance / (2 * sigma * sigma)) }
        let core = 1 - ScanMotion.smoothstep((abs(distance) - 0.45) / 0.45)   // 約 1.25 pt
        return min(core * 0.95 + gaussian(2.6) * 0.34 + gaussian(9) * 0.16, 1)
    }

    /// 左右兩端淡出；`x` 是 0…1
    static func edgeFade(_ x: Double) -> Double {
        ScanMotion.smoothstep(min(x, 1 - x) / 0.24)
    }

    static func beamImage(width: Double, appearance: DocumentScanAssets.Appearance) -> CGImage? {
        raster(width: width, height: height, scale: appearance.scale) { x, y in
            let distance = y - height / 2
            // 正中央稍微提亮，線才有發光的感覺；底色還是主題色
            let heat = exp(-distance * distance / 0.18) * 0.45 * edgeFade(x)
            let color = appearance.accent.mixed(with: .init(red: 1, green: 1, blue: 1), by: heat)
            return (color, profile(distance: distance) * edgeFade(x))
        }
    }

    /// 拖在掃描線後面的光：貼著線最亮，往上淡出
    static func trailImage(width: Double, appearance: DocumentScanAssets.Appearance) -> CGImage? {
        raster(width: width, height: trailHeight, scale: appearance.scale) { x, y in
            let u = y / trailHeight
            return (appearance.accent, 0.26 * u * u * edgeFade(x))
        }
    }

    private static func raster(width: Double, height: Double, scale: Double,
                               pixel: (_ x: Double, _ y: Double) -> (CharacterMatrix.RGB, Double)) -> CGImage? {
        let w = Int((width * scale).rounded()), h = Int((height * scale).rounded())
        guard w > 1, h > 1 else { return nil }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        for row in 0..<h {
            for column in 0..<w {
                let (color, alpha) = pixel(Double(column) / Double(w - 1), (Double(row) + 0.5) / scale)
                let a = min(max(alpha, 0), 1) * 255
                let i = (row * w + column) * 4
                data[i] = UInt8(color.red * a)
                data[i + 1] = UInt8(color.green * a)
                data[i + 2] = UInt8(color.blue * a)
                data[i + 3] = UInt8(a)
            }
        }
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
