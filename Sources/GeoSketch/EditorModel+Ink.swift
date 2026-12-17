import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 手写批注

    var hasInk: Bool { sketch.objects.contains { $0.kind == .ink } }

    func toggleShowInk() {
        showInk.toggle()
        if !showInk {
            selection = selection.filter { sketch[$0]?.kind != .ink }
            if let h = hover, sketch[h]?.kind == .ink { hover = nil }
        }
    }

    func clearAllInk() {
        let ids = Set(sketch.objects.filter { $0.kind == .ink }.map(\.id))
        guard !ids.isEmpty else { status.message = "没有可清除的手写批注"; return }
        perform("清除所有手写批注") { $0.remove(ids) }
        selection.subtract(ids)
        status.message = "已清除全部手写批注（\(ids.count) 笔），⌘Z 撤销"
    }

    /// 橡皮擦拖过屏幕线段 a→b 时删除碰到的笔迹（整笔删除），返回本次删掉的笔数
    @discardableResult
    func eraseInk(from a: CGPoint, to b: CGPoint) -> Int {
        let vp = viewport, g = geometry
        let sa = a.vec, sb = b.vec
        var hitIDs = Set<UUID>()
        for obj in sketch.objects where obj.kind == .ink && !obj.locked && (!obj.hidden || showHidden) {
            guard case .ink(let pts)? = g[obj.id], !pts.isEmpty else { continue }
            let hl: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
            let tol = max(8.0, SketchRenderer.inkStrokeWidth(obj.style, highlighter: hl) / 2 + 4.0)
            if Self.inkIntersectsSegment(pts, a: sa, b: sb, tolerance: tol, vp: vp) {
                hitIDs.insert(obj.id)
            }
        }
        guard !hitIDs.isEmpty else { return 0 }
        var s = document.sketch
        s.remove(hitIDs)
        document.sketch = s
        selection.subtract(hitIDs)
        return hitIDs.count
    }

    /// 屏幕点 p 到笔迹点列的最小距离（屏幕点）
    static func inkScreenDistance(_ pts: [Vec2], to p: CGPoint, _ vp: Viewport) -> Double? {
        guard !pts.isEmpty else { return nil }
        let sp = pts.map { vp.toScreen($0).vec }
        if sp.count == 1 { return sp[0].distance(to: p.vec) }
        var dmin = Double.infinity
        for i in 1..<sp.count {
            let e = LineGeom(p: sp[i - 1], q: sp[i], kind: .segment)
            dmin = min(dmin, e.distance(to: p.vec))
        }
        return dmin
    }

    /// 笔迹与屏幕线段 a–b 的距离是否在容差内
    static func inkIntersectsSegment(_ pts: [Vec2], a: Vec2, b: Vec2, tolerance: Double, vp: Viewport) -> Bool {
        let sp = pts.map { vp.toScreen($0).vec }
        if sp.count == 1 {
            let d = a.distance(to: b) < 1e-9 ? sp[0].distance(to: a) : LineGeom(p: a, q: b, kind: .segment).distance(to: sp[0])
            return d <= tolerance
        }
        for i in 1..<sp.count {
            if segmentDistance(a, b, sp[i - 1], sp[i]) <= tolerance { return true }
        }
        return false
    }

    /// 两条平面线段 ab 与 cd 之间的最短距离
    static func segmentDistance(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Double {
        let ab = LineGeom(p: a, q: b, kind: .segment)
        let cd = LineGeom(p: c, q: d, kind: .segment)
        if GeoMath.lineLine(ab, cd) != nil { return 0 }
        return min(ab.distance(to: c), ab.distance(to: d), cd.distance(to: a), cd.distance(to: b))
    }
}
