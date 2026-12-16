import Foundation
import FootprintCore

// 開發驗證用：拿本機的 OSM 檔案修復 GPX／時間軸，輸出 GPX 與統計。完全離線。
// footprint-cli --osm roads.osm.pbf [--gpx in.gpx] [--timeline Timeline.json] --out out.gpx
//               [--every 20] [--date 2026-06-24] [--no-tags]

let args = Array(CommandLine.arguments.dropFirst())
func value(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

guard let osmPath = value("--osm"), let outPath = value("--out") else {
    fail("usage: footprint-cli --osm FILE [--gpx FILE] [--timeline FILE] --out FILE [--every M] [--date YYYY-MM-DD] [--no-tags]")
}
let started = Date()
var document: FootprintDocument
if let gpx = value("--gpx") {
    document = try GPX.read(Data(contentsOf: URL(fileURLWithPath: gpx))).document
    if let tl = value("--timeline") {
        document.activities = try GoogleTimeline.activities(Data(contentsOf: URL(fileURLWithPath: tl)))
    }
} else if let tl = value("--timeline") {
    document = try GoogleTimeline.read(Data(contentsOf: URL(fileURLWithPath: tl)))
} else { fail("need --gpx or --timeline") }
let dayFilter = value("--date")

guard document.pointCount > 0 else { fail("no points") }
let area = CoverageTiles(document: document, size: 0.01, margin: 1500)
let osmURL = URL(fileURLWithPath: osmPath)
let extract: OSMExtract
if osmPath.hasSuffix(".pbf") {
    extract = try OSMPBF.read(url: osmURL, bounds: nil, area: area)
} else if osmPath.hasSuffix(".gz") {
    extract = try OSMXML.read(Data(try Inflate.gzip(Data(contentsOf: osmURL))), area: area)
} else {
    extract = try OSMXML.read(Data(contentsOf: osmURL), area: area)
}
let loaded = Date()
let engine = RepairEngine(extract: extract, signalDelay: value("--signal-delay").flatMap(Float.init) ?? RoadNetwork.signalDelay)
if let sp = value("--skip").flatMap(Double.init) { engine.skipPenalty = sp }
if let b = value("--beta").map({ $0.split(separator: ",").compactMap { Double($0) } }), b.count == 2 { engine.tuning = (b[0], b[1]) }
if let w = value("--distance-weight").flatMap(Float.init) { engine.distanceWeight = w }
var options = RepairOptions()
if let every = value("--every").flatMap(Double.init) { options.spacing = .every(every) }

var input = document
if let dayFilter {
    // 只修這一天，其他天原樣。
    var keep = document
    keep.tracks = document.tracks.filter { $0.name == dayFilter }
    input = keep
}
var result = engine.repair(input, options: options)
var output = result.output()
if dayFilter != nil {
    var full = document
    for (i, t) in full.tracks.enumerated() where t.name == dayFilter {
        if let repaired = output.tracks.first(where: { $0.name == t.name }) { full.tracks[i] = repaired }
    }
    output = full
}
let finished = Date()
var writeOptions = GPX.WriteOptions()
writeOptions.includeRepairTags = !args.contains("--no-tags")
try GPX.write(output, options: writeOptions).write(to: URL(fileURLWithPath: outPath))

let r = result.report
var issues: [[String: Any]] = []
for s in result.segments {
    for (k, leg) in s.legs.enumerated() {
        issues.append([
            "from": s.anchors[k].point.timeText, "to": s.anchors[k + 1].point.timeText,
            "mode": leg.mode?.rawValue ?? "-", "status": leg.status.isRepaired ? (leg.status.note == nil ? "repaired" : "low") : "unchanged",
            "note": leg.status.note ?? "", "meters": Int(leg.length),
            "offset_from": Int(s.anchors[k].offset), "offset_to": Int(s.anchors[k + 1].offset),
        ])
    }
}
let summary: [String: Any] = [
    "nodes": extract.nodes.count, "ways": extract.ways.count,
    "edges": Dictionary(uniqueKeysWithValues: engine.networks.map { ($0.key.rawValue, $0.value.edges.count) }),
    "load_seconds": loaded.timeIntervalSince(started), "repair_seconds": finished.timeIntervalSince(loaded),
    "anchors": r.anchors, "snapped": r.snapped, "relocated": r.relocated, "legs": r.legs,
    "repaired": r.repairedLegs, "low_confidence": r.lowConfidenceLegs, "unchanged": r.unchangedLegs,
    "inferred_points": r.inferredPoints, "median_offset_m": r.medianOffset, "reasons": r.reasons,
]
let audit: [String: Any] = ["summary": summary, "legs": issues]
let json = try JSONSerialization.data(withJSONObject: audit, options: [.prettyPrinted, .sortedKeys])
try json.write(to: URL(fileURLWithPath: outPath + ".audit.json"))
print(String(decoding: try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
_ = result
result.options = options
