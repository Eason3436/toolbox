import Foundation

/// Google 時間軸（地圖記錄）匯出的 JSON。支援：
/// - iPhone 裝置上匯出的陣列格式（`startTime`／`activity`／`visit`／`timelinePath`，`geo:lat,lng`）
/// - Android 匯出的 `semanticSegments`（`"25.03°, 121.56°"`，含 `rawSignals`）
/// - Takeout 舊版 `Records.json`（`locations`）
/// - Takeout 舊版每月語意紀錄（`timelineObjects`）
public enum GoogleTimeline {
    public struct Options: Sendable {
        /// 停留地點的位置也當成定位點（停留開始、結束各一點）。
        public var includeVisits = true
        /// Records／rawSignals 精確度比這個差的點不用（公尺）。
        public var maxAccuracy = 150.0
        /// 沒有時區資訊時，用來決定每天的分界。
        public var timeZone = TimeZone.current
        public init() {}
    }

    public static func read(_ data: Data, options: Options = Options()) throws -> FootprintDocument {
        let json: Any
        do { json = try JSONSerialization.jsonObject(with: data) } catch {
            throw FootprintError("JSON 格式錯誤，無法讀取。")
        }
        var builder = Builder(options: options)
        if let array = json as? [[String: Any]] {
            builder.readDeviceArray(array)
        } else if let object = json as? [String: Any] {
            if let segments = object["semanticSegments"] as? [[String: Any]] {
                builder.readSemanticSegments(segments)
                if let raw = object["rawSignals"] as? [[String: Any]] { builder.readRawSignals(raw) }
            } else if let locations = object["locations"] as? [[String: Any]] {
                builder.readRecords(locations)
            } else if let objects = object["timelineObjects"] as? [[String: Any]] {
                builder.readTimelineObjects(objects)
            } else {
                throw FootprintError("看不出是哪一種 Google 時間軸格式。")
            }
        } else {
            throw FootprintError("看不出是哪一種 Google 時間軸格式。")
        }
        let document = builder.document()
        guard document.pointCount > 0 else { throw FootprintError("這份時間軸裡沒有可用的定位點。") }
        return document
    }

    /// 只讀活動（交通方式），用來搭配另外匯入的 GPX。
    public static func activities(_ data: Data) throws -> [Activity] {
        var options = Options()
        options.includeVisits = false
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw FootprintError("JSON 格式錯誤，無法讀取。") }
        var builder = Builder(options: options)
        if let array = json as? [[String: Any]] { builder.readDeviceArray(array) }
        else if let object = json as? [String: Any] {
            if let segments = object["semanticSegments"] as? [[String: Any]] { builder.readSemanticSegments(segments) }
            else if let objects = object["timelineObjects"] as? [[String: Any]] { builder.readTimelineObjects(objects) }
        }
        return builder.activities.sorted { $0.start < $1.start }
    }

    // MARK: -

    /// 來源優先順序：路徑 > 原始訊號 > 活動起訖 > 停留。同一秒只留一個。
    enum Source: Int { case path = 0, raw = 1, activityEnd = 2, visit = 3 }

    struct Builder {
        let options: Options
        var points: [(point: TrackPoint, day: String, source: Source)] = []
        var activities: [Activity] = []

        init(options: Options) { self.options = options }

        mutating func add(_ c: Coordinate?, time: Date?, text: String?, source: Source) {
            guard let c, c.isValid, let time else { return }
            let text = text ?? ISOTime.format(time)
            points.append((TrackPoint(coordinate: c, time: time, timeText: text), day(for: text, time: time), source))
        }

        func day(for text: String, time: Date) -> String {
            // 字串自己帶了時區（+09:00），就用字串上的日期；否則用使用者的時區。
            let hasOffset = text.count > 19 && !text.hasSuffix("Z") && !text.hasSuffix("z")
                && (text.dropFirst(19).contains("+") || text.dropFirst(19).contains("-"))
            return hasOffset ? String(text.prefix(10)) : ISOTime.dayString(time, timeZone: options.timeZone)
        }

        // iPhone 匯出
        mutating func readDeviceArray(_ items: [[String: Any]]) {
            for item in items {
                guard let startText = item["startTime"] as? String, let start = ISOTime.parse(startText) else { continue }
                let endText = item["endTime"] as? String
                let end = endText.flatMap(ISOTime.parse)
                if let path = item["timelinePath"] as? [[String: Any]] {
                    for p in path {
                        let offset = double(p["durationMinutesOffsetFromStartTime"]) ?? 0
                        let time = start.addingTimeInterval(offset * 60)
                        add(coordinate(p["point"]), time: time, text: ISOTime.format(time, likeTemplate: startText), source: .path)
                    }
                }
                if let a = item["activity"] as? [String: Any] {
                    let top = a["topCandidate"] as? [String: Any]
                    let mode = TravelMode.parse(top?["type"] as? String ?? "")
                    if let end {
                        activities.append(Activity(start: start, end: end, mode: mode,
                                                   probability: double(top?["probability"]) ?? double(a["probability"]) ?? 0,
                                                   distance: double(a["distanceMeters"])))
                    }
                    add(coordinate(a["start"]), time: start, text: startText, source: .activityEnd)
                    add(coordinate(a["end"]), time: end, text: endText, source: .activityEnd)
                }
                if options.includeVisits, let v = item["visit"] as? [String: Any] {
                    let top = v["topCandidate"] as? [String: Any]
                    let c = coordinate(top?["placeLocation"])
                    add(c, time: start, text: startText, source: .visit)
                    add(c, time: end, text: endText, source: .visit)
                }
            }
        }

        // Android 匯出
        mutating func readSemanticSegments(_ segments: [[String: Any]]) {
            for s in segments {
                let startText = s["startTime"] as? String, endText = s["endTime"] as? String
                let start = startText.flatMap(ISOTime.parse), end = endText.flatMap(ISOTime.parse)
                if let path = s["timelinePath"] as? [[String: Any]] {
                    for p in path {
                        let text = p["time"] as? String
                        add(coordinate(p["point"]), time: text.flatMap(ISOTime.parse), text: text, source: .path)
                    }
                }
                if let a = s["activity"] as? [String: Any], let start, let end {
                    let top = a["topCandidate"] as? [String: Any]
                    activities.append(Activity(start: start, end: end, mode: TravelMode.parse(top?["type"] as? String ?? ""),
                                               probability: double(top?["probability"]) ?? double(a["probability"]) ?? 0,
                                               distance: double(a["distanceMeters"])))
                    add(coordinate((a["start"] as? [String: Any])?["latLng"]), time: start, text: startText, source: .activityEnd)
                    add(coordinate((a["end"] as? [String: Any])?["latLng"]), time: end, text: endText, source: .activityEnd)
                }
                if options.includeVisits, let v = s["visit"] as? [String: Any] {
                    let place = (v["topCandidate"] as? [String: Any])?["placeLocation"] as? [String: Any]
                    let c = coordinate(place?["latLng"])
                    add(c, time: start, text: startText, source: .visit)
                    add(c, time: end, text: endText, source: .visit)
                }
            }
        }

        mutating func readRawSignals(_ signals: [[String: Any]]) {
            for s in signals {
                guard let position = s["position"] as? [String: Any] else { continue }
                if let accuracy = double(position["accuracyMeters"]), accuracy > options.maxAccuracy { continue }
                let text = position["timestamp"] as? String
                add(coordinate(position["LatLng"] ?? position["latLng"]), time: text.flatMap(ISOTime.parse), text: text, source: .raw)
            }
        }

        // Takeout Records.json
        mutating func readRecords(_ locations: [[String: Any]]) {
            for l in locations {
                if let accuracy = double(l["accuracy"]), accuracy > options.maxAccuracy { continue }
                guard let lat = double(l["latitudeE7"]), let lon = double(l["longitudeE7"]) else { continue }
                var text = l["timestamp"] as? String
                var time = text.flatMap(ISOTime.parse)
                if time == nil, let ms = double(l["timestampMs"]) {
                    time = Date(timeIntervalSince1970: ms / 1000)
                    text = nil
                }
                add(Coordinate(latitude: lat / 1e7, longitude: lon / 1e7), time: time, text: text, source: .raw)
            }
        }

        // Takeout 每月語意紀錄
        mutating func readTimelineObjects(_ objects: [[String: Any]]) {
            for o in objects {
                if let a = o["activitySegment"] as? [String: Any] {
                    let duration = a["duration"] as? [String: Any]
                    let startText = duration?["startTimestamp"] as? String, endText = duration?["endTimestamp"] as? String
                    let start = startText.flatMap(ISOTime.parse) ?? double(duration?["startTimestampMs"]).map { Date(timeIntervalSince1970: $0 / 1000) }
                    let end = endText.flatMap(ISOTime.parse) ?? double(duration?["endTimestampMs"]).map { Date(timeIntervalSince1970: $0 / 1000) }
                    if let start, let end {
                        activities.append(Activity(start: start, end: end, mode: TravelMode.parse(a["activityType"] as? String ?? ""),
                                                   probability: confidence(a["confidence"]), distance: double(a["distance"])))
                    }
                    add(e7(a["startLocation"]), time: start, text: startText, source: .activityEnd)
                    add(e7(a["endLocation"]), time: end, text: endText, source: .activityEnd)
                    if let raw = (a["simplifiedRawPath"] as? [String: Any])?["points"] as? [[String: Any]] {
                        for p in raw {
                            let text = p["timestamp"] as? String
                            let time = text.flatMap(ISOTime.parse) ?? double(p["timestampMs"]).map { Date(timeIntervalSince1970: $0 / 1000) }
                            add(e7(p), time: time, text: text, source: .path)
                        }
                    }
                }
                if options.includeVisits, let v = o["placeVisit"] as? [String: Any] {
                    let duration = v["duration"] as? [String: Any]
                    let startText = duration?["startTimestamp"] as? String, endText = duration?["endTimestamp"] as? String
                    let c = e7(v["location"])
                    add(c, time: startText.flatMap(ISOTime.parse), text: startText, source: .visit)
                    add(c, time: endText.flatMap(ISOTime.parse), text: endText, source: .visit)
                }
            }
        }

        func document() -> FootprintDocument {
            // 依時間排序；同一秒內留優先順序最高的來源。
            let sorted = points.sorted { a, b in
                if a.point.time != b.point.time { return a.point.time < b.point.time }
                return a.source.rawValue < b.source.rawValue
            }
            var kept: [(point: TrackPoint, day: String, source: Source)] = []
            for item in sorted {
                if let last = kept.last, abs(last.point.time.timeIntervalSince(item.point.time)) < 1 { continue }
                kept.append(item)
            }
            var tracks: [FootprintTrack] = []
            for item in kept {
                if tracks.last?.name == item.day {
                    tracks[tracks.count - 1].segments[0].points.append(item.point)
                } else {
                    tracks.append(FootprintTrack(name: item.day, segments: [TrackSegment(points: [item.point])]))
                }
            }
            return FootprintDocument(tracks: tracks, activities: activities.sorted { $0.start < $1.start })
        }
    }

    // MARK: 欄位解析

    static func double(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func confidence(_ value: Any?) -> Double {
        if let d = double(value) { return d }
        switch (value as? String)?.uppercased() {
        case "HIGH": return 0.9
        case "MEDIUM": return 0.6
        case "LOW": return 0.3
        default: return 0.5
        }
    }

    static func e7(_ value: Any?) -> Coordinate? {
        guard let o = value as? [String: Any],
              let lat = double(o["latitudeE7"] ?? o["latE7"]), let lon = double(o["longitudeE7"] ?? o["lngE7"]) else { return nil }
        return Coordinate(latitude: lat / 1e7, longitude: lon / 1e7)
    }

    /// "geo:25.03,121.56" 或 "25.0335393°, 121.5645023°"。
    static func coordinate(_ value: Any?) -> Coordinate? {
        guard var s = value as? String else {
            if let o = value as? [String: Any] { return coordinate(o["latLng"]) ?? e7(o) }
            return nil
        }
        if s.hasPrefix("geo:") { s.removeFirst(4) }
        s = s.replacingOccurrences(of: "°", with: "")
        let parts = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else { return nil }
        return Coordinate(latitude: lat, longitude: lon)
    }
}

extension ISOTime {
    /// 用跟 `template` 一樣的時區與小數位數格式化（時間軸路徑點用起點時間＋分鐘算出來）。
    public static func format(_ date: Date, likeTemplate template: String) -> String {
        guard template.count >= 19 else { return format(date) }
        let tail = template.dropFirst(19)
        var offsetSeconds = 0
        var suffix = "Z"
        if let signIndex = tail.firstIndex(where: { $0 == "+" || $0 == "-" }) {
            suffix = String(tail[signIndex...])
            let digits = suffix.dropFirst().filter(\.isNumber)
            if digits.count >= 2, let h = Int(digits.prefix(2)) {
                let m = digits.count >= 4 ? Int(digits.dropFirst(2).prefix(2)) ?? 0 : 0
                offsetSeconds = (suffix.first == "-" ? -1 : 1) * (h * 3600 + m * 60)
            }
        }
        let millis = tail.hasPrefix(".")
        let local = date.addingTimeInterval(TimeInterval(offsetSeconds))
        var base = String(format(local).dropLast()) // 去掉 Z
        if millis {
            let ms = Int(((local.timeIntervalSince1970 - floor(local.timeIntervalSince1970)) * 1000).rounded())
            base += String(format: ".%03d", min(999, ms))
        }
        return base + suffix
    }
}
