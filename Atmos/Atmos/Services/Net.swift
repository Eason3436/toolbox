import AtmosCore
import Foundation

/// 資料來源的網址。CWA 的公開檔案放在 S3（不用金鑰、支援 Range）；
/// S3 不通時，有授權碼就改走 CWA 的 fileapi（同樣的檔案）。
enum Endpoints {
    static let s3 = URL(string: "https://cwaopendata.s3.ap-northeast-1.amazonaws.com/")!

    static func s3(_ path: String) -> URL { URL(string: path, relativeTo: s3)!.absoluteURL }

    /// 雷達合成回波的歷史檔（XML，檔名是台灣時間，保留約 15 天）。
    static func radarHistory(at date: Date) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Taipei.timeZone
        f.dateFormat = "yyyyMMddHHmm"
        return s3("history/Observation/\(f.string(from: date))compref_mosaic.xml")
    }

    static func cwaFileAPI(id: String, key: String) -> URL? {
        var c = URLComponents(string: "https://opendata.cwa.gov.tw/fileapi/v1/opendataapi/\(id)")
        c?.queryItems = [URLQueryItem(name: "Authorization", value: key), URLQueryItem(name: "format", value: "JSON")]
        return c?.url
    }

    static func moenvAQI(key: String) -> URL? {
        var c = URLComponents(string: "https://data.moenv.gov.tw/api/v2/aqx_p_432")
        c?.queryItems = [URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "format", value: "json"),
                         URLQueryItem(name: "limit", value: "1000")]
        return c?.url
    }
}

enum NetError: LocalizedError {
    case status(Int)
    case changed
    case badResponse
    case missingKey(String)

    var errorDescription: String? {
        switch self {
        case .status(let code): "伺服器回應 \(code)"
        case .changed: "資料正在更新"
        case .badResponse: "回應格式不對"
        case .missingKey(let name): "還沒設定\(name)"
        }
    }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 90
        c.httpMaximumConnectionsPerHost = 8
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// 錯誤訊息不能帶出網址（裡面可能有金鑰）。
    static func describe(_ error: Error) -> String {
        if let e = error as? NetError { return e.errorDescription ?? "連線失敗" }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet: return "沒有網路"
            case .timedOut: return "連線逾時"
            case .cancelled: return "已取消"
            default: return "連線失敗（\(e.code.rawValue)）"
            }
        }
        if error is DecodingError || error is CWAParseError { return "資料格式跟預期不同" }
        return "發生錯誤"
    }
}

/// 用 HTTP Range 讀格點檔的一小段。第一次回應的 ETag 之後都帶 If-Match：
/// 讀到一半檔案被換成新的一輪時，S3 回 412，整張重讀，不會拼出兩個時間的資料。
final class HTTPRangeSource: ByteRangeSource, @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var etag: String?
    private var received = 0

    init(url: URL) { self.url = url }

    var bytesReceived: Int { lock.withLock { received } }

    func bytes(_ range: ClosedRange<Int>) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        if let tag = lock.withLock({ etag }) { req.setValue(tag, forHTTPHeaderField: "If-Match") }
        let (data, resp) = try await Net.session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw NetError.badResponse }
        if http.statusCode == 412 { throw NetError.changed }
        guard http.statusCode == 206 else { throw NetError.status(http.statusCode) }
        lock.withLock {
            if etag == nil { etag = http.value(forHTTPHeaderField: "ETag") }
            received += data.count
        }
        return data
    }
}

extension GridReader {
    /// 讀一塊格點；檔案剛好換新（412）就從頭再讀一次。
    static func read(_ product: GridProduct, url: URL, window: GridWindow, headerLength: Int = 2048) async throws -> (GridSlice, Int) {
        var lastError: Error = NetError.changed
        for _ in 0..<2 {
            let source = HTTPRangeSource(url: url)
            do {
                let slice = try await GridReader(source: source, product: product, headerLength: headerLength).read(window)
                Usage.shared.add(source.bytesReceived, source: url.lastPathComponent)
                return (slice, source.bytesReceived)
            } catch NetError.changed {
                lastError = NetError.changed
                continue
            }
        }
        throw lastError
    }
}
