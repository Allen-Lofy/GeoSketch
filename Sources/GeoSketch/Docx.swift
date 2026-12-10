import Foundation
import Compression

/// 从 .docx（zip）里取出图片。Word 在文件里保留插入时的原图，所以能找回 GeoSketch 内嵌在 PNG 里的图形。
/// Office 软件复制图片时放在剪贴板上的 GVML 数据也是同样结构的 zip
enum Docx {
    struct Invalid: LocalizedError { var errorDescription: String? { "这不是有效的 .docx 文件" } }

    static func images(_ data: Data) throws -> [Data] {
        try entries(data).filter { $0.name.contains("/media/") && !$0.name.hasSuffix("/") }.compactMap { try? content(of: $0, in: data) }
    }

    /// zip 里所有的文件（GeoGebra 的 .ggb 也是 zip）
    static func files(_ data: Data) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for e in try entries(data) where !e.name.hasSuffix("/") {
            if let d = try? content(of: e, in: data) { out[e.name] = d }
        }
        return out
    }

    private struct Entry { var name: String, method: Int, packed: Int, size: Int, offset: Int }

    private static func u16(_ d: Data, _ i: Int) throws -> Int {
        guard i >= 0, i + 2 <= d.count else { throw Invalid() }
        return Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8
    }
    private static func u32(_ d: Data, _ i: Int) throws -> Int { try u16(d, i) | u16(d, i + 2) << 16 }

    private static func entries(_ d: Data) throws -> [Entry] {
        // 目录结尾记录在文件末尾
        var e = d.count - 22
        while e >= 0, try u32(d, e) != 0x0605_4B50 {
            e -= 1
            if e < d.count - 66_000 { throw Invalid() }
        }
        guard e >= 0 else { throw Invalid() }
        var p = try u32(d, e + 16), out: [Entry] = []
        for _ in 0..<(try u16(d, e + 10)) {
            guard try u32(d, p) == 0x0201_4B50 else { throw Invalid() }
            let n = try u16(d, p + 28), extra = try u16(d, p + 30), comment = try u16(d, p + 32)
            guard p + 46 + n <= d.count else { throw Invalid() }
            let name = String(decoding: d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + n)), as: UTF8.self)
            out.append(Entry(name: name, method: try u16(d, p + 10), packed: try u32(d, p + 20), size: try u32(d, p + 24), offset: try u32(d, p + 42)))
            p += 46 + n + extra + comment
        }
        return out
    }

    private static func content(of e: Entry, in d: Data) throws -> Data {
        guard try u32(d, e.offset) == 0x0403_4B50 else { throw Invalid() }
        let start = e.offset + 30 + (try u16(d, e.offset + 26)) + (try u16(d, e.offset + 28))
        guard start + e.packed <= d.count, e.size < 200_000_000 else { throw Invalid() }
        let body = d.subdata(in: (d.startIndex + start)..<(d.startIndex + start + e.packed))
        if e.method == 0 { return body }
        guard e.method == 8, e.size > 0 else { throw Invalid() }
        var out = Data(count: e.size)
        let n = out.withUnsafeMutableBytes { o in
            body.withUnsafeBytes { b in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                          b.bindMemory(to: UInt8.self).baseAddress!, body.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == e.size else { throw Invalid() }
        return out
    }
}
