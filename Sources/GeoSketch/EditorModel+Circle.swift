import AppKit
import GeoKernel

extension EditorModel {
    // MARK: - 拖圆周改半径

    /// 圆的大小由什么决定
    enum CircleSize: Equatable {
        /// 写成数字的半径
        case number
        /// 半径就是一个滑块
        case slider(UUID)
        /// 圆上的自由点（圆心不动，它们跟着圆周走）
        case points([UUID])
    }

    func circleSize(_ id: UUID) -> CircleSize? {
        guard let o = sketch[id], !o.locked else { return nil }
        func free(_ ids: [UUID]) -> CircleSize? {
            ids.allSatisfy { p in
                guard let q = sketch[p], !q.locked, case .freePoint = q.definition else { return false }
                return true
            } ? .points(ids) : nil
        }
        switch o.definition {
        case .circle(_, let through): return free([through])
        case .circle3(let a, let b, let c): return free([a, b, c])
        case .circleRadius(_, let r):
            let t = r.trimmingCharacters(in: .whitespaces)
            if Double(t) != nil { return .number }
            if let s = sketch.objects.first(where: { $0.name == t && $0.kind == .slider }), !s.locked { return .slider(s.id) }
            return nil
        default: return nil
        }
    }

    /// 只选中一个圆时，圆周上的四个方块（斜 45° 的位置，躲开常放点的上下左右）
    func circleHandles() -> [(id: UUID, point: CGPoint)] {
        guard tool == .select, freeTransform == nil, selection.count == 1, let id = selection.first,
              let o = sketch[id], o.kind == .circle, !o.hidden || showHidden, circleSize(id) != nil,
              let (c, r) = geometry[id]?.asCircle, r * viewport.scale > 6 else { return [] }
        return [1.0, 3, 5, 7].map { k in (id, viewport.toScreen(c + Vec2(cos(k * .pi / 4), sin(k * .pi / 4)) * r)) }
    }

    func circleHandle(at p: CGPoint) -> UUID? { circleHandles().first { $0.point.distance(to: p) <= 9 * Self.reach }?.id }

    func beginCircleResize(_ id: UUID, at p: CGPoint) {
        guard let (c, r) = geometry[id]?.asCircle else { return }
        drag = .circleSize(id: id, center: c, radius: r, offset: r - viewport.toWorld(p).distance(to: c), base: sketch)
        status.smartHint = "半径 " + AxesLayoutFormat.format(r, decimals: 2)
    }

    func resizeCircle(_ id: UUID, center c: Vec2, radius r0: Double, offset: Double, base: Sketch, to p: CGPoint) {
        guard let size = circleSize(id), r0 > 1e-9 else { return }
        var r = max(4 / viewport.scale, viewport.toWorld(p).distance(to: c) + offset)
        // 靠近 0.5 的倍数就吸上去，否则取到 0.05（放大以后 0.01）
        let fine = viewport.scale < 150 ? 20.0 : 100
        let half = (r * 2).rounded() / 2
        if !snapPaused, half > 0, abs(half - r) * viewport.scale < 6 { r = half } else { r = max(1 / fine, (r * fine).rounded() / fine) }
        var s = base
        s.view = document.sketch.view
        switch size {
        case .number:
            if case .circleRadius(let o, _)? = s[id]?.definition { s[id]?.definition = .circleRadius(center: o, radius: AxesLayoutFormat.format(r, decimals: 2)) }
        case .slider(let sid):
            if case .slider(_, let lo, let hi, let st, let x, let y)? = s[sid]?.definition {
                r = min(max(st > 0 ? lo + ((r - lo) / st).rounded() * st : r, lo), hi)
                r = (r * 1e9).rounded() / 1e9
                s[sid]?.definition = .slider(value: r, min: lo, max: hi, step: st, x: x, y: y)
            }
        case .points(let ids):
            let m = Similarity.homothety(center: c, factor: r / r0)
            for i in ids { if let d = s[i]?.definition { s[i]?.definition = d.mapped(by: m) } }
        }
        status.smartHint = "半径 " + AxesLayoutFormat.format(r, decimals: 2)
        setSketchContinuously(s)
    }
}
