import AppKit
import GeoKernel

struct PolygonInput {
    let id: UUID
    let key: Int
    var value: String
    var moving: Int
    var locked: Bool
    var error = ""
}

extension PolygonEdit {
    var variants: [(title: String, shape: Shape, corner: Int)] {
        Shape.choices(count).flatMap { shape in
            (shape.needsCorner ? [2,0,1] : [2]).map { i in
                let label = shape == .isosceles ? "顶角" : "直角"
                return (shape.title + (shape.needsCorner ? " · \(label) \(names[i])" : ""), shape, i)
            }
        }
    }
    func partiallyShown(angles: Bool) -> Bool {
        !(angles ? info.showAngles : info.showLengths) && info.marked.contains { ($0 < 0) == angles }
    }
    func disabledReason(_ key: Int) -> String {
        if let reason = dependency(key) { return reason }
        let locked = info.locks.filter { (-count..<count).contains($0.key) }.map { name($0.key) }
        return locked.isEmpty ? "端点由构造决定或已锁定" : "受 \(locked.joined(separator: "、")) 锁定限制"
    }
}

@MainActor
extension EditorModel {
    func polygonHit(at p: CGPoint) -> (PolygonEdit, Int)? {
        for obj in sketch.objects.reversed() where obj.polygonInfo != nil && !obj.hidden {
            for label in SketchRenderer.polygonLabels(obj, sketch: sketch, geometry: geometry, viewport: viewport)
            where label.rect.insetBy(dx: -3, dy: -3).contains(p) {
                if let poly = PolygonEdit(sketch, obj.id, geometry) { return (poly, label.key) }
            }
        }
        return nil
    }

    func beginPolygonEdit(_ poly: PolygonEdit, _ key: Int) {
        guard let i = poly.choices(key, in: sketch).first else { status.message = poly.disabledReason(key); return }
        let l = poly.lock(key)
        polygonInput = PolygonInput(id: poly.id, key: key, value: l?.expression ?? poly.expression(key),
                                    moving: i, locked: l != nil)
        if key < 0 { SidebarFolds.shared.set(.angles, true) }     // 改的是内角：把那一栏展开，输入框在那里
        revealProperties += 1
    }

    func commitPolygonEdit() {
        guard let input = polygonInput, let poly = PolygonEdit(sketch, input.id, geometry),
              (-poly.count..<poly.count).contains(input.key) else { return }
        do {
            let s = try poly.change(sketch, key: input.key, expression: input.value, moving: input.moving, locked: input.locked)
            perform("设置 " + poly.name(input.key)) { $0 = s }
            polygonInput = nil
        } catch { polygonInput?.error = String(describing: error) }
    }

    func togglePolygonLock(_ poly: PolygonEdit, _ key: Int) {
        if poly.lock(key) == nil {
            beginPolygonEdit(poly, key)
            guard polygonInput?.key == key, polygonInput?.id == poly.id else { return }
            polygonInput?.locked = true
            commitPolygonEdit()
        } else {
            do {
                let s = try poly.unlock(sketch, key: key)
                perform("解除定值") { $0 = s }
                polygonInput = nil
            } catch { status.message = String(describing: error) }
        }
    }

    func showPolygonValues(_ id: UUID, angles: Bool, visible: Bool) {
        perform(angles ? "显示内角" : "显示边长") { s in
            var meta = s[id]?.polygonInfo ?? PolygonInfo()
            meta.show(visible, angles: angles)
            s[id]?.polygonInfo = meta
        }
    }

    func setShape(_ id: UUID, _ shape: PolygonEdit.Shape, _ corner: Int) {
        guard let poly = PolygonEdit(sketch, id, geometry) else { return }
        do {
            let s = try poly.reshape(sketch, to: shape, corner: corner)
            let wasVisible = poly.points.allSatisfy { viewport.bounds.contains(viewport.toScreen($0)) }
            perform(shape.title) { $0 = s }
            if wasVisible, let now = PolygonEdit(sketch, id, geometry),
               now.points.contains(where: { !viewport.bounds.contains(viewport.toScreen($0)) }) { zoomToFit() }
            polygonInput = nil
        } catch { status.message = String(describing: error) }
    }

    func polygonActions(_ id: UUID) -> [MenuEntry] {
        guard let poly = PolygonEdit(sketch, id, geometry) else { return [] }
        let ids = poly.ids, n = poly.count, pts = poly.points
        let types: [MenuEntry] = poly.variants.map { title, shape, corner in
            if let why = poly.reason(shape, in: sketch) { return .note("\(title)（\(why)）") }
            return .item(title, checked: poly.info.shape == shape && (!shape.needsCorner || poly.info.corner == corner)) { [weak self] in
                self?.setShape(id, shape, corner)
            }
        }
        var items: [MenuEntry] = [.submenu("设为", types)]
        for angles in [false,true] {
            let on = angles ? poly.info.showAngles : poly.info.showLengths
            items.append(.item(angles ? "显示内角" : "显示边长", checked: on) { [weak self] in
                self?.showPolygonValues(id, angles: angles, visible: !on)
            })
        }
        if !poly.info.marked.isEmpty {
            items.append(.item("隐藏单独标注的数值") { [weak self] in
                self?.perform("隐藏单项标注") { $0[id]?.polygonInfo?.marked = [] }
            })
        }
        func segments(_ s: inout Sketch, diagonals: Bool, style: Style) {
            let existing: Set<Set<UUID>> = Set(s.objects.compactMap {
                if case .lineThrough(let a, let b, .segment) = $0.definition { return Set([a,b]) }
                return nil
            })
            for i in ids.indices {
                for j in (i+1)..<n where (j == i+1 || (i == 0 && j == n-1)) != diagonals {
                    if !existing.contains([ids[i],ids[j]]) {
                        s.add(.lineThrough(a: ids[i], b: ids[j], kind: .segment), style: style)
                    }
                }
            }
        }
        let style = prefs.polygonStyles.edge
        if n > 3 {
            items.append(.item("连对角线") { [weak self] in
                self?.perform("连对角线") { segments(&$0, diagonals: true, style: style) }
            })
        }
        if let (o,r) = GeoMath.circumcircle(pts[0], pts[1], pts[2]), pts.allSatisfy({ abs(o.distance(to: $0) - r) < 1e-6 }) {
            items.append(.item("外接圆") { [weak self] in
                self?.perform("外接圆") { $0.add(.circle3(a: ids[0], b: ids[1], c: ids[2])) }
            })
        }
        // 用相邻两个内角平分线作圆心，逐边检查垂足在边上且半径相等。
        func bisector(_ i: Int) -> LineGeom {
            let p = pts[i], dir = (pts[(i+n-1)%n]-p).normalized + (pts[(i+1)%n]-p).normalized
            return LineGeom(p: p, q: p + dir, kind: .line)
        }
        if let o = GeoMath.lineLine(bisector(0), bisector(1)) {
            let r = abs((o - pts[0]).cross((pts[1] - pts[0]).normalized))
            if r > geoEpsilon && ids.indices.allSatisfy({ i in
                let edge = LineGeom(p: pts[i], q: pts[(i+1)%n], kind: .segment)
                let t = edge.parameter(of: o)
                return t >= 0 && t <= 1 && abs(edge.point(at: t).distance(to: o) - r) < 1e-6
            }) {
                items.append(.item("内切圆") { [weak self] in
                    self?.perform("内切圆") { s in
                        let l = PolygonEdit.helper(&s, .angleBisector(a: ids[n-1], vertex: ids[0], c: ids[1]))
                        let m = PolygonEdit.helper(&s, .angleBisector(a: ids[0], vertex: ids[1], c: ids[2]))
                        let center = PolygonEdit.helper(&s, .intersection(a: l, b: m, branch: 0))
                        let foot = PolygonEdit.helper(&s, .footPoint(p: center, a: ids[0], b: ids[1]))
                        s.add(.circle(center: center, through: foot))
                    }
                })
            }
        }
        if sketch.descendants(of: [id]).isEmpty && sketch[id]?.locked == false {
            items.append(.item("拆成线段") { [weak self] in
                self?.perform("拆成线段") { s in
                    segments(&s, diagonals: false, style: style)
                    s.remove([id])
                }
            })
        } else { items.append(.note("拆成线段（已锁定或有子对象）")) }
        return items
    }
}
