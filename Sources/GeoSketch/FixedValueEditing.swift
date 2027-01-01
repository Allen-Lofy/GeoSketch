import Foundation
import GeoKernel

/// 设为定值：给已有的线段设长度、给已有的角设角度；取消定值（规则见 GeoKernel 的 FixedValue）
@MainActor
extension EditorModel {
    /// 数值输入框用的：标题、默认值（现在的长度 / 角度）、说明；不是这两种时为 nil
    func fixedValuePrompt(_ vp: ValuePrompt) -> (title: String, value: String, note: String)? {
        let g = geometry
        func n(_ id: UUID) -> String { sketch[id]?.name ?? "" }
        func p(_ id: UUID) -> Vec2? { g[id]?.asPoint }
        func free(_ id: UUID) -> Bool { if case .freePoint = sketch[id]?.definition { return true }; return false }
        let tail = "其他对象的关系都保持。可以写表达式或滑块的名字（例如 2a），拖动滑块会跟着变。"
        switch vp {
        case .setLength(let a, let b):
            let d = p(a).flatMap { pa in p(b).map { pa.distance(to: $0) } } ?? 1
            guard let x = FixedValue.pointForLength(sketch, a, b) else { return nil }
            let o = x == a ? b : a
            let how = free(x) ? "以后 \(n(x)) 只能绕 \(n(o)) 转" : "\(n(x)) 仍在原来的线上，位置由这个长度确定"
            return ("线段 \(n(a))\(n(b)) 的长度", Self.short(d), "改动的是 \(n(x))：\(how)。" + tail)
        case .setAngle(let a, let v, let c):
            guard let x = FixedValue.pointForAngle(sketch, a, vertex: v, c), let pa = p(a), let pv = p(v), let pc = p(c) else { return nil }
            let u = pa - pv, w = pc - pv
            let deg = atan2(abs(u.cross(w)), u.dot(w)) * 180 / .pi
            let how = free(x) ? "以后 \(n(x)) 只能沿射线 \(n(v))\(n(x)) 移动" : "\(n(x)) 仍在原来的线上，位置由这个角度确定"
            return ("∠\(n(a))\(n(v))\(n(c)) 的角度（°）", Self.short(deg), "改动的是 \(n(x))：\(how)。" + tail)
        default:
            return nil
        }
    }

    private static func short(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// 输入框点“确定”
    func commitFixedValue(_ vp: ValuePrompt, value: String) {
        func n(_ id: UUID) -> String { sketch[id]?.name ?? "" }
        var s = sketch
        do {
            switch vp {
            case .setLength(let a, let b):
                let r = try FixedValue.setLength(&s, a, b, value: value)
                // 从线段菜单设定多边形的边长，也要在图上标出这一条。
                for o in s.objects {
                    guard case .polygon(let ids) = o.definition, let i = ids.indices.first(where: {
                        Set([ids[$0], ids[($0+1) % ids.count]]) == Set([a,b])
                    }) else { continue }
                    var meta = o.polygonInfo ?? PolygonInfo()
                    if !meta.visible(i) { meta.marked.append(i) }
                    s[o.id]?.polygonInfo = meta
                    break
                }
                perform("设长度") { $0 = s }
                selection = [r.moved]
                status.message = "\(n(a))\(n(b)) 的长度设为 \(value)；改动的是 \(n(r.moved))"
            case .setAngle(let a, let v, let c):
                let r = try FixedValue.setAngle(&s, a, vertex: v, c, value: value)
                var mark: UUID?
                if let f = r.angleFrom, let t = r.angleTo {
                    // 已有这个角的角标记就用它（方向不对就翻过来），没有就加一个
                    for i in s.objects.indices {
                        guard case .angleMark(let x, let y, let z, let rad) = s.objects[i].definition, y == v, Set([x, z]) == Set([f, t]) else { continue }
                        if x != f { s.objects[i].definition = .angleMark(a: f, vertex: v, c: t, radius: rad) }
                        mark = s.objects[i].id
                        break
                    }
                    if mark == nil { mark = s.add(.angleMark(a: f, vertex: v, c: t, radius: 20), label: LabelSpec(visible: false, offset: .zero, fontSize: 14)) }
                }
                perform("设角度") { $0 = s }
                if let mark { setAngleValueShown(mark, true) }
                selection = [r.moved]
                status.message = "∠\(n(a))\(n(v))\(n(c)) 设为 \(value)°；改动的是 \(n(r.moved))"
            default:
                return
            }
        } catch {
            status.message = "\(error)"
        }
    }

    /// 取消定值：点回到原来的状态（原来在线上的仍在线上，否则是自由点），位置不变
    func unfixPoint(_ x: UUID) {
        for o in sketch.objects where o.polygonInfo != nil {
            if let poly = PolygonEdit(sketch, o.id, geometry), let i = poly.ids.firstIndex(of: x),
               let lock = poly.info.locks.last(where: { $0.moved == i }) {
                togglePolygonLock(poly, lock.key)
                return
            }
        }
        var s = sketch
        FixedValue.unfix(&s, x)
        perform("取消定值") { $0 = s }
        status.message = "\(sketch[x]?.name ?? "") 不再受长度 / 角度限制"
    }

    // MARK: 右键菜单

    /// 选中线段：设长度；选中角标记：设角度；选中多边形：每个角、每条边；选中顶点：这个点上的角；定过值的点：取消定值
    func fixedValueMenu() -> [MenuEntry] {
        let objs = selectedObjects
        guard objs.count == 1, let o = objs.first, !o.locked else { return [] }
        func n(_ id: UUID) -> String { sketch[id]?.name ?? "" }
        func isPoint(_ id: UUID) -> Bool { sketch[id]?.kind == .point }
        func angleItem(_ a: UUID, _ v: UUID, _ c: UUID, title: String? = nil) -> MenuEntry {
            .item(title ?? "∠\(n(a))\(n(v))\(n(c))…") { [weak self] in self?.askFixed(.setAngle(a: a, vertex: v, c: c)) }
        }
        func lengthItem(_ a: UUID, _ b: UUID, title: String? = nil) -> MenuEntry {
            .item(title ?? "\(n(a))\(n(b))…") { [weak self] in self?.askFixed(.setLength(a: a, b: b)) }
        }
        var m: [MenuEntry] = []
        switch o.definition {
        case .lineThrough(let a, let b, .segment) where isPoint(a) && isPoint(b):
            m.append(lengthItem(a, b, title: "设长度…"))
        case .angleMark(let a, let v, let c, _):
            m.append(angleItem(a, v, c, title: "设角度…"))
        case .polygon(let pts) where pts.count >= 3 && pts.allSatisfy(isPoint):
            let k = pts.count
            m.append(.submenu("设角度", (0..<k).map { i in angleItem(pts[(i + k - 1) % k], pts[i], pts[(i + 1) % k]) }))
            m.append(.submenu("设边长", (0..<k).map { i in lengthItem(pts[i], pts[(i + 1) % k]) }))
        default:
            guard o.kind == .point else { break }
            let pairs = vertexAngles(o.id)
            if pairs.count == 1 {
                m.append(angleItem(pairs[0].0, o.id, pairs[0].1, title: "设 ∠\(n(pairs[0].0))\(n(o.id))\(n(pairs[0].1)) 的角度…"))
            } else if !pairs.isEmpty {
                m.append(.submenu("设角度", pairs.map { angleItem($0.0, o.id, $0.1) }))
            }
            if FixedValue.isFixed(sketch, o.id) {
                m.append(.item("取消定值") { [weak self] in self?.unfixPoint(o.id) })
            }
        }
        return m
    }

    /// 以点 v 为顶点的角：多边形里相邻的两个顶点，以及从 v 出发的两条线段的另一端
    private func vertexAngles(_ v: UUID) -> [(UUID, UUID)] {
        var out: [(UUID, UUID)] = []
        func add(_ a: UUID, _ c: UUID) {
            guard a != c, a != v, c != v, !out.contains(where: { Set([$0.0, $0.1]) == Set([a, c]) }) else { return }
            out.append((a, c))
        }
        for o in sketch.objects {
            if case .polygon(let pts) = o.definition, pts.count >= 3, let i = pts.firstIndex(of: v) {
                let k = pts.count
                add(pts[(i + k - 1) % k], pts[(i + 1) % k])
            }
        }
        let ends: [UUID] = sketch.objects.compactMap {
            guard case .lineThrough(let a, let b, .segment) = $0.definition else { return nil }
            return a == v ? b : b == v ? a : nil
        }
        for i in ends.indices { for j in ends.indices where j > i { add(ends[i], ends[j]) } }
        return Array(out.prefix(8))
    }

    /// 能改就弹输入框，不能改就说明原因
    private func askFixed(_ vp: ValuePrompt) {
        if fixedValuePrompt(vp) != nil {
            activeSheet = .valuePrompt(vp)
            return
        }
        func n(_ id: UUID) -> String { sketch[id]?.name ?? "" }
        switch vp {
        case .setLength(let a, let b), .setAngle(let a, _, let b):
            status.message = "\(n(a))、\(n(b)) 都不能改：它们由别的对象确定（中点、交点等）、被锁定，或者改了会形成循环"
        default: break
        }
    }
}
