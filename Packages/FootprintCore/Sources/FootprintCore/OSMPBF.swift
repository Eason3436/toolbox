import Foundation

/// OSM PBF（.osm.pbf）讀取：一個區塊一個區塊讀，只留範圍內的節點和道路。
/// 格式：https://wiki.openstreetmap.org/wiki/PBF_Format
public enum OSMPBF {
    /// - Parameter progress: 讀到的位元組比例 0…1。
    public static func read(url: URL, bounds: BoundingBox?, area: CoverageTiles? = nil, progress: ((Double) -> Void)? = nil,
                            isCancelled: (() -> Bool)? = nil) throws -> OSMExtract {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let total = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.doubleValue ?? 0
        var extract = OSMExtract(bounds: bounds, area: area)
        var offset = 0.0
        var sawHeader = false
        while true {
            if isCancelled?() == true { throw CancellationError() }
            guard let lenData = try handle.read(upToCount: 4), lenData.count == 4 else { break }
            let headerLength = Int(lenData[lenData.startIndex]) << 24 | Int(lenData[lenData.startIndex + 1]) << 16
                | Int(lenData[lenData.startIndex + 2]) << 8 | Int(lenData[lenData.startIndex + 3])
            guard headerLength > 0, headerLength < 64 * 1024,
                  let headerData = try handle.read(upToCount: headerLength), headerData.count == headerLength else {
                throw FootprintError("PBF 檔案損毀（區塊標頭）。")
            }
            let (type, size) = try blobHeader([UInt8](headerData))
            guard size > 0, size < 64 * 1024 * 1024, let blobData = try handle.read(upToCount: size), blobData.count == size else {
                throw FootprintError("PBF 檔案損毀（區塊）。")
            }
            offset += Double(4 + headerLength + size)
            if type == "OSMHeader" {
                sawHeader = true
                let header = try blob([UInt8](blobData))
                try checkHeader(header)
            } else if type == "OSMData" {
                guard sawHeader else { throw FootprintError("這不是 OSM PBF 檔案。") }
                let block = try blob([UInt8](blobData))
                try primitiveBlock(block, into: &extract)
            }
            if total > 0 { progress?(min(1, offset / total)) }
        }
        guard sawHeader else { throw FootprintError("這不是 OSM PBF 檔案。") }
        return extract
    }

    /// 測試用：從記憶體讀。
    public static func read(data: Data, bounds: BoundingBox?) throws -> OSMExtract {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pbf-\(UUID().uuidString).pbf")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try read(url: url, bounds: bounds)
    }

    // MARK: -

    static func blobHeader(_ bytes: [UInt8]) throws -> (String, Int) {
        var type = "", size = 0
        try bytes.withUnsafeBufferPointer { buf in
            var r = Proto(buf)
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 2): type = String(decoding: try r.bytes(), as: UTF8.self)
                case (3, 0): size = Int(try r.varint())
                default: try r.skip(wire)
                }
            }
        }
        return (type, size)
    }

    static func blob(_ bytes: [UInt8]) throws -> [UInt8] {
        var raw: [UInt8]?
        var zlib: Data?
        var rawSize: Int?
        var unsupported = false
        try bytes.withUnsafeBufferPointer { buf in
            var r = Proto(buf)
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 2): raw = Array(try r.bytes())
                case (2, 0): rawSize = Int(try r.varint())
                case (3, 2): zlib = Data(try r.bytes())
                case (4, 2), (5, 2), (6, 2), (7, 2): unsupported = true; try r.skip(wire)
                default: try r.skip(wire)
                }
            }
        }
        if let raw { return raw }
        if let zlib { return try Inflate.zlib(zlib, expectedSize: rawSize) }
        throw FootprintError(unsupported ? "這個 PBF 用了不支援的壓縮方式（只支援 zlib）。" : "PBF 檔案損毀（空區塊）。")
    }

    static func checkHeader(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBufferPointer { buf in
            var r = Proto(buf)
            while let (field, wire) = try r.key() {
                if field == 4, wire == 2 {
                    let feature = String(decoding: try r.bytes(), as: UTF8.self)
                    if !["OsmSchema-V0.6", "DenseNodes", "HistoricalInformation"].contains(feature) {
                        throw FootprintError("這個 PBF 需要不支援的功能：\(feature)")
                    }
                } else { try r.skip(wire) }
            }
        }
    }

    static func primitiveBlock(_ bytes: [UInt8], into extract: inout OSMExtract) throws {
        try bytes.withUnsafeBufferPointer { buf in
            var r = Proto(buf)
            var strings: [Range<Int>] = []
            var groups: [Range<Int>] = []
            var granularity: Int64 = 100, latOffset: Int64 = 0, lonOffset: Int64 = 0
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 2):
                    var s = Proto(buf, try r.range())
                    while let (f, w) = try s.key() {
                        if f == 1, w == 2 { strings.append(try s.range()) } else { try s.skip(w) }
                    }
                case (2, 2): groups.append(try r.range())
                case (17, 0): granularity = Int64(try r.varint())
                case (19, 0): latOffset = Int64(bitPattern: try r.varint())
                case (20, 0): lonOffset = Int64(bitPattern: try r.varint())
                default: try r.skip(wire)
                }
            }
            let block = Block(buf: buf, strings: strings, granularity: granularity, latOffset: latOffset, lonOffset: lonOffset)
            for g in groups { try block.group(g, into: &extract) }
        }
    }

    struct Block {
        let buf: UnsafeBufferPointer<UInt8>
        let strings: [Range<Int>]
        let granularity: Int64, latOffset: Int64, lonOffset: Int64

        func coordinate(_ lat: Int64, _ lon: Int64) -> (Double, Double) {
            (Double(latOffset + granularity * lat) * 1e-9, Double(lonOffset + granularity * lon) * 1e-9)
        }

        func string(_ i: Int) -> String {
            guard i >= 0, i < strings.count else { return "" }
            return String(decoding: UnsafeBufferPointer(rebasing: buf[strings[i]]), as: UTF8.self)
        }

        func equals(_ i: Int, _ literal: StaticString) -> Bool {
            guard i >= 0, i < strings.count else { return false }
            let range = strings[i]
            guard range.count == literal.utf8CodeUnitCount else { return false }
            let p = literal.utf8Start
            for k in 0..<range.count where buf[range.lowerBound + k] != p[k] { return false }
            return true
        }

        func group(_ range: Range<Int>, into extract: inout OSMExtract) throws {
            var r = Proto(buf, range)
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 2): try node(try r.range(), into: &extract)
                case (2, 2): try dense(try r.range(), into: &extract)
                case (3, 2): try way(try r.range(), into: &extract)
                default: try r.skip(wire)
                }
            }
        }

        func node(_ range: Range<Int>, into extract: inout OSMExtract) throws {
            var r = Proto(buf, range)
            var id: Int64 = 0, lat: Int64 = 0, lon: Int64 = 0
            var keys: [Int] = [], vals: [Int] = []
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 0): id = Proto.zigzag(try r.varint())
                case (2, 2): keys = try r.packed().map { Int($0) }
                case (3, 2): vals = try r.packed().map { Int($0) }
                case (8, 0): lat = Proto.zigzag(try r.varint())
                case (9, 0): lon = Proto.zigzag(try r.varint())
                default: try r.skip(wire)
                }
            }
            let (la, lo) = coordinate(lat, lon)
            extract.addNode(id: id, latitude: la, longitude: lo)
            for (k, v) in zip(keys, vals) where equals(k, "highway") && equals(v, "traffic_signals") {
                if extract.nodes[id] != nil { extract.signals.insert(id) }
            }
        }

        func dense(_ range: Range<Int>, into extract: inout OSMExtract) throws {
            var r = Proto(buf, range)
            var ids: Range<Int>?, lats: Range<Int>?, lons: Range<Int>?, kv: Range<Int>?
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 2): ids = try r.range()
                case (8, 2): lats = try r.range()
                case (9, 2): lons = try r.range()
                case (10, 2): kv = try r.range()
                default: try r.skip(wire)
                }
            }
            guard let ids, let lats, let lons else { return }
            var ri = Proto(buf, ids), rla = Proto(buf, lats), rlo = Proto(buf, lons)
            var rkv = kv.map { Proto(buf, $0) }
            var id: Int64 = 0, lat: Int64 = 0, lon: Int64 = 0
            while !ri.atEnd {
                id &+= Proto.zigzag(try ri.varint())
                lat &+= Proto.zigzag(try rla.varint())
                lon &+= Proto.zigzag(try rlo.varint())
                let (la, lo) = coordinate(lat, lon)
                extract.addNode(id: id, latitude: la, longitude: lo)
                if rkv != nil {
                    // 每個節點的標籤是 k v k v … 0
                    while !(rkv!.atEnd) {
                        let k = Int(try rkv!.varint())
                        if k == 0 { break }
                        let v = Int(try rkv!.varint())
                        if equals(k, "highway"), equals(v, "traffic_signals"), extract.nodes[id] != nil {
                            extract.signals.insert(id)
                        }
                    }
                }
            }
        }

        func way(_ range: Range<Int>, into extract: inout OSMExtract) throws {
            var r = Proto(buf, range)
            var id: Int64 = 0
            var keys: Range<Int>?, vals: Range<Int>?, refs: Range<Int>?
            while let (field, wire) = try r.key() {
                switch (field, wire) {
                case (1, 0): id = Int64(bitPattern: try r.varint())
                case (2, 2): keys = try r.range()
                case (3, 2): vals = try r.range()
                case (8, 2): refs = try r.range()
                default: try r.skip(wire)
                }
            }
            guard let keys, let vals, let refs else { return }
            let k = try Proto(buf, keys).packedAll().map { Int($0) }
            let v = try Proto(buf, vals).packedAll().map { Int($0) }
            // 先用字串表比對，不是道路、軌道或交通設施範圍就不解碼其他東西（一般建築物很多）。
            guard zip(k, v).contains(where: { isInteresting($0, $1) }) else { return }
            var tags: [String: String] = [:]
            for (a, b) in zip(k, v) {
                let key = string(a)
                if OSMExtract.keptKeys.contains(key) || OSMExtract.areaKeys.contains(key) { tags[key] = string(b) }
            }
            var rr = Proto(buf, refs)
            var list: [Int64] = []
            var ref: Int64 = 0
            while !rr.atEnd {
                ref &+= Proto.zigzag(try rr.varint())
                list.append(ref)
            }
            extract.addWay(id: id, refs: list, tags: tags)
        }

        /// 這個標籤值得讀：道路、軌道，或航廈／車站／廣場範圍。
        func isInteresting(_ key: Int, _ value: Int) -> Bool {
            if equals(key, "highway") {
                return OSMExtract.highwayValues.contains(string(value)) || equals(value, "pedestrian")
            }
            if equals(key, "railway") { return OSMExtract.railwayValues.contains(string(value)) || equals(value, "station") }
            if equals(key, "aeroway") { return equals(value, "terminal") || equals(value, "aerodrome") }
            if equals(key, "building") {
                return equals(value, "train_station") || equals(value, "transportation") || equals(value, "terminal")
            }
            if equals(key, "public_transport") { return equals(value, "station") }
            if equals(key, "place") { return equals(value, "square") }
            return false
        }
    }
}

/// 最小的 protobuf 讀取器。
struct Proto {
    let buf: UnsafeBufferPointer<UInt8>
    var pos: Int
    let end: Int

    init(_ buf: UnsafeBufferPointer<UInt8>, _ range: Range<Int>? = nil) {
        self.buf = buf
        pos = range?.lowerBound ?? 0
        end = range?.upperBound ?? buf.count
    }

    var atEnd: Bool { pos >= end }

    @inline(__always) mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while pos < end {
            let b = buf[pos]
            pos += 1
            result |= UInt64(b & 0x7F) << shift
            if b < 0x80 { return result }
            shift += 7
            if shift > 63 { break }
        }
        throw FootprintError("PBF 檔案損毀（數字）。")
    }

    static func zigzag(_ v: UInt64) -> Int64 { Int64(bitPattern: (v >> 1) ^ (0 &- (v & 1))) }

    mutating func key() throws -> (Int, Int)? {
        guard pos < end else { return nil }
        let k = try varint()
        return (Int(k >> 3), Int(k & 7))
    }

    mutating func range() throws -> Range<Int> {
        let len = Int(try varint())
        guard len >= 0, pos + len <= end else { throw FootprintError("PBF 檔案損毀（長度）。") }
        defer { pos += len }
        return pos..<(pos + len)
    }

    mutating func bytes() throws -> UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(rebasing: buf[try range()])
    }

    mutating func packed() throws -> [UInt64] {
        let sub = Proto(buf, try range())
        return try sub.packedAll()
    }

    func packedAll() throws -> [UInt64] {
        var copy = self
        var out: [UInt64] = []
        while !copy.atEnd { out.append(try copy.varint()) }
        return out
    }

    mutating func skip(_ wire: Int) throws {
        switch wire {
        case 0: _ = try varint()
        case 1: pos += 8
        case 2: _ = try range()
        case 5: pos += 4
        default: throw FootprintError("PBF 檔案損毀（欄位類型）。")
        }
        guard pos <= end else { throw FootprintError("PBF 檔案損毀。") }
    }
}
