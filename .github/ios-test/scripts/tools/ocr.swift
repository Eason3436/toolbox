// 用 Vision 辨識截圖上的文字（繁中＋英文），輸出每行文字與位置（單位：point）。
// 視覺回歸用它找省略號（文字截斷）、比較字級（文字高度）與文字顏色區域。
// 用法：ocr <輸出.json> <scale> <圖1.png> [<圖2.png> ...]
import Foundation
import ImageIO
import Vision

struct Line: Codable {
    let text: String
    let confidence: Float
    let box: [Double]   // x, y, w, h（point，原點左上）
}

let args = CommandLine.arguments
guard args.count >= 4, let scale = Double(args[2]) else {
    FileHandle.standardError.write("用法：ocr <out.json> <scale> <png>...\n".data(using: .utf8)!)
    exit(2)
}
var result: [String: [Line]] = [:]
for path in args.dropFirst(3) {
    let url = URL(fileURLWithPath: path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
    let width = Double(image.width), height = Double(image.height)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hant", "en-US"]
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    do {
        try handler.perform([request])
    } catch {
        FileHandle.standardError.write("OCR 失敗 \(path)：\(error)\n".data(using: .utf8)!)
        continue
    }
    var lines: [Line] = []
    for observation in request.results ?? [] {
        guard let candidate = observation.topCandidates(1).first else { continue }
        let bb = observation.boundingBox
        let x = bb.minX * width / scale
        let y = (1 - bb.maxY) * height / scale
        lines.append(Line(text: candidate.string, confidence: candidate.confidence,
                          box: [x, y, bb.width * width / scale, bb.height * height / scale].map { ($0 * 10).rounded() / 10 }))
    }
    result[path] = lines
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(result).write(to: URL(fileURLWithPath: args[1]))
print("OCR 完成：\(result.count) 張")
