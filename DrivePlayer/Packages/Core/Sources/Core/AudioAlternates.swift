import Foundation

/// 好幾條音軌的 MP4，音軌要排成「擇一播放」（tkhd 的 alternate_group 一樣、只有一條 enabled），
/// 播放器才會只播一條、並且讓人切換。有些封裝工具（MP4Box、杜比的 mp4muxer）沒有排，
/// 每條音軌都是 enabled、alternate_group 是 0，AVPlayer 會把全部音軌一起播出來，聲音疊在一起。
///
/// 這裡找出要改的位元組（大小不變，串流代理送出時直接蓋掉）。
public enum AudioAlternates {
    struct Track {
        var isAudio: Bool
        var codec: String
        var enabled: Bool
        var group: Int
        /// tkhd 的 flags 最後一個位元組、alternate_group 的位置（相對 moov 開頭）
        var flagsOffset: Int
        var groupOffset: Int
    }

    /// 回傳（相對 moov 開頭的位置, 新的位元組）。音軌不到兩條、或本來就排好了回傳空的
    public static func patches(inMoov bytes: [UInt8]) -> [(offset: Int, replacement: [UInt8])] {
        guard let moov = boxes(bytes, 0..<bytes.count).first, moov.type == "moov" else { return [] }
        let tracks = boxes(bytes, moov.body).filter { $0.type == "trak" }.compactMap { track(bytes, $0.body) }
        let audio = tracks.filter(\.isAudio)
        guard audio.count > 1 else { return [] }

        // 群組：音軌本來就同一組（而且別種軌沒用到）就沿用，不然用一個沒人用的號碼
        var group = audio[0].group
        let shared = group != 0 && audio.allSatisfy { $0.group == group }
            && !tracks.contains { !$0.isAudio && $0.group == group }
        if !shared {
            group = (tracks.map(\.group).max() ?? 0) + 1
            if group > Int(Int16.max) { group = 1 }
        }

        // 留哪一條開著：檔案標成開著、iPhone 又能播的第一條
        let keep = audio.firstIndex { $0.enabled && likelyPlayable($0.codec) }
            ?? audio.firstIndex { likelyPlayable($0.codec) }
            ?? audio.firstIndex(where: \.enabled)
            ?? 0

        var out: [(Int, [UInt8])] = []
        for (i, t) in audio.enumerated() {
            if t.group != group {
                out.append((t.groupOffset, [UInt8(truncatingIfNeeded: group >> 8), UInt8(truncatingIfNeeded: group)]))
            }
            if t.enabled != (i == keep) {
                let flags = bytes[t.flagsOffset]
                out.append((t.flagsOffset, [i == keep ? flags | 1 : flags & ~1]))
            }
        }
        return out
    }

    /// 把 `patches` 套到 moov 上
    public static func apply(toMoov bytes: inout [UInt8]) {
        for patch in patches(inMoov: bytes) {
            for (j, byte) in patch.replacement.enumerated() { bytes[patch.offset + j] = byte }
        }
    }

    /// DTS 系統解不了；TrueHD 沒被代理轉成 PCM 的話也解不了
    static func likelyPlayable(_ codec: String) -> Bool {
        !(codec.hasPrefix("dts") || codec == "mlpa")
    }

    // MARK: - 讀盒子

    struct RawBox {
        var type: String
        var body: Range<Int>
    }

    static func boxes(_ b: [UInt8], _ range: Range<Int>) -> [RawBox] {
        var out: [RawBox] = []
        var p = range.lowerBound
        while p + 8 <= range.upperBound {
            var size = Int(BE.u32(b, p))
            var header = 8
            if size == 1 {
                guard p + 16 <= range.upperBound else { break }
                size = Int(truncatingIfNeeded: BE.u64(b, p + 8))
                header = 16
            } else if size == 0 {
                size = range.upperBound - p
            }
            guard size >= header, p + size <= range.upperBound else { break }
            out.append(RawBox(type: String(decoding: b[(p + 4)..<(p + 8)], as: UTF8.self), body: (p + header)..<(p + size)))
            p += size
        }
        return out
    }

    static func track(_ b: [UInt8], _ trak: Range<Int>) -> Track? {
        let children = boxes(b, trak)
        guard let tkhd = children.first(where: { $0.type == "tkhd" })?.body, !tkhd.isEmpty else { return nil }
        let groupOffset = tkhd.lowerBound + (b[tkhd.lowerBound] == 1 ? 46 : 34)
        guard groupOffset + 2 <= tkhd.upperBound else { return nil }
        var isAudio = false
        var codec = ""
        if let mdia = children.first(where: { $0.type == "mdia" }) {
            let inner = boxes(b, mdia.body)
            if let hdlr = inner.first(where: { $0.type == "hdlr" })?.body, hdlr.count >= 12 {
                isAudio = String(decoding: b[(hdlr.lowerBound + 8)..<(hdlr.lowerBound + 12)], as: UTF8.self) == "soun"
            }
            if let minf = inner.first(where: { $0.type == "minf" }),
               let stbl = boxes(b, minf.body).first(where: { $0.type == "stbl" }),
               let stsd = boxes(b, stbl.body).first(where: { $0.type == "stsd" })?.body, stsd.count >= 16 {
                codec = String(decoding: b[(stsd.lowerBound + 12)..<(stsd.lowerBound + 16)], as: UTF8.self)
            }
        }
        let flagsOffset = tkhd.lowerBound + 3
        return Track(isAudio: isAudio, codec: codec, enabled: b[flagsOffset] & 1 != 0,
                     group: Int(b[groupOffset]) << 8 | Int(b[groupOffset + 1]),
                     flagsOffset: flagsOffset, groupOffset: groupOffset)
    }
}
