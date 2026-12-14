// 從模擬器錄影取出指定時間點的畫面（PNG），給 AI 分析動畫與手勢過程（AI 讀不了影片，只能看圖）。
// 用法：frames <影片.mp4> <輸出資料夾> <最大寬度 px> <秒數1> [<秒數2> ...]
// 檔名：f-<毫秒>.png
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 5, let maxWidth = Double(args[3]) else {
    FileHandle.standardError.write("用法：frames <video> <out-dir> <max-width> <t>...\n".data(using: .utf8)!)
    exit(2)
}
let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let output = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let generator = AVAssetImageGenerator(asset: asset)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = CMTime(seconds: 0.02, preferredTimescale: 600)
generator.requestedTimeToleranceAfter = CMTime(seconds: 0.02, preferredTimescale: 600)
generator.maximumSize = CGSize(width: maxWidth, height: maxWidth * 3)

var written = 0
for value in args.dropFirst(4) {
    guard let seconds = Double(value), seconds >= 0 else { continue }
    do {
        let image = try generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        let url = output.appendingPathComponent(String(format: "f-%07d.png", Int(seconds * 1000)))
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
        CGImageDestinationAddImage(dest, image, nil)
        if CGImageDestinationFinalize(dest) { written += 1 }
    } catch {
        FileHandle.standardError.write("取不到 \(seconds)s：\(error.localizedDescription)\n".data(using: .utf8)!)
    }
}
print("取出 \(written) 張畫面")
