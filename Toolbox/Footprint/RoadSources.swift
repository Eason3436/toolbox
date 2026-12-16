import Foundation
import FootprintCore

struct RoadMapFile: Identifiable, Hashable {
    let url: URL
    let size: Int64
    let date: Date
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// 使用者匯入的 OSM 路網檔（.osm.pbf／.osm／.osm.gz），存在 App 裡，完全離線使用。
/// 例如從 download.openstreetmap.fr、Geofabrik、BBBike 下載某個地區的檔案。
enum RoadMapStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Footprints/Maps", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    static func isSupported(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".pbf") || name.hasSuffix(".osm") || name.hasSuffix(".osm.gz") || name.hasSuffix(".osm.xml")
    }

    static func list() -> [RoadMapFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return urls.filter(isSupported).compactMap { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return RoadMapFile(url: url, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
    }

    @discardableResult
    static func add(_ url: URL) throws -> URL {
        guard isSupported(url) else { throw FootprintError("只支援 .osm.pbf、.osm、.osm.gz 路網檔。") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // 一律複製：原檔是使用者的，不搬動。
        let dest = folder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }

    /// 只讀足跡經過的方格（大檔也不會整個讀進記憶體）。
    static func load(_ url: URL, for document: FootprintDocument,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> OSMExtract {
        let area = CoverageTiles(document: document, size: 0.01, margin: 1500)
        return try await Task.detached(priority: .userInitiated) {
            let name = url.lastPathComponent.lowercased()
            if name.hasSuffix(".pbf") {
                return try OSMPBF.read(url: url, bounds: nil, area: area, progress: progress, isCancelled: { Task.isCancelled })
            } else if name.hasSuffix(".gz") {
                let xml = try Inflate.gzip(Data(contentsOf: url, options: .mappedIfSafe))
                return try OSMXML.read(Data(xml), area: area)
            } else {
                return try OSMXML.read(url: url, area: area)
            }
        }.value
    }
}

/// 經過同意後，從 OpenStreetMap 的 Overpass API 下載足跡經過方格的道路。
/// 只送出方格的經緯度範圍；足跡點、時間、檔案都不會送出。下載過的方格存在快取，下次不用再下載。
enum RoadDownloader {
    static let endpoints = [
        "https://overpass-api.de/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
    ]
    static let maxTiles = 80

    static func tiles(for document: FootprintDocument) -> CoverageTiles {
        CoverageTiles(document: document, size: 0.01, margin: 1000).coarsened(to: 0.05)
    }

    static var cacheFolder: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("FootprintRoads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func download(for document: FootprintDocument,
                         progress: @escaping @Sendable (Int, Int) -> Void) async throws -> OSMExtract {
        let boxes = tiles(for: document).boxes
        guard boxes.count <= maxTiles else {
            throw FootprintError("這份足跡範圍太大（\(boxes.count) 個方格）。請改用路網檔，或只匯入部分日期。")
        }
        let area = CoverageTiles(document: document, size: 0.01, margin: 1500)
        var merged = OSMExtract(area: area)
        progress(0, boxes.count)
        for (i, box) in boxes.enumerated() {
            try Task.checkCancellation()
            let data = try await fetch(box)
            let part = try await Task.detached(priority: .userInitiated) { try OSMXML.read(data, area: area) }.value
            merged.merge(part)
            progress(i + 1, boxes.count)
        }
        return merged
    }

    static func fetch(_ box: BoundingBox) async throws -> Data {
        let cached = cacheFolder.appendingPathComponent(OverpassQuery.cacheName(for: box))
        if let v = try? cached.resourceValues(forKeys: [.contentModificationDateKey]),
           let date = v.contentModificationDate, Date().timeIntervalSince(date) < 60 * 86_400,
           let data = try? Data(contentsOf: cached) {
            return data
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        let session = URLSession(configuration: config)
        var lastError: Error = FootprintError("下載道路失敗。")
        for endpoint in endpoints {
            guard let url = URL(string: endpoint) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("Toolbox-FootprintRepair/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let query = OverpassQuery.roads(in: box).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            request.httpBody = Data("data=\(query)".utf8)
            do {
                let (data, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let head = String(decoding: data.prefix(400), as: UTF8.self)
                guard code == 200, head.contains("<osm") else {
                    lastError = FootprintError(code == 429 ? "道路伺服器忙碌，請稍後再試。" : "道路伺服器回應錯誤（\(code)）。")
                    continue
                }
                try? data.write(to: cached, options: .atomic)
                return data
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}
