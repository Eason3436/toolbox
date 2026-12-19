import Foundation

/// 一條 OSM 路（只留道路需要的標籤）。
public struct OSMWay: Sendable, Hashable {
    public var id: Int64
    public var nodes: [Int64]
    public var tags: [String: String]

    public init(id: Int64, nodes: [Int64], tags: [String: String]) {
        self.id = id
        self.nodes = nodes
        self.tags = tags
    }
}

/// 一塊沒有可靠道路可以吸附的範圍（封閉的 OSM 路，例如航廈、車站、廣場）。
/// 在這些範圍裡的步行點，只會吸附到人行步道或室內通道，不會吸到旁邊的汽車道路。
public struct OSMArea: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case terminal, airport, station, plaza

        public var label: String {
            switch self {
            case .terminal: return "航廈"
            case .airport: return "機場"
            case .station: return "車站"
            case .plaza: return "廣場"
            }
        }
    }

    public var id: Int64
    public var kind: Kind
    public var nodes: [Int64]

    public init(id: Int64, kind: Kind, nodes: [Int64]) {
        self.id = id
        self.kind = kind
        self.nodes = nodes
    }

    /// 依 OSM 標籤判斷（只認交通相關的範圍；一般建築物太多，不讀）。
    public static func kind(tags: [String: String]) -> Kind? {
        let aeroway = tags["aeroway"], building = tags["building"]
        if aeroway == "terminal" || building == "terminal" { return .terminal }
        if aeroway == "aerodrome" { return .airport }
        if ["train_station", "transportation"].contains(building ?? "") || tags["railway"] == "station"
            || tags["public_transport"] == "station" { return .station }
        if (tags["highway"] == "pedestrian" && tags["area"] == "yes") || tags["place"] == "square" { return .plaza }
        return nil
    }
}

/// 從 OSM 檔案讀出、範圍內的道路、軌道與交通設施範圍。
public struct OSMExtract: Sendable {
    public var nodes: [Int64: Coordinate] = [:]
    /// 有紅綠燈的節點（汽車通過時加一點等待時間）。
    public var signals: Set<Int64> = []
    public var ways: [OSMWay] = []
    public var areas: [OSMArea] = []
    /// 只留這個範圍內的節點；nil = 全部。
    public var bounds: BoundingBox?
    /// 只留這些方格裡的節點（足跡走廊）；nil = 不限。
    public var area: CoverageTiles?

    public init(bounds: BoundingBox? = nil, area: CoverageTiles? = nil) {
        self.bounds = bounds
        self.area = area
    }

    /// 用得到的道路類型。
    public static let highwayValues: Set<String> = [
        "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential",
        "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link",
        "living_street", "service", "pedestrian", "track", "road", "footway", "path", "steps",
        "cycleway", "bridleway", "corridor", "busway", "platform",
    ]

    /// 用得到的軌道類型（客運路線；廢線、施工中不算）。
    public static let railwayValues: Set<String> = [
        "rail", "narrow_gauge", "subway", "light_rail", "monorail", "tram", "funicular",
    ]

    /// 讀範圍（航廈、車站、廣場）要看的標籤。
    public static let areaKeys: Set<String> = ["aeroway", "building", "railway", "public_transport", "highway", "area", "place"]

    /// 要保留的路標籤（其他丟掉省記憶體）。
    public static let keptKeys: Set<String> = [
        "highway", "oneway", "junction", "maxspeed", "access", "motor_vehicle", "motorcar", "vehicle",
        "foot", "bicycle", "area", "service", "oneway:bicycle", "sidewalk", "tunnel", "bridge",
        "railway", "highspeed",
    ]

    mutating func addNode(id: Int64, latitude: Double, longitude: Double) {
        if let bounds, !bounds.contains(latitude: latitude, longitude: longitude) { return }
        if let area, !area.contains(latitude: latitude, longitude: longitude) { return }
        nodes[id] = Coordinate(latitude: latitude, longitude: longitude)
    }

    /// 節點都讀過了才加路（PBF／Overpass 都是先節點後路），範圍外的路直接丟掉。
    mutating func addWay(id: Int64, refs: [Int64], tags: [String: String]) {
        if bounds != nil || area != nil, !nodes.isEmpty, !refs.contains(where: { nodes[$0] != nil }) { return }
        if let kind = OSMArea.kind(tags: tags), refs.count >= 4, refs.first == refs.last {
            areas.append(OSMArea(id: id, kind: kind, nodes: refs))
        }
        let isRoad = tags["highway"].map(Self.highwayValues.contains) == true && tags["area"] != "yes"
        let isRail = tags["railway"].map(Self.railwayValues.contains) == true
        guard isRoad || isRail else { return }
        ways.append(OSMWay(id: id, nodes: refs, tags: tags.filter { Self.keptKeys.contains($0.key) }))
    }

    /// 合併另一份（下載的多個方格）。
    public mutating func merge(_ other: OSMExtract) {
        nodes.merge(other.nodes) { a, _ in a }
        signals.formUnion(other.signals)
        var seen = Set(ways.map(\.id))
        for w in other.ways where seen.insert(w.id).inserted { ways.append(w) }
        var seenAreas = Set(areas.map(\.id))
        for a in other.areas where seenAreas.insert(a.id).inserted { areas.append(a) }
    }
}

/// OSM XML（.osm、Overpass 的輸出）。
public enum OSMXML {
    public static func read(_ data: Data, bounds: BoundingBox? = nil, area: CoverageTiles? = nil) throws -> OSMExtract {
        let delegate = Reader(bounds: bounds, area: area)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw FootprintError("OSM 檔案格式錯誤：\(parser.parserError?.localizedDescription ?? "無法解析")")
        }
        guard delegate.sawOSM else { throw FootprintError("這不是 OSM 資料。") }
        return delegate.extract
    }

    /// 從檔案串流讀（大檔不必整個載入記憶體）。
    public static func read(url: URL, bounds: BoundingBox? = nil, area: CoverageTiles? = nil) throws -> OSMExtract {
        let delegate = Reader(bounds: bounds, area: area)
        guard let parser = XMLParser(contentsOf: url) else { throw FootprintError("無法開啟 OSM 檔案。") }
        parser.delegate = delegate
        guard parser.parse() else {
            throw FootprintError("OSM 檔案格式錯誤：\(parser.parserError?.localizedDescription ?? "無法解析")")
        }
        guard delegate.sawOSM else { throw FootprintError("這不是 OSM 資料。") }
        return delegate.extract
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var extract: OSMExtract
        var sawOSM = false
        private var wayID: Int64?
        private var refs: [Int64] = []
        private var tags: [String: String] = [:]
        private var nodeID: Int64?

        init(bounds: BoundingBox?, area: CoverageTiles?) { extract = OSMExtract(bounds: bounds, area: area) }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch name {
            case "osm": sawOSM = true
            case "node":
                guard let id = a["id"].flatMap(Int64.init), let lat = a["lat"].flatMap(Double.init),
                      let lon = a["lon"].flatMap(Double.init) else { return }
                extract.addNode(id: id, latitude: lat, longitude: lon)
                nodeID = id
            case "way":
                wayID = a["id"].flatMap(Int64.init); refs = []; tags = [:]
            case "nd":
                if wayID != nil, let r = a["ref"].flatMap(Int64.init) { refs.append(r) }
            case "tag":
                guard let k = a["k"], let v = a["v"] else { return }
                if wayID != nil { tags[k] = v } else if let nodeID, k == "highway", v == "traffic_signals" {
                    extract.signals.insert(nodeID)
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "way":
                if let wayID { extract.addWay(id: wayID, refs: refs, tags: tags) }
                wayID = nil
            case "node": nodeID = nil
            default: break
            }
        }
    }
}

#if canImport(FoundationXML)
import FoundationXML
#endif
