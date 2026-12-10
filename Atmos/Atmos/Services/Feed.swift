import Foundation

/// 整檔下載的資料（測站、預報、警特報、AQI），存在 Application Support/Atmos/Feeds。
/// - 沒過 `maxAge` 直接用本機的；過了就帶 If-None-Match／If-Modified-Since 問一次，沒變就是 304（幾百 bytes）。
/// - 連不上時回傳舊資料並標 `isStale`，畫面照樣顯示、標明時間；缺的不補 0。
actor Feed {
    static let shared = Feed()

    struct Meta: Codable {
        var etag: String?
        var lastModified: String?
        var fetchedAt: Date      // 內容最後一次變更（下載到新內容）的時間
        var checkedAt: Date      // 最後一次問過伺服器的時間
    }

    struct Result: Sendable {
        var data: Data
        var fetchedAt: Date
        var isStale: Bool
        var error: String?
    }

    private let dir: URL
    private var metas: [String: Meta] = [:]
    private var inFlight: [String: Task<Result, Error>] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Atmos/Feeds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
           let m = try? JSONDecoder().decode([String: Meta].self, from: data) {
            metas = m
        }
    }

    /// - Parameters:
    ///   - name: 本機檔名（不含網址：網址裡可能有金鑰）
    ///   - primary: 主要來源（可以帶條件式標頭）
    ///   - fallback: 主要來源失敗時的備用（CWA fileapi＋授權碼）
    func get(_ name: String, primary: URL?, fallback: URL? = nil, maxAge: TimeInterval, force: Bool = false) async throws -> Result {
        if let task = inFlight[name] { return try await task.value }
        let file = dir.appendingPathComponent(name)
        let cached = try? Data(contentsOf: file)
        let meta = metas[name]
        if !force, let cached, let meta, Date().timeIntervalSince(meta.checkedAt) < maxAge {
            return Result(data: cached, fetchedAt: meta.fetchedAt, isStale: false)
        }
        let task = Task { try await self.download(name, file: file, cached: cached, meta: meta, primary: primary, fallback: fallback) }
        inFlight[name] = task
        defer { inFlight[name] = nil }
        return try await task.value
    }

    /// 只讀本機（剛打開 App、還沒連線時先畫出上次的資料）。
    func cached(_ name: String) -> Result? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), let meta = metas[name] else { return nil }
        return Result(data: data, fetchedAt: meta.fetchedAt, isStale: true)
    }

    private func download(_ name: String, file: URL, cached: Data?, meta: Meta?,
                          primary: URL?, fallback: URL?) async throws -> Result {
        var lastError: Error = NetError.badResponse
        for (i, url) in [primary, fallback].enumerated() {
            guard let url else { continue }
            var req = URLRequest(url: url)
            let conditional = i == 0 && cached != nil
            if conditional {
                if let tag = meta?.etag { req.setValue(tag, forHTTPHeaderField: "If-None-Match") }
                if let lm = meta?.lastModified { req.setValue(lm, forHTTPHeaderField: "If-Modified-Since") }
            }
            do {
                let (data, resp) = try await Net.session.data(for: req)
                guard let http = resp as? HTTPURLResponse else { throw NetError.badResponse }
                Usage.shared.add(data.count, source: name)
                let now = Date()
                if http.statusCode == 304, let cached, var m = meta {
                    m.checkedAt = now
                    save(name, m)
                    return Result(data: cached, fetchedAt: m.fetchedAt, isStale: false)
                }
                guard http.statusCode == 200, !data.isEmpty else { throw NetError.status(http.statusCode) }
                try data.write(to: file, options: .atomic)
                save(name, Meta(etag: i == 0 ? http.value(forHTTPHeaderField: "ETag") : nil,
                                lastModified: i == 0 ? http.value(forHTTPHeaderField: "Last-Modified") : nil,
                                fetchedAt: now, checkedAt: now))
                return Result(data: data, fetchedAt: now, isStale: false)
            } catch {
                lastError = error
            }
        }
        if let cached, let meta {
            return Result(data: cached, fetchedAt: meta.fetchedAt, isStale: true, error: Net.describe(lastError))
        }
        throw lastError
    }

    private func save(_ name: String, _ meta: Meta) {
        metas[name] = meta
        if let data = try? JSONEncoder().encode(metas) {
            try? data.write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
        }
    }

    /// 設定裡的「清除快取」。
    func clear() {
        metas = [:]
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

/// 今天用了多少流量（設定頁顯示，規劃書要求流量預算看得到）。
final class Usage: @unchecked Sendable {
    static let shared = Usage()
    private let lock = NSLock()
    private let defaults = UserDefaults.standard

    func add(_ bytes: Int, source: String) {
        lock.withLock {
            let day = Self.dayKey(Date())
            if defaults.string(forKey: "usage.day") != day {
                defaults.set(day, forKey: "usage.day")
                defaults.set(0, forKey: "usage.bytes")
            }
            defaults.set(defaults.integer(forKey: "usage.bytes") + bytes, forKey: "usage.bytes")
        }
    }

    var todayBytes: Int {
        lock.withLock {
            defaults.string(forKey: "usage.day") == Self.dayKey(Date()) ? defaults.integer(forKey: "usage.bytes") : 0
        }
    }

    private static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}
