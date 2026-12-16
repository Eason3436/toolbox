import Foundation
#if canImport(Compression)
import Compression
#endif

/// DEFLATE 解壓（OSM PBF 的 zlib 區塊、.osm.gz）。
/// Apple 平台用系統的 Compression；Linux（單元測試）用下面的純 Swift 版本。
public enum Inflate {
    /// zlib 包裝（2 位元組標頭＋deflate＋adler32）。`expectedSize` 已知時更快。
    public static func zlib(_ data: Data, expectedSize: Int? = nil) throws -> [UInt8] {
        guard data.count >= 2 else { throw FootprintError("壓縮資料太短。") }
        let cmf = data[data.startIndex], flg = data[data.startIndex + 1]
        guard cmf & 0x0F == 8, (UInt16(cmf) << 8 | UInt16(flg)) % 31 == 0, flg & 0x20 == 0 else {
            throw FootprintError("不是 zlib 資料。")
        }
        let body = data.dropFirst(2)
        #if canImport(Compression)
        if let expectedSize, expectedSize > 0, let out = systemRaw(body, size: expectedSize) { return out }
        #endif
        return try raw(body, expectedSize: expectedSize)
    }

    /// gzip（.gz 檔）。
    public static func gzip(_ data: Data) throws -> [UInt8] {
        let b = [UInt8](data)
        guard b.count >= 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else { throw FootprintError("不是 gzip 檔案。") }
        let flags = b[3]
        var p = 10
        if flags & 4 != 0 { guard p + 2 <= b.count else { throw FootprintError("gzip 標頭錯誤。") }; p += 2 + Int(b[p]) | Int(b[p + 1]) << 8 }
        if flags & 8 != 0 { while p < b.count && b[p] != 0 { p += 1 }; p += 1 }
        if flags & 16 != 0 { while p < b.count && b[p] != 0 { p += 1 }; p += 1 }
        if flags & 2 != 0 { p += 2 }
        guard p < b.count else { throw FootprintError("gzip 標頭錯誤。") }
        let isize = Int(b[b.count - 4]) | Int(b[b.count - 3]) << 8 | Int(b[b.count - 2]) << 16 | Int(b[b.count - 1]) << 24
        return try b.withUnsafeBufferPointer { try decode(UnsafeBufferPointer(rebasing: $0[p...]), capacity: max(isize, b.count * 4)) }
    }

    public static func raw(_ data: Data, expectedSize: Int? = nil) throws -> [UInt8] {
        let bytes = [UInt8](data)
        return try bytes.withUnsafeBufferPointer { try decode($0, capacity: expectedSize ?? max(1024, bytes.count * 4)) }
    }

    #if canImport(Compression)
    private static func systemRaw(_ body: Data, size: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: size)
        let written = body.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, size, src.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        return written == size ? out : nil
    }
    #endif

    // MARK: 純 Swift 實作（RFC 1951）

    private struct Huffman {
        var table: [UInt32] = []
        var bits = 0

        init(lengths: ArraySlice<UInt8>) throws {
            let maxLen = Int(lengths.max() ?? 0)
            bits = maxLen
            guard maxLen > 0 else { return }
            var count = [Int](repeating: 0, count: 16)
            for l in lengths { count[Int(l)] += 1 }
            count[0] = 0
            var next = [Int](repeating: 0, count: 16)
            var code = 0
            for len in 1...15 {
                code = (code + count[len - 1]) << 1
                next[len] = code
            }
            table = [UInt32](repeating: 0, count: 1 << maxLen)
            for (offset, l) in lengths.enumerated() where l > 0 {
                let len = Int(l)
                let c = next[len]; next[len] += 1
                guard c < (1 << len) else { throw FootprintError("壓縮資料損毀（霍夫曼碼）。") }
                var rev = 0
                for i in 0..<len where c & (1 << i) != 0 { rev |= 1 << (len - 1 - i) }
                var i = rev
                while i < (1 << maxLen) {
                    table[i] = UInt32(offset) << 4 | UInt32(len)
                    i += 1 << len
                }
            }
        }
    }

    private static let lengthBase: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra: [Int] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase: [Int] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra: [Int] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let order: [Int] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private static let fixed: (Huffman, Huffman) = {
        var lit = [UInt8](repeating: 8, count: 288)
        for i in 144..<256 { lit[i] = 9 }
        for i in 256..<280 { lit[i] = 7 }
        let dist = [UInt8](repeating: 5, count: 30)
        return (try! Huffman(lengths: lit[...]), try! Huffman(lengths: dist[...]))
    }()

    private static func decode(_ input: UnsafeBufferPointer<UInt8>, capacity: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: max(capacity, 64))
        var o = 0
        var pos = 0
        var bitbuf: UInt64 = 0
        var bitcnt = 0
        let n = input.count

        @inline(__always) func refill() {
            while bitcnt <= 56 && pos < n {
                bitbuf |= UInt64(input[pos]) << UInt64(bitcnt)
                bitcnt += 8
                pos += 1
            }
        }
        func bits(_ k: Int) throws -> Int {
            if bitcnt < k { refill(); guard bitcnt >= k else { throw FootprintError("壓縮資料不完整。") } }
            let v = Int(bitbuf & ((1 << UInt64(k)) - 1))
            bitbuf >>= UInt64(k); bitcnt -= k
            return v
        }
        @inline(__always) func symbol(_ h: Huffman) throws -> Int {
            if bitcnt < h.bits { refill() }
            let e = h.table[Int(bitbuf & ((1 << UInt64(h.bits)) - 1))]
            let len = Int(e & 15)
            guard len > 0, len <= bitcnt else { throw FootprintError("壓縮資料損毀。") }
            bitbuf >>= UInt64(len); bitcnt -= len
            return Int(e >> 4)
        }
        func ensure(_ extra: Int) {
            if o + extra > out.count {
                out.append(contentsOf: repeatElement(0, count: max(out.count, extra)))
            }
        }

        var last = false
        while !last {
            last = try bits(1) == 1
            let type = try bits(2)
            switch type {
            case 0:
                // 存放區塊：先對齊到位元組，把緩衝裡完整的位元組退回。
                let drop = bitcnt % 8
                bitbuf >>= UInt64(drop); bitcnt -= drop
                pos -= bitcnt / 8
                bitbuf = 0; bitcnt = 0
                guard pos + 4 <= n else { throw FootprintError("壓縮資料不完整。") }
                let len = Int(input[pos]) | Int(input[pos + 1]) << 8
                let nlen = Int(input[pos + 2]) | Int(input[pos + 3]) << 8
                guard len == (~nlen & 0xFFFF) else { throw FootprintError("壓縮資料損毀（存放區塊）。") }
                pos += 4
                guard pos + len <= n else { throw FootprintError("壓縮資料不完整。") }
                ensure(len)
                for i in 0..<len { out[o + i] = input[pos + i] }
                o += len; pos += len
            case 1, 2:
                let lit: Huffman, dist: Huffman
                if type == 1 {
                    (lit, dist) = fixed
                } else {
                    let hlit = try bits(5) + 257, hdist = try bits(5) + 1, hclen = try bits(4) + 4
                    var cl = [UInt8](repeating: 0, count: 19)
                    for i in 0..<hclen { cl[order[i]] = UInt8(try bits(3)) }
                    let clh = try Huffman(lengths: cl[...])
                    var lengths = [UInt8](repeating: 0, count: hlit + hdist)
                    var i = 0
                    while i < hlit + hdist {
                        let s = try symbol(clh)
                        if s < 16 { lengths[i] = UInt8(s); i += 1; continue }
                        var repeatCount = 0, value: UInt8 = 0
                        if s == 16 {
                            guard i > 0 else { throw FootprintError("壓縮資料損毀。") }
                            value = lengths[i - 1]; repeatCount = 3 + (try bits(2))
                        } else if s == 17 { repeatCount = 3 + (try bits(3)) } else { repeatCount = 11 + (try bits(7)) }
                        guard i + repeatCount <= hlit + hdist else { throw FootprintError("壓縮資料損毀。") }
                        for _ in 0..<repeatCount { lengths[i] = value; i += 1 }
                    }
                    lit = try Huffman(lengths: lengths[0..<hlit])
                    dist = try Huffman(lengths: lengths[hlit...])
                }
                while true {
                    let s = try symbol(lit)
                    if s < 256 {
                        if o >= out.count { ensure(1) }
                        out[o] = UInt8(s); o += 1
                    } else if s == 256 {
                        break
                    } else {
                        let li = s - 257
                        guard li < 29 else { throw FootprintError("壓縮資料損毀。") }
                        let length = lengthBase[li] + (try bits(lengthExtra[li]))
                        guard dist.bits > 0 else { throw FootprintError("壓縮資料損毀。") }
                        let di = try symbol(dist)
                        guard di < 30 else { throw FootprintError("壓縮資料損毀。") }
                        let d = distBase[di] + (try bits(distExtra[di]))
                        guard d <= o else { throw FootprintError("壓縮資料損毀（距離）。") }
                        ensure(length)
                        out.withUnsafeMutableBufferPointer { p in
                            var src = o - d
                            for k in 0..<length { p[o + k] = p[src]; src += 1 }
                        }
                        o += length
                    }
                }
            default:
                throw FootprintError("壓縮資料損毀（區塊類型）。")
            }
        }
        out.removeSubrange(o...)
        return out
    }
}
