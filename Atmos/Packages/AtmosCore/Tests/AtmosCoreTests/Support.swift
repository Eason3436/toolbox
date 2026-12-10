import Foundation
@testable import AtmosCore

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures") else {
            throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "missing \(name)"])
        }
        return try Data(contentsOf: url)
    }
}

func date(_ s: String) -> Date { Taipei.parse(s)! }

/// 記憶體裡的「檔案」，模擬 S3 的 Range 讀取，並記下每次讀了哪一段。
final class MemorySource: ByteRangeSource, @unchecked Sendable {
    let data: Data
    private let lock = NSLock()
    private(set) var requests: [ClosedRange<Int>] = []

    init(_ data: Data) { self.data = data }

    func bytes(_ range: ClosedRange<Int>) async throws -> Data {
        lock.withLock { requests.append(range) }
        let upper = min(range.upperBound, data.count - 1)
        return data.subdata(in: range.lowerBound..<(upper + 1))
    }
}

/// 照 CWA 的格式產生一個格點檔：每格 `% .3E` 共 10 字、逗號分隔；第一格如果是正數去掉前導空白。
func makeGridFile(json: Bool, spec: GridSpec, dateTime: String, value: (Int, Int) -> Double) -> Data {
    var cells: [String] = []
    cells.reserveCapacity(spec.count)
    for y in 0..<spec.ny {
        for x in 0..<spec.nx {
            cells.append(sci(value(x, y)))
        }
    }
    var content = cells.joined(separator: ",")
    if content.hasPrefix(" ") { content.removeFirst() }
    let params = """
    "StartPointLongitude": "\(spec.originLongitude)",
         "StartPointLatitude": "\(spec.originLatitude)",
         "GridResolution": "\(spec.resolution)",
         "DateTime": "\(dateTime)",
         "GridDimensionX": "\(spec.nx)",
         "GridDimensionY": "\(spec.ny)"
    """
    let text: String
    if json {
        text = """
        {
         "cwaopendata": {
          "dataid": "TEST",
          "dataset": {
           "datasetInfo": {
            "datasetDescription": "測試格點",
            "parameterSet": {
             \(params)
            }
           },
           "contents": {
            "contentDescription": "中文說明讓 byte 和字元位置不一樣",
            "content": "\(content)"
           }
          }
         }
        }
        """
    } else {
        text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <cwaopendata><dataid>TEST</dataid><dataset><datasetInfo><parameterSet>
        <StartPointLongitude>\(spec.originLongitude)</StartPointLongitude>
        <StartPointLatitude>\(spec.originLatitude)</StartPointLatitude>
        <GridResolution>\(spec.resolution)</GridResolution>
        <DateTime>\(dateTime)</DateTime>
        <GridDimensionX>\(spec.nx)</GridDimensionX>
        <GridDimensionY>\(spec.ny)</GridDimensionY>
        </parameterSet></datasetInfo><contents><contentDescription>中文說明</contentDescription>
        <content>\(content)</content></contents></dataset></cwaopendata>
        """
    }
    return Data(text.utf8)
}

/// Python `'% .3E'`：正數前面補空白，共 10 字。
func sci(_ v: Double) -> String {
    if v == 0 { return " 0.000E+00" }
    var e = Int(floor(log10(abs(v))))
    var m = v / pow(10, Double(e))
    if abs((abs(m) * 1000).rounded() / 1000) >= 10 { m /= 10; e += 1 }
    let mant = String(format: "%.3f", m)
    let exp = String(format: "%@%02d", e < 0 ? "-" : "+", abs(e))
    let s = mant + "E" + exp
    return v < 0 ? s : " " + s
}
