// 把录下来的画图指令写成一页 PDF：线条、公式、文字都是矢量的。Mac 版用系统的 PDF 画布，不用这个
import AppKit
import Compression
import GeoKernel

@MainActor
final class PDFWriter {
    private struct Look {
        var m = CGAffineTransform.identity, fill = [0.0, 0, 0, 1], stroke = [0.0, 0, 0, 1]
        var width = 1.0, dash: [Double] = [], phase = 0.0, cap = 0, join = 0, alpha = 1.0
    }
    private let source: CGContext, size: CGSize
    private var now = Look(), saved: [Look] = []
    /// 路径：加进来时就换算到页面上的坐标，和画布一样
    private var path = "", at = CGPoint.zero, start = CGPoint.zero, open = false
    private var body = "", layers: [(body: String, look: Look, saved: [Look])] = []
    /// 写出去的对象；1 目录 2 页面树 3 页面 4 资源 5 内容
    private var objects: [[UInt8]] = Array(repeating: [], count: 5)
    private var alphas: [String: String] = [:], images: [(name: String, id: Int)] = [], shown: [Int: String] = [:]

    init(_ c: CGContext, size: CGSize) { source = c; self.size = size }

    func data() -> Data {
        play(source.ops)
        while !layers.isEmpty { endLayer() }
        func text(_ s: String) -> [UInt8] { Array(s.utf8) }
        objects[0] = text("<</Type/Catalog/Pages 2 0 R>>")
        objects[1] = text("<</Type/Pages/Kids[3 0 R]/Count 1>>")
        objects[2] = text("<</Type/Page/Parent 2 0 R/MediaBox[0 0 \(f(size.width)) \(f(size.height))]/Resources 4 0 R/Contents 5 0 R/Group<</S/Transparency/CS/DeviceRGB>>>>")
        objects[3] = text("<</ExtGState<<\(alphas.sorted { $0.value < $1.value }.map { "/\($0.value)<<\($0.key)>>" }.joined())>>/XObject<<\(images.map { "/\($0.name) \($0.id) 0 R" }.joined())>>>>")
        objects[4] = stream("", text(body))
        var out = text("%PDF-1.4\n%") + [0xE2, 0xE3, 0xCF, 0xD3, 0x0A], places: [Int] = []
        for (i, o) in objects.enumerated() { places.append(out.count); out += text("\(i + 1) 0 obj\n") + o + text("\nendobj\n") }
        let table = out.count
        out += text("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + places.map { String(repeating: "0", count: 10 - "\($0)".count) + "\($0) 00000 n \n" }.joined())
        out += text("trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(table)\n%%EOF\n")
        return Data(out)
    }

    private func stream(_ dict: String, _ b: [UInt8]) -> [UInt8] {
        let z = Zlib.compress(b)
        return Array("<<\(dict)/Filter/FlateDecode/Length \(z.count)>>\nstream\n".utf8) + z + Array("\nendstream".utf8)
    }
    private func add(_ o: [UInt8]) -> Int { objects.append(o); return objects.count }

    // MARK: 数

    /// 小数点后 4 位；PDF 不认 1e-5 这种写法
    private func f(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let n = (min(1e7, max(-1e7, v)) * 10000).rounded()
        if n == 0 { return "0" }
        let a = Int(abs(n)), whole = a / 10000, part = a % 10000
        var s = (n < 0 ? "-" : "") + (whole == 0 && part != 0 ? "" : "\(whole)")
        if part != 0 {
            var p = "\(part)"
            p = String(repeating: "0", count: 4 - p.count) + p
            while p.hasSuffix("0") { p.removeLast() }
            s += "." + p
        }
        return s
    }
    private func p(_ q: CGPoint) -> String { f(q.x) + " " + f(q.y) }

    // MARK: 路径

    private func move(_ q: CGPoint) { let q = q.applying(now.m); path += p(q) + " m "; at = q; start = q; open = true }
    private func line(_ q: CGPoint) { guard open else { move(q); return }; at = q.applying(now.m); path += p(at) + " l " }
    private func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
        if !open { move(a) }
        let e = c.applying(now.m)
        path += p(a.applying(now.m)) + " " + p(b.applying(now.m)) + " " + p(e) + " c "; at = e
    }
    private func quad(_ c: CGPoint, _ e: CGPoint) {
        if !open { move(c) }
        let c = c.applying(now.m), e = e.applying(now.m)
        func third(_ a: CGPoint) -> CGPoint { CGPoint(x: a.x + (c.x - a.x) * 2 / 3, y: a.y + (c.y - a.y) * 2 / 3) }
        path += p(third(at)) + " " + p(third(e)) + " " + p(e) + " c "; at = e
    }
    private func close() { if open { path += "h "; at = start } }
    private func add(_ ops: [Double]) {
        let one = CGMutablePath(raw: ops)
        for (i, s) in SVGSurface.segments(of: one).enumerated() {
            switch s {
            // 圆弧接在前面的笔画后面：先连一条线过去
            case .move(let a): if i == 0, ops[0] == 5 || ops[0] == 26, open { line(a) } else { move(a) }
            case .line(let a): line(a)
            case .quad(let c, let a): quad(c, a)
            case .curve(let a, let b, let c): curve(a, b, c)
            case .close: close()
            }
        }
    }
    private func clear() { path = ""; open = false }

    // MARK: 颜色、线

    private func alpha(_ v: Double) -> String {
        let a = f(min(1, max(0, v * now.alpha))), key = "/ca \(a)/CA \(a)"
        if let n = alphas[key] { return "/\(n) gs " }
        let n = "G" + String(repeating: "0", count: max(0, 4 - "\(alphas.count)".count)) + "\(alphas.count)"
        alphas[key] = n
        return "/\(n) gs "
    }
    private func fill(_ rule: String, _ c: [Double]? = nil) {
        let c = c ?? now.fill
        if !path.isEmpty { body += alpha(c[3]) + "\(f(c[0])) \(f(c[1])) \(f(c[2])) rg " + path + rule + "\n" }
    }
    private func stroke(_ c: [Double]? = nil) {
        guard !path.isEmpty else { return }
        let c = c ?? now.stroke, m = now.m
        let xx = m.a * m.a + m.b * m.b, yy = m.c * m.c + m.d * m.d, xy = m.a * m.c + m.b * m.d, det = abs(m.a * m.d - m.b * m.c)
        guard det > 1e-18 else { return }
        let even = abs(xx - yy) < 1e-6 * (xx + yy) && abs(xy) < 1e-6 * (xx + yy), k = even ? det.squareRoot() : 1
        var s = alpha(c[3]) + "\(f(c[0])) \(f(c[1])) \(f(c[2])) RG \(now.cap) J \(now.join) j 10 M "
        let dash = now.dash.contains { $0 > 0 } ? now.dash.map { max(0, $0) } : []
        let pen = "\(f(now.width * k)) w [\(dash.map { f($0 * k) }.joined(separator: " "))] \(f(now.phase * k)) d "
        // 横竖比例不一样：路径已经是页面坐标，只让笔跟着变形
        s += even ? pen + path + "S" : path + "q \(matrix(m)) cm " + pen + "S Q"
        body += s + "\n"
    }
    private func matrix(_ m: CGAffineTransform) -> String {
        // 公式缩放到千分之一，要多几位小数
        func g(_ v: Double) -> String { abs(v) >= 1 || v == 0 ? f(v) : (v < 0 ? "-" : "") + "." + { let d = "\(Int((abs(v) * 1e9).rounded()))"; return d.count > 9 ? "999999999" : String(repeating: "0", count: 9 - d.count) + d }() }
        return [g(m.a), g(m.b), g(m.c), g(m.d), f(m.tx), f(m.ty)].joined(separator: " ")
    }

    // MARK: 状态

    private func save() { saved.append(now); body += "q\n" }
    private func restore() { guard let l = saved.popLast() else { return }; now = l; body += "Q\n" }
    private func apply(_ m: CGAffineTransform) { now.m = m.concatenating(now.m) }
    private func clip(_ rule: String) { body += (path.isEmpty ? "0 0 0 0 re " : path) + rule + " n\n"; clear() }

    private func beginLayer() { layers.append((body, now, saved)); body = ""; now.alpha = 1; saved = [] }
    private func endLayer() {
        guard let l = layers.popLast() else { return }
        while !saved.isEmpty { restore() }
        let id = add(stream("/Type/XObject/Subtype/Form/BBox[0 0 \(f(size.width)) \(f(size.height))]/Resources 4 0 R/Group<</S/Transparency/CS/DeviceRGB>>", Array(body.utf8)))
        images.append(("L\(id)", id))
        (body, now, saved) = l
        body += "q " + alpha(1) + "/L\(id) Do Q\n"
    }

    // MARK: 图片

    /// 图片内容放进来，返回名字
    private func image(_ px: [UInt8], _ w: Int, _ h: Int) -> String {
        var rgb = [UInt8](), a = [UInt8]()
        rgb.reserveCapacity(w * h * 3); a.reserveCapacity(w * h)
        for i in 0..<w * h { rgb.append(px[i * 4]); rgb.append(px[i * 4 + 1]); rgb.append(px[i * 4 + 2]); a.append(px[i * 4 + 3]) }
        let head = "/Type/XObject/Subtype/Image/Width \(w)/Height \(h)/BitsPerComponent 8/Interpolate true"
        var mask = ""
        if a.contains(where: { $0 < 255 }) { mask = "/SMask \(add(stream(head + "/ColorSpace/DeviceGray", a))) 0 R" }
        let id = add(stream(head + "/ColorSpace/DeviceRGB" + mask, rgb))
        images.append(("I\(id)", id))
        return "I\(id)"
    }
    private func place(_ name: String, _ r: CGRect) {
        let m = CGAffineTransform(a: r.width, b: 0, c: 0, d: r.height, tx: r.minX, ty: r.minY).concatenating(now.m)
        body += "q \(alpha(1))\(matrix(m)) cm /\(name) Do Q\n"
    }

    // MARK: 文字、公式

    /// 基线左端在当前原点，y 向上
    private func text(_ s: String, size z: Double, style: Int, bold: Double = 0, _ c: [Double]) {
        guard !s.isEmpty, z > 0 else { return }
        if let ops = try? JSONDecoder().decode([Double].self, from: Data(takeBytes(withBytes(s) { hostOutline($0, $1, Int32(style)) }))) {
            let old = now
            apply(CGAffineTransform(scaleX: z / 1000, y: z / 1000))
            clear()
            var i = 0
            while i < ops.count {
                func q(_ k: Int) -> CGPoint { CGPoint(x: ops[i + 1 + 2 * k], y: ops[i + 2 + 2 * k]) }
                switch ops[i] {
                case 0: move(q(0)); i += 3
                case 1: line(q(0)); i += 3
                case 2: curve(q(0), q(1), q(2)); i += 7
                default: close(); i += 1
                }
            }
            fill("f", c); clear()
            now = old
            return
        }
        // 浏览器不给字的轮廓：画成够清楚的小图放进去
        let w = WebText.measure(s, z, style), k = min(12, 2000 / max(w.width, w.above + w.below, 1)), pad = z * 0.15
        let box = CGSize(width: w.width + 2 * pad, height: w.above + w.below + 2 * pad), ctx = CGContext()
        ctx.text(s, size: z, style: style, bold: bold, color: CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1), at: CGPoint(x: pad, y: pad + w.below))
        let pw = max(1, Int(box.width * k)), ph = max(1, Int(box.height * k)), old = now
        now.alpha *= c[3]
        place(image(ctx.pixels(pw, ph, sx: Double(pw) / box.width, sy: Double(ph) / box.height), pw, ph), CGRect(x: -pad, y: -pad - w.below, width: box.width, height: box.height))
        now = old
    }

    private var formulas: [Int: [LatexRenderer.Part]] = [:]
    private func math(_ id: Int, _ c: [Double], bold: Double) {
        let parts = formulas[id] ?? LatexRenderer.parts(id)
        formulas[id] = parts
        for part in parts {
            save()
            if let k = part.k {
                let old = now.m
                apply(LatexRenderer.affine(k.m))
                clear(); add([6, k.box[0], k.box[1], k.box[2], k.box[3]]); clip("W")
                now.m = old
            }
            apply(LatexRenderer.affine(part.m))
            let color = part.c.flatMap { CSSColor.parse($0) }.map { $0 + [c[3]] } ?? c
            // 字按 y 向上画：在 m 下再翻一次
            if let t = part.t { apply(CGAffineTransform(scaleX: 1, y: -1)); text(t, size: part.size ?? 884, style: 0, bold: bold, color) }
            else if let d = part.d {
                clear(); svg(d)
                now.dash = []; now.join = 1
                if let w = part.s, w > 0 { now.width = w + bold; stroke(color) }
                else { fill("f", color); if bold > 0 { now.width = bold; stroke(color) } }
                clear()
            }
            restore()
        }
    }

    /// SVG 的路径写法（MathJax 的字形）
    private func svg(_ d: String) {
        var numbers: [Double] = [], command: UInt8 = 0, x = 0.0, y = 0.0, cx = 0.0, cy = 0.0, last: UInt8 = 0
        let b = Array(d.utf8)
        func run() {
            let up = command & 0xDF, rel = command > 96, need = [77: 2, 76: 2, 72: 1, 86: 1, 81: 4, 84: 2, 67: 6, 83: 4, 90: 0][Int(up)] ?? -1
            if up == 90 { close(); return }
            guard need > 0 else { return }
            var i = 0
            while i + need <= numbers.count {
                let v = Array(numbers[i..<i + need]), ox = rel ? x : 0, oy = rel ? y : 0
                func q(_ k: Int) -> CGPoint { CGPoint(x: v[k] + ox, y: v[k + 1] + oy) }
                switch up {
                case 77: if i == 0 { move(q(0)) } else { line(q(0)) }; (x, y) = (q(0).x, q(0).y)
                case 76: line(q(0)); (x, y) = (q(0).x, q(0).y)
                case 72: x = v[0] + ox; line(CGPoint(x: x, y: y))
                case 86: y = v[0] + oy; line(CGPoint(x: x, y: y))
                case 81: quad(q(0), q(2)); (cx, cy, x, y) = (q(0).x, q(0).y, q(2).x, q(2).y)
                case 84:
                    let c = last == 81 || last == 84 ? CGPoint(x: 2 * x - cx, y: 2 * y - cy) : CGPoint(x: x, y: y)
                    quad(c, q(0)); (cx, cy, x, y) = (c.x, c.y, q(0).x, q(0).y)
                case 67: curve(q(0), q(2), q(4)); (cx, cy, x, y) = (q(2).x, q(2).y, q(4).x, q(4).y)
                default:
                    let c = last == 67 || last == 83 ? CGPoint(x: 2 * x - cx, y: 2 * y - cy) : CGPoint(x: x, y: y)
                    curve(c, q(0), q(2)); (cx, cy, x, y) = (q(0).x, q(0).y, q(2).x, q(2).y)
                }
                last = up; i += need
            }
        }
        var i = 0
        while i < b.count {
            let c = b[i]
            if c & 0xDF >= 65, c & 0xDF <= 90 { if command != 0 { run() }; command = c; numbers = []; i += 1; continue }
            guard c == 45 || c == 46 || c >= 48 && c <= 57 else { i += 1; continue }
            var j = i + 1, dot = c == 46
            while j < b.count, b[j] >= 48 && b[j] <= 57 || b[j] == 46 && !dot { if b[j] == 46 { dot = true }; j += 1 }
            numbers.append(Double(String(decoding: b[i..<j], as: UTF8.self)) ?? 0)
            i = j
        }
        if command != 0 { run() }
    }

    // MARK: 回放（和 web/site/host.js 的 paint 一一对应）

    private func play(_ o: [Double]) {
        var i = 0
        func q(_ k: Int) -> CGPoint { CGPoint(x: o[i + k], y: o[i + k + 1]) }
        while i < o.count {
            let op = Int(o[i])
            switch op {
            case 0: save(); i += 1
            case 1: restore(); i += 1
            case 2: move(q(1)); i += 3
            case 3: line(q(1)); i += 3
            case 4: close(); i += 1
            case 5, 6, 7, 26, 27, 29:
                let n = [5: 7, 6: 5, 7: 5, 26: 13, 27: 6, 29: 5][op]!
                if op == 29 { quad(q(1), q(3)) } else { add(Array(o[i..<i + n])) }
                i += n
            case 8: clear(); i += 1
            case 9: fill(o[i + 1] == 1 ? "f*" : "f"); if o[i + 1] != 2 { clear() }; i += 2
            case 10: stroke(); clear(); i += 1
            case 11: clip(o[i + 1] == 1 ? "W*" : "W"); i += 2
            case 12: now.fill = Array(o[i + 1...i + 4]); i += 5
            case 13: now.stroke = Array(o[i + 1...i + 4]); i += 5
            case 14: now.width = o[i + 1]; i += 2
            case 15: let n = Int(o[i + 2]); now.phase = o[i + 1]; now.dash = Array(o[(i + 3)..<(i + 3 + n)]); i += 3 + n
            case 16: now.cap = Int(o[i + 1]); i += 2
            case 17: now.join = Int(o[i + 1]); i += 2
            case 18: now.alpha = o[i + 1]; i += 2
            case 19: apply(CGAffineTransform(translationX: o[i + 1], y: o[i + 2])); i += 3
            case 20: apply(CGAffineTransform(scaleX: o[i + 1], y: o[i + 2])); i += 3
            case 21:
                save(); apply(CGAffineTransform(scaleX: o[i + 4] / 1000, y: o[i + 4] / 1000).concatenating(CGAffineTransform(translationX: o[i + 2], y: o[i + 3])))
                // 公式的路径 y 向下（和 host.js 的 scale(k, -k) 一样）
                apply(CGAffineTransform(scaleX: 1, y: -1))
                math(Int(o[i + 1]), Array(o[i + 5...i + 8]), bold: o[i + 9]); restore(); i += 10
            case 22:
                let old = now
                apply(CGAffineTransform(translationX: o[i + 2], y: o[i + 3]))
                text(source.strings[Int(o[i + 1])], size: o[i + 4], style: Int(o[i + 5]), bold: o[i + 10], Array(o[i + 6...i + 9])); now = old; i += 11
            case 23:
                let id = Int(o[i + 1])
                if let name = shown[id] ?? source.images[id].map({ m in
                    // 照片太大时缩到够印的大小
                    let k = min(1, 2400 / Double(max(m.width, m.height))), w = max(1, Int(Double(m.width) * k)), h = max(1, Int(Double(m.height) * k)), c = CGContext()
                    c.draw(m, in: CGRect(x: 0, y: 0, width: Double(w), height: Double(h)))
                    return image(c.pixels(w, h), w, h)
                }) { shown[id] = name; place(name, CGRect(x: o[i + 2], y: o[i + 3], width: o[i + 4], height: o[i + 5])) }
                i += 6
            case 24: beginLayer(); i += 1
            case 25: endLayer(); i += 1
            case 28: apply(CGAffineTransform(a: o[i + 1], b: o[i + 2], c: o[i + 3], d: o[i + 4], tx: o[i + 5], ty: o[i + 6])); i += 7
            default: return
            }
        }
    }
}

/// 公式里 \color 的颜色：#rgb、#rrggbb、rgb(…)、常用的名字。返回 0…1
enum CSSColor {
    static func parse(_ s: String) -> [Double]? {
        let s = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let v = named[s] { return [Double(v >> 16) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255] }
        if s.hasPrefix("#") {
            var h = String(s.dropFirst())
            if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
            guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
            return [Double(v >> 16) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255]
        }
        guard s.hasPrefix("rgb"), let a = s.firstIndex(of: "("), let b = s.lastIndex(of: ")"), a < b else { return nil }
        let v = s[s.index(after: a)..<b].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).prefix(3)
            .compactMap { t in t.hasSuffix("%") ? Double(t.dropLast()).map { $0 / 100 } : Double(t).map { $0 / 255 } }
        return v.count == 3 ? v.map { min(1, max(0, $0)) } : nil
    }
    private static let named: [String: Int] = ["black": 0, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF, "yellow": 0xFFFF00, "cyan": 0x00FFFF, "aqua": 0x00FFFF,
        "magenta": 0xFF00FF, "fuchsia": 0xFF00FF, "gray": 0x808080, "grey": 0x808080, "orange": 0xFFA500, "purple": 0x800080, "brown": 0xA52A2A, "pink": 0xFFC0CB, "lime": 0x00FF00,
        "navy": 0x000080, "teal": 0x008080, "olive": 0x808000, "maroon": 0x800000, "silver": 0xC0C0C0, "violet": 0xEE82EE, "darkgray": 0xA9A9A9, "lightgray": 0xD3D3D3, "darkgreen": 0x006400, "darkblue": 0x00008B, "darkred": 0x8B0000]
}
