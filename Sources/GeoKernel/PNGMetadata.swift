import Foundation

/// 在 PNG 里内嵌文本（iTXt 块）。GeoSketch 把图形数据放进去，这样的 PNG 拖回来还能继续编辑
public enum PNGMetadata {
    private static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    private static let table: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }
    static func crc(_ d: Data) -> UInt32 {
        ~d.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }
    private static func be(_ v: UInt32) -> Data { Data([UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }

    /// 各块：类型、内容、在文件里的范围。结构不对时返回 nil
    private static func chunks(_ png: Data) -> [(type: String, body: Data, range: Range<Int>)]? {
        let b = Data(png)   // 下标从 0 开始
        guard b.count > 20, b.prefix(8) == signature else { return nil }
        var out: [(String, Data, Range<Int>)] = []
        var i = 8
        while i + 12 <= b.count {
            guard b[i] < 64 else { return nil }   // 不会有 1 GB 的块；32 位平台上再大就溢出了
            let len = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard len <= b.count - i - 12, let type = String(data: b[(i + 4)..<(i + 8)], encoding: .isoLatin1) else { return nil }
            out.append((type, b.subdata(in: (i + 8)..<(i + 8 + len)), i..<(i + 12 + len)))
            i += 12 + len
            if type == "IEND" { return out }
        }
        return nil
    }

    public static func isPNG(_ d: Data) -> Bool { d.prefix(8) == signature }

    /// 写入（已有同名的先去掉）；不是 PNG 时原样返回
    public static func embed(_ text: String, keyword: String, in png: Data) -> Data {
        guard let cs = chunks(png) else { return png }
        let b = Data(png)
        var body = Data(keyword.utf8)
        body.append(contentsOf: [0, 0, 0, 0, 0])   // 关键字结束、不压缩、压缩方法、语言、翻译后的关键字
        body.append(Data(text.utf8))
        let tagged = Data("iTXt".utf8) + body
        let chunk = be(UInt32(body.count)) + tagged + be(crc(tagged))
        var out = signature
        for c in cs {
            if c.type == "iTXt", c.body.starts(with: Data(keyword.utf8) + [0]) { continue }
            if c.type == "IEND" { out.append(chunk) }
            out.append(b.subdata(in: c.range))
        }
        return out
    }

    public static func extract(keyword: String, from png: Data) -> String? {
        for c in chunks(png) ?? [] where c.type == "iTXt" {
            let key = Data(keyword.utf8) + [0]
            guard c.body.starts(with: key), c.body.count >= key.count + 4, c.body[key.count] == 0 else { continue }
            // 跳过压缩标志两字节，再跳过两个以 0 结尾的字符串
            var i = key.count + 2
            for _ in 0..<2 {
                while i < c.body.count, c.body[i] != 0 { i += 1 }
                i += 1
            }
            guard i <= c.body.count else { continue }
            return String(data: c.body.subdata(in: i..<c.body.count), encoding: .utf8)
        }
        return nil
    }
}
