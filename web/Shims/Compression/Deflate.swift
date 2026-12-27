// 压缩成 zlib 格式（写 PDF 用）：LZ77 加固定的哈夫曼表。线条图够用，比不压小四五倍

public enum Zlib {
    public static func compress(_ s: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x9C], bits: UInt64 = 0, held: UInt64 = 0
        out.reserveCapacity(s.count / 3 + 64)
        func put(_ v: Int, _ n: Int) {
            bits |= UInt64(v) << held; held += UInt64(n)
            while held >= 8 { out.append(UInt8(truncatingIfNeeded: bits)); bits >>= 8; held -= 8 }
        }
        /// 哈夫曼码从高位写起
        func code(_ v: Int, _ n: Int) { var r = 0; for i in 0..<n where v >> i & 1 == 1 { r |= 1 << (n - 1 - i) }; put(r, n) }
        func symbol(_ v: Int) {
            switch v {
            case ..<144: code(0x30 + v, 8)
            case ..<256: code(0x190 + v - 144, 9)
            case ..<280: code(v - 256, 7)
            default: code(0xC0 + v - 280, 8)
            }
        }
        put(1, 1); put(1, 2)
        let n = s.count
        var head = [Int32](repeating: -1, count: 1 << 15), before = [Int32](repeating: -1, count: 1 << 15)
        s.withUnsafeBufferPointer { s in
            func hash(_ i: Int) -> Int { (Int(s[i]) << 10 ^ Int(s[i + 1]) << 5 ^ Int(s[i + 2])) & 0x7FFF }
            func note(_ i: Int) { guard i + 2 < n else { return }; let h = hash(i); before[i & 0x7FFF] = head[h]; head[h] = Int32(i) }
            var i = 0
            while i < n {
                var best = 0, away = 0
                if i + 2 < n {
                    var at = Int(head[hash(i)]), tries = 32
                    let most = min(258, n - i)
                    while at >= 0, i - at <= 32768, tries > 0 {
                        var l = 0
                        while l < most, s[at + l] == s[i + l] { l += 1 }
                        if l > best { best = l; away = i - at; if l == most { break } }
                        let next = Int(before[at & 0x7FFF])
                        if next >= at { break }     // 这一格已经换成更新的了
                        at = next; tries -= 1
                    }
                }
                guard best >= 3 else { symbol(Int(s[i])); note(i); i += 1; continue }
                var k = lengths.count - 1
                while lengths[k].base > best { k -= 1 }
                symbol(257 + k); put(best - lengths[k].base, lengths[k].extra)
                var d = distances.count - 1
                while distances[d].base > away { d -= 1 }
                code(d, 5); put(away - distances[d].base, distances[d].extra)
                for j in 0..<best { note(i + j) }
                i += best
            }
        }
        symbol(256)
        if held > 0 { put(0, 8 - Int(held)) }
        var a: UInt32 = 1, b: UInt32 = 0
        for (i, v) in s.enumerated() { a += UInt32(v); b += a; if i % 3000 == 2999 { a %= 65521; b %= 65521 } }
        a %= 65521; b %= 65521
        return out + [UInt8(b >> 8), UInt8(b & 255), UInt8(a >> 8), UInt8(a & 255)]
    }

    private static let lengths: [(base: Int, extra: Int)] = {
        var v: [(Int, Int)] = [], b = 3
        for k in 0..<28 { let e = k < 8 ? 0 : k / 4 - 1; v.append((b, e)); b += 1 << e }
        return v + [(258, 0)]
    }()
    private static let distances: [(base: Int, extra: Int)] = {
        var v: [(Int, Int)] = [], b = 1
        for k in 0..<30 { let e = k < 4 ? 0 : k / 2 - 1; v.append((b, e)); b += 1 << e }
        return v
    }()
}
