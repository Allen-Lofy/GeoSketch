import Foundation

/// 动图。一帧一帧地加，只存和上一帧不同的那一块；每帧自己选颜色（线条图颜色少，基本不失真）。
/// 网页版的同一套算法在 web/site/gif.js
public struct GIFEncoder {
    public let width: Int, height: Int
    private let delay: Int
    private var out: [UInt8] = []
    private var last: [UInt8] = []
    /// 上一帧时长在 out 里的位置：画面没变时把它加长，不再存一帧
    private var delayAt = 0, held = 0

    /// delay：每帧多少个 1/100 秒
    public init(width: Int, height: Int, delay: Int) {
        self.width = width; self.height = height; self.delay = max(2, delay)
        out = Array("GIF89a".utf8)
        word(width); word(height)
        out += [0x70, 0, 0]                                             // 没有全局颜色表
        out += [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]   // 一直循环
    }

    private mutating func word(_ n: Int) { out.append(UInt8(n & 255)); out.append(UInt8(n >> 8 & 255)) }

    /// rgba：从上到下、每像素四字节，共 width × height × 4
    public mutating func add(_ rgba: [UInt8]) {
        precondition(rgba.count == width * height * 4)
        var x0 = 0, y0 = 0, x1 = width - 1, y1 = height - 1
        let first = last.isEmpty
        if !first {
            x0 = width; y0 = height; x1 = -1; y1 = -1
            rgba.withUnsafeBufferPointer { a in
                last.withUnsafeBufferPointer { b in
                    for y in 0..<height {
                        for x in 0..<width {
                            let i = (y * width + x) * 4
                            if a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] {
                                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                            }
                        }
                    }
                }
            }
            if x1 < 0 {
                if held + delay < 65535 { held += delay; out[delayAt] = UInt8(held & 255); out[delayAt + 1] = UInt8(held >> 8) }
                return
            }
        }
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        // 选颜色：按 5-6-5 位分格子，取用得最多的 255 种；255 号留给“和上一帧一样”
        var count = [Int32](repeating: 0, count: 65536), sum = [SIMD4<Int32>](repeating: .zero, count: 65536)
        func cell(_ i: Int) -> Int { Int(rgba[i] >> 3) << 11 | Int(rgba[i + 1] >> 2) << 5 | Int(rgba[i + 2] >> 3) }
        func same(_ i: Int) -> Bool { !first && rgba[i] == last[i] && rgba[i + 1] == last[i + 1] && rgba[i + 2] == last[i + 2] }
        for y in y0...y1 {
            for x in x0...x1 {
                let i = (y * width + x) * 4
                if same(i) { continue }
                let c = cell(i)
                count[c] += 1
                if count[c] < 4_000_000 { sum[c] &+= SIMD4(Int32(rgba[i]), Int32(rgba[i + 1]), Int32(rgba[i + 2]), 1) }
            }
        }
        let used = count.indices.filter { count[$0] > 0 }.sorted { (count[$0], $1) > (count[$1], $0) }.prefix(255)
        var table = [UInt8](repeating: 0, count: 768), colors: [SIMD4<Int32>] = [], index = [Int16](repeating: -1, count: 65536)
        for (k, c) in used.enumerated() {
            let m = sum[c] / SIMD4(repeating: max(1, sum[c].w))
            colors.append(m)
            index[c] = Int16(k)
            table[k * 3] = UInt8(m.x); table[k * 3 + 1] = UInt8(m.y); table[k * 3 + 2] = UInt8(m.z)
        }
        var pixels = [UInt8](repeating: 255, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = ((y + y0) * width + x + x0) * 4
                if same(i) { continue }
                let c = cell(i)
                if index[c] < 0 {
                    let p = SIMD4(Int32(rgba[i]), Int32(rgba[i + 1]), Int32(rgba[i + 2]), 1)
                    var best = Int32.max
                    for (k, q) in colors.enumerated() {
                        let d = p &- q, e = d.x * d.x + d.y * d.y + d.z * d.z
                        if e < best { best = e; index[c] = Int16(k) }
                    }
                }
                pixels[y * w + x] = UInt8(index[c])
            }
        }
        out += [0x21, 0xF9, 4, 0x05]                                    // 保留上一帧、255 号透明
        delayAt = out.count; held = delay
        word(delay)
        out += [255, 0, 0x2C]
        word(x0); word(y0); word(w); word(h)
        out.append(0x87)
        out += table
        compress(pixels)
        last = rgba
    }

    /// LZW，最小码长 8
    private mutating func compress(_ p: [UInt8]) {
        out.append(8)
        var block: [UInt8] = [], bits: UInt32 = 0, n = 0, size = 9, next = 258
        // 字典：（前缀 << 8 | 字节）→ 码，开放寻址
        var keys = [Int32](repeating: -1, count: 8192), codes = [UInt16](repeating: 0, count: 8192)
        func flushBlock(_ block: inout [UInt8], _ out: inout [UInt8]) { if !block.isEmpty { out.append(UInt8(block.count)); out += block; block.removeAll(keepingCapacity: true) } }
        func put(_ code: Int, _ out: inout [UInt8]) {
            bits |= UInt32(code) << UInt32(n); n += size
            while n >= 8 { block.append(UInt8(bits & 255)); bits >>= 8; n -= 8; if block.count == 255 { flushBlock(&block, &out) } }
        }
        put(256, &out)
        var prefix = Int(p[0])
        for b in p.dropFirst() {
            let key = Int32(prefix << 8 | Int(b))
            var slot = (Int(b) << 5 ^ prefix &* 31) & 8191
            while keys[slot] != -1 && keys[slot] != key { slot = (slot + 1) & 8191 }
            if keys[slot] == key { prefix = Int(codes[slot]); continue }
            put(prefix, &out)
            if next < 4096 {
                keys[slot] = key; codes[slot] = UInt16(next); next += 1
                if next > 1 << size && size < 12 { size += 1 }
            } else {
                put(256, &out)
                for i in keys.indices { keys[i] = -1 }
                size = 9; next = 258
            }
            prefix = Int(b)
        }
        put(prefix, &out)
        put(257, &out)
        if n > 0 { block.append(UInt8(bits & 255)) }
        flushBlock(&block, &out)
        out.append(0)
    }

    public func finish() -> [UInt8] { out + [0x3B] }
}
