// 解压 deflate（读 .docx 用），接口和系统的 Compression 一样
@_exported import Foundation

public struct compression_algorithm: Sendable { public init() {} }
public let COMPRESSION_ZLIB = compression_algorithm()

public func compression_decode_buffer(_ dst: UnsafeMutablePointer<UInt8>, _ dstSize: Int, _ src: UnsafePointer<UInt8>, _ srcSize: Int,
                                      _ scratch: UnsafeMutableRawPointer?, _ a: compression_algorithm) -> Int {
    var z = Inflate(src: src, n: srcSize, dst: dst, cap: dstSize)
    return z.run() ? z.out : 0
}

private struct Huffman {
    var count = [Int](repeating: 0, count: 16), symbol: [Int] = []
    init(_ lengths: [Int]) {
        for l in lengths { count[l] += 1 }
        count[0] = 0
        var offs = [Int](repeating: 0, count: 17)
        for i in 1..<16 { offs[i + 1] = offs[i] + count[i] }
        symbol = [Int](repeating: 0, count: lengths.count)
        for (s, l) in lengths.enumerated() where l > 0 { symbol[offs[l]] = s; offs[l] += 1 }
    }
}
private struct Inflate {
    let src: UnsafePointer<UInt8>, n: Int, dst: UnsafeMutablePointer<UInt8>, cap: Int
    var i = 0, out = 0, bit: UInt32 = 0, have = 0, bad = false
    init(src: UnsafePointer<UInt8>, n: Int, dst: UnsafeMutablePointer<UInt8>, cap: Int) { self.src = src; self.n = n; self.dst = dst; self.cap = cap }

    mutating func bits(_ k: Int) -> Int {
        while have < k {
            guard i < n else { bad = true; return 0 }
            bit |= UInt32(src[i]) << UInt32(have); i += 1; have += 8
        }
        let v = k == 0 ? 0 : Int(bit & ((1 << UInt32(k)) - 1))
        bit >>= UInt32(k); have -= k
        return v
    }
    mutating func decode(_ h: Huffman) -> Int {
        var code = 0, first = 0, index = 0
        for l in 1..<16 {
            code |= bits(1)
            if bad { return 0 }
            let c = h.count[l]
            if code - c < first { return h.symbol[index + code - first] }
            index += c; first = (first + c) << 1; code <<= 1
        }
        bad = true
        return 0
    }
    static let lenBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lenExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    mutating func codes(_ l: Huffman, _ d: Huffman) {
        while !bad {
            let s = decode(l)
            if bad || s == 256 { return }
            if s < 256 { guard out < cap else { bad = true; return }; dst[out] = UInt8(s); out += 1; continue }
            guard s - 257 < 29 else { bad = true; return }
            let len = Self.lenBase[s - 257] + bits(Self.lenExtra[s - 257]), ds = decode(d)
            guard !bad, ds < 30 else { bad = true; return }
            let dist = Self.distBase[ds] + bits(Self.distExtra[ds])
            guard !bad, dist <= out, out + len <= cap else { bad = true; return }
            for _ in 0..<len { dst[out] = dst[out - dist]; out += 1 }
        }
    }
    mutating func run() -> Bool {
        var last = 0
        repeat {
            last = bits(1)
            switch bits(2) {
            case 0:
                bit = 0; have = 0
                guard i + 4 <= n else { return false }
                let len = Int(src[i]) | Int(src[i + 1]) << 8
                i += 4
                guard i + len <= n, out + len <= cap else { return false }
                for _ in 0..<len { dst[out] = src[i]; out += 1; i += 1 }
            case 1:
                codes(Huffman([Int](repeating: 8, count: 144) + [Int](repeating: 9, count: 112) + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8)),
                      Huffman([Int](repeating: 5, count: 30)))
            case 2:
                let nl = bits(5) + 257, nd = bits(5) + 1, nc = bits(4) + 4
                var ls = [Int](repeating: 0, count: 19)
                for (k, o) in [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15].enumerated() where k < nc { ls[o] = bits(3) }
                let h = Huffman(ls)
                var all: [Int] = []
                while all.count < nl + nd, !bad {
                    let s = decode(h)
                    if s < 16 { all.append(s) }
                    else if s == 16 { guard let p = all.last else { return false }; all += [Int](repeating: p, count: 3 + bits(2)) }
                    else if s == 17 { all += [Int](repeating: 0, count: 3 + bits(3)) }
                    else { all += [Int](repeating: 0, count: 11 + bits(7)) }
                }
                guard !bad, all.count == nl + nd else { return false }
                codes(Huffman(Array(all[0..<nl])), Huffman(Array(all[nl...])))
            default: return false
            }
            if bad { return false }
        } while last == 0
        return true
    }
}
