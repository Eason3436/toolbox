import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// GPX 1.0／1.1 讀寫。原始點的時間字串原樣保留。
public enum GPX {
    public static let namespace = "http://www.topografix.com/GPX/1/1"
    public static let repairNamespace = "urn:toolbox:footprint-repair:v1"

    // MARK: 讀

    public struct ReadResult: Sendable {
        public var document: FootprintDocument
        /// 沒有時間、無法使用的點數。
        public var skippedWithoutTime: Int
    }

    public static func read(_ data: Data) throws -> ReadResult {
        let delegate = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else {
            throw FootprintError("GPX 格式錯誤：\(parser.parserError?.localizedDescription ?? "無法解析")")
        }
        guard delegate.sawGPX else { throw FootprintError("這不是 GPX 檔案。") }
        let tracks = delegate.tracks.compactMap { track -> FootprintTrack? in
            let segments = track.segments.filter { !$0.points.isEmpty }
            return segments.isEmpty ? nil : FootprintTrack(name: track.name, segments: segments)
        }
        guard !tracks.isEmpty else {
            throw FootprintError(delegate.skipped > 0 ? "GPX 裡的點都沒有時間，無法修復。" : "GPX 裡沒有軌跡點。")
        }
        return ReadResult(document: FootprintDocument(tracks: tracks), skippedWithoutTime: delegate.skipped)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var tracks: [FootprintTrack] = []
        var skipped = 0
        var sawGPX = false
        private var stack: [String] = []
        private var text = ""
        private var current: (lat: Double, lon: Double)?
        private var time: String?
        private var ele: Double?
        private var status: String?
        private var original: Coordinate?
        private var manual = false
        private var source: RouteSource?
        private var mode: TravelMode?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let local = name.split(separator: ":").last.map(String.init) ?? name
            stack.append(local)
            text = ""
            switch local {
            case "gpx": sawGPX = true
            case "trk": tracks.append(FootprintTrack(name: nil, segments: []))
            case "trkseg":
                if tracks.isEmpty { tracks.append(FootprintTrack(name: nil, segments: [])) }
                tracks[tracks.count - 1].segments.append(TrackSegment(points: []))
            case "trkpt":
                if let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) {
                    current = (lat, lon)
                } else { current = nil }
                time = nil; ele = nil; status = nil; original = nil; manual = false; source = nil; mode = nil
            case "original" where namespaceURI == GPX.repairNamespace:
                if let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) {
                    original = Coordinate(latitude: lat, longitude: lon)
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let local = stack.popLast() ?? name
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let parent = stack.last
            switch local {
            case "name" where parent == "trk":
                if !tracks.isEmpty { tracks[tracks.count - 1].name = value }
            case "time" where parent == "trkpt": time = value
            case "ele" where parent == "trkpt": ele = Double(value)
            case "status" where namespaceURI == GPX.repairNamespace: status = value
            case "manual" where namespaceURI == GPX.repairNamespace: manual = value == "true"
            case "source" where namespaceURI == GPX.repairNamespace: source = RouteSource(rawValue: value)
            case "mode" where namespaceURI == GPX.repairNamespace: mode = TravelMode(rawValue: value)
            case "trkpt":
                defer { current = nil }
                guard let (lat, lon) = current, !tracks.isEmpty, !tracks[tracks.count - 1].segments.isEmpty else { return }
                guard let time, let date = ISOTime.parse(time) else { skipped += 1; return }
                let coordinate = Coordinate(latitude: lat, longitude: lon)
                guard coordinate.isValid else { skipped += 1; return }
                let kind: TrackPoint.Kind = status == "inferred" ? .inferred : .original
                let point = TrackPoint(coordinate: coordinate, time: date, timeText: time, elevation: ele,
                                       kind: kind, originalCoordinate: original, isManual: manual,
                                       routeSource: kind == .inferred ? source : nil, mode: kind == .inferred ? mode : nil)
                let t = tracks.count - 1, s = tracks[t].segments.count - 1
                tracks[t].segments[s].points.append(point)
            default: break
            }
            text = ""
        }
    }

    // MARK: 寫

    public struct WriteOptions: Sendable {
        /// 加上 `repair:` 擴充標記（哪些點是估算的、原本位置）。一般 App 會略過不認得的擴充。
        public var includeRepairTags = true
        public var creator = "Toolbox Footprint Repair"
        public init(includeRepairTags: Bool = true) { self.includeRepairTags = includeRepairTags }
    }

    public static func write(_ document: FootprintDocument, options: WriteOptions = WriteOptions()) -> Data {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<gpx version=\"1.1\" creator=\"\(escape(options.creator))\" xmlns=\"\(namespace)\""
        if options.includeRepairTags { out += " xmlns:repair=\"\(repairNamespace)\"" }
        out += ">\n"
        out += "  <metadata>\n"
        let note = options.includeRepairTags ? "（擴充標記 status = inferred，source 是路線來源）" : ""
        out += "    <desc>原始定位點的時間未修改；補上的點\(note)位置是依路網推估或手繪的路線，"
            + "時間是依預估通行時間在前後兩個原始時間之間分配，不是實際紀錄，也不代表當時的速度。</desc>\n"
        out += "    <copyright author=\"OpenStreetMap contributors\"><license>https://www.openstreetmap.org/copyright</license></copyright>\n"
        out += "  </metadata>\n"
        for track in document.tracks {
            out += "  <trk>\n"
            if let name = track.name { out += "    <name>\(escape(name))</name>\n" }
            for segment in track.segments where !segment.points.isEmpty {
                out += "    <trkseg>\n"
                for p in segment.points {
                    out += "      <trkpt lat=\"\(fmt(p.coordinate.latitude))\" lon=\"\(fmt(p.coordinate.longitude))\">"
                    if let ele = p.elevation { out += "<ele>\(String(format: "%.1f", ele))</ele>" }
                    out += "<time>\(escape(p.kind == .original ? p.timeText : ISOTime.format(p.time)))</time>"
                    if options.includeRepairTags {
                        let moved = p.originalCoordinate.map { Geo.distance($0, p.coordinate) > 0.5 } ?? false
                        let status = p.kind == .inferred ? "inferred" : (moved ? "snapped" : "original")
                        out += "<extensions><repair:status>\(status)</repair:status>"
                        if p.isManual { out += "<repair:manual>true</repair:manual>" }
                        if p.kind == .inferred {
                            if let source = p.routeSource { out += "<repair:source>\(source.rawValue)</repair:source>" }
                            if let mode = p.mode { out += "<repair:mode>\(mode.rawValue)</repair:mode>" }
                        }
                        if moved, let o = p.originalCoordinate {
                            out += "<repair:original lat=\"\(fmt(o.latitude))\" lon=\"\(fmt(o.longitude))\"/>"
                        }
                        out += "</extensions>"
                    }
                    out += "</trkpt>\n"
                }
                out += "    </trkseg>\n"
            }
            out += "  </trk>\n"
        }
        out += "</gpx>\n"
        return Data(out.utf8)
    }

    static func fmt(_ v: Double) -> String { String(format: "%.7f", v) }

    static func escape(_ s: String) -> String {
        var r = ""
        for c in s {
            switch c {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += "&quot;"
            default: r.append(c)
            }
        }
        return r
    }
}
