import SwiftUI
import GeoKernel

/// 插件工具的图标：作者给的 SVG 路径，或者按工具作出来的图形画一个小样
struct PluginIcon {
    private var strokes: [[Vec2]] = []     // 0…1 的格子里，y 向下
    private var dots: [(at: Vec2, known: Bool)] = []
    private var path: [SVGPath.Step] = []
    private var isEmpty: Bool { strokes.isEmpty && dots.isEmpty && path.isEmpty }

    init() {}
    init(_ t: Plugin.Tool) {
        if let i = t.icon, let p = SVGPath.parse(i), !p.isEmpty { path = p; return }
        guard let (all, known) = try? t.objects() else { return }
        let g = Solver.evaluate(Sketch(objects: all)), shown = all.filter { !$0.hidden }, inputs = Set(known.map(\.id))
        // 取景：有大小的图形。直线、射线只穿过去
        var pts: [Vec2] = []
        for o in shown {
            switch g[o.id] {
            case .point(let p)?: pts.append(p)
            case .line(let l)?: pts += [l.p, l.q]
            case .circle(let c, let r)?: pts += [c - Vec2(r, r), c + Vec2(r, r)]
            case .polygon(let p)?: pts += p
            case .arc(let a)?: pts += (0...8).map { a.point(at: a.start + a.sweep * Double($0) / 8) }
            default: break
            }
        }
        guard let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(), let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max(), x0.isFinite, x1.isFinite, y0.isFinite, y1.isFinite else { return }
        let size = max(x1 - x0, y1 - y0, 1e-6), mid = Vec2((x0 + x1) / 2, (y0 + y1) / 2)
        func at(_ p: Vec2) -> Vec2 { Vec2(0.5 + (p.x - mid.x) / size * 0.84, 0.5 - (p.y - mid.y) / size * 0.84) }
        let lo = mid - Vec2(size, size) * 0.58, hi = mid + Vec2(size, size) * 0.58
        for o in shown {
            switch g[o.id] {
            case .point(let p)? where o.style.showDot: dots.append((at(p), inputs.contains(o.id)))
            case .line(let l)?: if let s = Self.clip(l, lo, hi) { strokes.append([at(s.0), at(s.1)]) }
            case .circle(let c, let r)?: strokes.append((0...40).map { let a = Double($0) * .pi / 20; return at(c + Vec2(cos(a), sin(a)) * r) })
            case .polygon(let p)?: strokes.append((p + p.prefix(1)).map(at))
            case .arc(let a)?: strokes.append((0...24).map { at(a.point(at: a.start + a.sweep * Double($0) / 24)) })
            case .conic(let k)?: strokes += k.samples(in: lo, hi, count: 60).map { $0.filter { $0.x >= lo.x && $0.x <= hi.x && $0.y >= lo.y && $0.y <= hi.y }.map(at) }.filter { $0.count > 1 }
            default: break
            }
        }
        if strokes.count > 14 { strokes = Array(strokes.prefix(14)) }   // 太多就糊了
        if dots.count > 8 { dots = dots.filter(\.known) }
    }

    private static func clip(_ l: LineGeom, _ lo: Vec2, _ hi: Vec2) -> (Vec2, Vec2)? {
        var a = l.kind == .line ? -1e6 : 0.0, b = l.kind == .segment || l.kind == .vector ? 1.0 : 1e6
        let d = l.direction
        for (p, v, m, n) in [(l.p.x, d.x, lo.x, hi.x), (l.p.y, d.y, lo.y, hi.y)] {
            if abs(v) < 1e-12 { if p < m || p > n { return nil }; continue }
            let s = (m - p) / v, t = (n - p) / v
            a = max(a, min(s, t)); b = min(b, max(s, t))
        }
        return a < b ? (l.point(at: a), l.point(at: b)) : nil
    }

    func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        if isEmpty { Tool.custom.drawIcon(&ctx, size); return }
        func P(_ v: Vec2) -> CGPoint { CGPoint(x: v.x * size.width, y: v.y * size.height) }
        let style = StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
        if !path.isEmpty {
            var p = Path()
            for s in path {
                switch s {
                case .move(let a): p.move(to: P(a))
                case .line(let a): p.addLine(to: P(a))
                case .cubic(let a, let b, let c): p.addCurve(to: P(c), control1: P(a), control2: P(b))
                case .close: p.closeSubpath()
                }
            }
            ctx.stroke(p, with: .foreground, style: style)
            return
        }
        for s in strokes {
            var p = Path()
            p.move(to: P(s[0]))
            for v in s.dropFirst() { p.addLine(to: P(v)) }
            ctx.stroke(p, with: .foreground, style: style)
        }
        for d in dots {
            let r: CGFloat = d.known ? 2.5 : 1.7, c = P(d.at)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .foreground)
        }
    }
}

/// 24×24 格子里的 SVG 路径，换算成 0…1
enum SVGPath {
    enum Step: Equatable { case move(Vec2), line(Vec2), cubic(Vec2, Vec2, Vec2), close }

    static func parse(_ text: String) -> [Step]? {
        guard text.count <= 8000 else { return nil }
        var tokens: [(cmd: Character?, num: Double)] = [], num = ""
        func flush() -> Bool {
            if num.isEmpty { return true }
            guard let v = Double(num), v.isFinite, abs(v) < 1000 else { return false }
            tokens.append((nil, v)); num = ""
            return true
        }
        for ch in text {
            switch ch {
            case "0"..."9": num.append(ch)
            case ".": if num.contains("."), !flush() { return nil }; num.append(ch)
            case "-", "+": if !flush() { return nil }; num.append(ch)
            case " ", ",", "\n", "\t", "\r": if !flush() { return nil }
            default:
                guard "MmLlHhVvCcSsQqTtZz".contains(ch), flush() else { return nil }
                tokens.append((ch, 0))
            }
        }
        guard flush() else { return nil }
        var out: [Step] = [], i = 0, cmd: Character = " ", at = Vec2.zero, start = Vec2.zero, control: Vec2?, last: Character = " "
        func s(_ v: Vec2) -> Vec2 { Vec2(v.x / 24, v.y / 24) }
        func next() -> Double? { guard i < tokens.count, tokens[i].cmd == nil else { return nil }; i += 1; return tokens[i - 1].num }
        while i < tokens.count {
            if let c = tokens[i].cmd { cmd = c; i += 1 } else if cmd == "M" { cmd = "L" } else if cmd == "m" { cmd = "l" }
            let rel = cmd.isLowercase, up = Character(cmd.uppercased()), base = rel ? at : .zero
            func point() -> Vec2? { guard let x = next(), let y = next() else { return nil }; return base + Vec2(x, y) }
            if out.isEmpty, up != "M" { return nil }
            var after: Vec2?
            switch up {
            case "M": guard let p = point() else { return nil }; at = p; start = p; out.append(.move(s(p)))
            case "L": guard let p = point() else { return nil }; at = p; out.append(.line(s(p)))
            case "H": guard let x = next() else { return nil }; at.x = base.x + x; out.append(.line(s(at)))
            case "V": guard let y = next() else { return nil }; at.y = base.y + y; out.append(.line(s(at)))
            case "C", "S":
                let mirror = "CS".contains(last) ? control.map { at * 2 - $0 } ?? at : at
                guard let a = up == "C" ? point() : mirror, let b = point(), let c = point() else { return nil }
                out.append(.cubic(s(a), s(b), s(c))); after = b; at = c
            case "Q", "T":
                let mirror = "QT".contains(last) ? control.map { at * 2 - $0 } ?? at : at
                guard let q = up == "Q" ? point() : mirror, let c = point() else { return nil }
                out.append(.cubic(s(at + (q - at) * (2.0 / 3)), s(c + (q - c) * (2.0 / 3)), s(c))); after = q; at = c
            case "Z":
                out.append(.close); at = start
                if i < tokens.count, tokens[i].cmd == nil { return nil }
            default: return nil
            }
            control = after; last = up
        }
        return out
    }
}
