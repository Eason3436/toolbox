import XCTest
@testable import Core

final class AudioAlternatesTests: XCTestCase {
    /// 一條軌：tkhd（flags、alternate_group）＋ hdlr ＋ stsd
    private func trak(handler: String, codec: String, enabled: Bool, group: Int, version: UInt8 = 0) -> MP4Box {
        var tkhd: [UInt8] = [version, 0, 0, enabled ? 3 : 2]
        tkhd.append(contentsOf: [UInt8](repeating: 0, count: version == 1 ? 32 : 20)) // 時間、track ID、長度
        tkhd.append(contentsOf: [UInt8](repeating: 0, count: 8)) // reserved
        tkhd.append(contentsOf: [0, 0]) // layer
        tkhd.append(contentsOf: [UInt8(group >> 8), UInt8(group & 0xFF)])
        tkhd.append(contentsOf: [UInt8](repeating: 0, count: 48)) // volume、matrix、寬高
        var hdlr: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
        hdlr.append(contentsOf: Array(handler.utf8))
        hdlr.append(contentsOf: [UInt8](repeating: 0, count: 13))
        var stsd: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 16]
        stsd.append(contentsOf: Array(codec.utf8))
        stsd.append(contentsOf: [UInt8](repeating: 0, count: 8))
        return MP4Box(type: "trak", children: [
            MP4Box(type: "tkhd", payload: tkhd),
            MP4Box(type: "mdia", children: [
                MP4Box(type: "hdlr", payload: hdlr),
                MP4Box(type: "minf", children: [MP4Box(type: "stbl", children: [MP4Box(type: "stsd", payload: stsd)])]),
            ]),
        ])
    }

    private func moov(_ traks: [MP4Box]) -> [UInt8] {
        MP4Box(type: "moov", children: [MP4Box(type: "mvhd", payload: [UInt8](repeating: 0, count: 100))] + traks).serialized()
    }

    /// 套用後每條軌的（enabled, group）
    private func state(_ bytes: [UInt8]) -> [(Bool, Int)] {
        var patched = bytes
        AudioAlternates.apply(toMoov: &patched)
        XCTAssertEqual(patched.count, bytes.count)
        let moov = AudioAlternates.boxes(patched, 0..<patched.count)[0]
        return AudioAlternates.boxes(patched, moov.body).filter { $0.type == "trak" }
            .compactMap { AudioAlternates.track(patched, $0.body) }.map { ($0.enabled, $0.group) }
    }

    /// 每條都開著、沒有群組（MP4Box、mp4muxer）：排成同一組，只留第一條
    func testUngroupedTracks() {
        let s = state(moov([
            trak(handler: "vide", codec: "hvc1", enabled: true, group: 0),
            trak(handler: "soun", codec: "ec-3", enabled: true, group: 0),
            trak(handler: "soun", codec: "ac-3", enabled: true, group: 0, version: 1),
            trak(handler: "soun", codec: "mp4a", enabled: true, group: 0),
        ]))
        XCTAssertEqual(s.map(\.0), [true, true, false, false])
        XCTAssertEqual(s[0].1, 0)
        XCTAssertEqual(Set(s.dropFirst().map(\.1)).count, 1)
        XCTAssertNotEqual(s[1].1, 0)
    }

    /// 本來就排好的（ffmpeg）不動
    func testAlreadyGrouped() {
        let bytes = moov([
            trak(handler: "vide", codec: "avc1", enabled: true, group: 0),
            trak(handler: "soun", codec: "mp4a", enabled: false, group: 1),
            trak(handler: "soun", codec: "ac-3", enabled: true, group: 1),
            trak(handler: "sbtl", codec: "tx3g", enabled: true, group: 2),
        ])
        XCTAssertTrue(AudioAlternates.patches(inMoov: bytes).isEmpty)
    }

    /// 開著的是 DTS：換成能播的那條；群組號碼不跟字幕撞
    func testPrefersPlayable() {
        let s = state(moov([
            trak(handler: "soun", codec: "dtsc", enabled: true, group: 0),
            trak(handler: "soun", codec: "lpcm", enabled: true, group: 0),
            trak(handler: "sbtl", codec: "tx3g", enabled: true, group: 2),
        ]))
        XCTAssertEqual(s.map(\.0), [false, true, true])
        XCTAssertEqual(s.map(\.1), [3, 3, 2])
    }

    /// 同一組但兩條都開著：只關掉多的
    func testGroupedButAllEnabled() {
        let s = state(moov([
            trak(handler: "soun", codec: "mp4a", enabled: true, group: 1),
            trak(handler: "soun", codec: "mp4a", enabled: true, group: 1),
        ]))
        XCTAssertEqual(s.map(\.0), [true, false])
        XCTAssertEqual(s.map(\.1), [1, 1])
    }

    /// 只有一條音軌、或不是 moov：不動
    func testNothingToDo() {
        XCTAssertTrue(AudioAlternates.patches(inMoov: moov([
            trak(handler: "vide", codec: "avc1", enabled: true, group: 0),
            trak(handler: "soun", codec: "mp4a", enabled: true, group: 0),
        ])).isEmpty)
        XCTAssertTrue(AudioAlternates.patches(inMoov: [0, 0, 0, 8, 0x66, 0x72, 0x65, 0x65]).isEmpty)
        XCTAssertTrue(AudioAlternates.patches(inMoov: []).isEmpty)
    }
}
