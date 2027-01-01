import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 鼠标事件（来自画布）

    func mouseDown(at p: CGPoint, clickCount: Int, shift: Bool, command: Bool = false, panning: Bool) {
        EditorModel.current = self
        if !panning, imageEdit != nil {
            FieldCommit.flush()
            drag = .none
            if pictureDown(p) { return }
        }
        // 定角弹窗开着：这一下用来挑角标记 / 点，不当作图点击
        if floatingAnglePrompt != nil {
            sheetPick(at: p)
            canvasChanged.send()
            return
        }
        if !panning { useDraftCurve(at: p) }
        // 选择工具普通单击按钮时直接响应按钮，不打断正在播放的动画（否则动画按钮无法判断“正在播放 → 停止”）
        if !panning, rotating == nil, freeTransform == nil, tool == .select, !shift, !command,
           let bid = hitTest(p, kinds: [.button]) {
            FieldCommit.flush()
            mouseScreen = p
            press = (p, multi: false, moved: false)
            deselectOnUp = nil
            selectOnlyOnUp = nil
            status.message = nil
            pressedButton = bid
            drag = .buttonPress(id: bid, startScreen: p, startWorld: viewport.toWorld(p), base: sketch, dragging: false)
            canvasChanged.send()
            return
        }
        if !animating.isEmpty {
            heldAnimations = animating
            animating = []
            animationTimer?.invalidate(); animationTimer = nil
            animationClock?(false)
        }
        if animating.isEmpty { endContinuousChange(pressing: true) }
        FieldCommit.flush()
        mouseScreen = p
        press = (p, multi: false, moved: false)
        deselectOnUp = nil
        selectOnlyOnUp = nil
        status.message = nil
        if panning { drag = .pan(last: p); return }
        if tool == .freeTransform { drag = .none; freeTransformMouseDown(at: p, clickCount: clickCount); return }
        if rotating != nil {
            drag = .none
            updateDragRotation(to: p)
            return
        }
        // 作图工具的单击不会拖动对象；清掉可能残留的拖动状态（例如上一次按下后弹出了窗口，没收到松开），
        // 否则随后的微小移动会把画板还原成那次拖动开始时的样子
        drag = .none
        if tool == .ink {
            if prefs.inkMode == .eraser {
                guard showInk else {
                    status.message = "手写批注已隐藏，先在“显示”菜单中打开“显示手写批注”"
                    return
                }
                let base = sketch
                let count = eraseInk(from: p, to: p)
                drag = .inkErase(last: p, base: base, erased: count)
                return
            }
            if !showInk {
                showInk = true
                status.message = "已重新显示手写批注"
            }
            let hl = prefs.inkMode == .highlighter
            activeInk = ActiveInk(points: [viewport.toWorld(p)], highlighter: hl,
                                  style: Style(color: prefs.currentInkColor, lineWidth: prefs.inkWidth.lineWidth))
            drag = .inkDraw
            canvasChanged.send()
            return
        }
        guard tool == .select else {
            finishedConstruction = false
            toolClick(at: p)
            if finishedConstruction && prefs.returnToSelect { tool = .select }
            return
        }

        // 拖动滑块的轨道 / 滑钮改变数值；拖动滑块的名字移动滑块
        if let sid = hitTest(p, kinds: [.slider]), case .slider(let sg)? = geometry[sid] {
            let (p0, _) = SketchRenderer.sliderTrack(sg, viewport)
            if abs(p.y - p0.y) <= 9 {
                selection = [sid]
                drag = .slider(id: sid, base: sketch)
                setSliderValue(sid, screenX: p.x)
                return
            }
        }

        if !shift, !command, let c = imageCorners().filter({ $0.point.distance(to: p) <= 9 * Self.reach }).min(by: { $0.point.distance(to: p) < $1.point.distance(to: p) }) {
            drag = .imageCorner(id: c.id, anchor: c.opposite, base: sketch)
            return
        }
        if !shift, !command, hitTest(p, kinds: [.point, .text]) == nil, let (id, h, at) = solidHandle(at: p) {
            drag = .solidHandle(id: id, handle: h, offset: at - viewport.toWorld(p), base: sketch)
            return
        }
        if !shift, !command, let id = circleHandle(at: p), hitTest(p, kinds: [.point, .text]) == nil {
            beginCircleResize(id, at: p)
            return
        }
        if !shift, !command, let (id, h) = axisHandle(at: p) {
            drag = .axisEnd(id: id, axis: h.axis, upper: h.upper, base: sketch)
            return
        }

        let pointHit = hitTest(p, kinds: [.point, .text, .button])
        // ⌘（Windows 上 Ctrl）拖选中线段的端点：从这一端拖出延长线
        if command, !shift, let pid = pointHit, let (other, segId, _) = extendableSegment(endpoint: pid),
           let po = geometry[other]?.asPoint, let pf = geometry[pid]?.asPoint {
            drag = .extend(from: pid, other: other, segment: segId, origin: po, end: pf, base: sketch)
            let names = [other, pid].compactMap { sketch[$0]?.name }.joined()
            status.message = "沿 \(names) 的方向拖动：往外延长、往里缩短，松手完成"
            return
        }
        // 没选中线段也行：⌘ 按在某条线段的端点上，等拖动方向出来再决定（顺着线段往外拖就是延长，单击仍是多选）
        pendingExtend = nil
        if command, !shift, let pid = pointHit, !segments(withEndpoint: pid).isEmpty {
            pendingExtend = (pid, p, selection)
        }
        let labelHit = pointHit == nil ? hitLabel(p) : nil
        let objHit = (pointHit == nil && labelHit == nil) ? hitTest(p) : nil

        // ⌘ 或 ⇧：多选。已经选中的要等松手才取消，这样才能接着拖动所有选中的对象
        let multi = shift || command
        press?.multi = multi
        // 两次点在不同的地方不算双击
        let near = lastClick.map { $0.distance(to: p) < 6 } ?? true
        lastClick = p
        if !multi, pointHit == nil, let (poly, key) = polygonHit(at: p) {
            selection = [poly.id]
            if clickCount == 2 && near { beginPolygonEdit(poly, key) }
            drag = .none
            return
        }
        if clickCount == 2, near, !multi, pointHit == nil, let id = objHit, case .image(let s)? = sketch[id]?.definition, s.space != nil, let openSpaceFigure {
            selection = [id]
            drag = .none
            openSpaceFigure(id)
            return
        }
        if clickCount == 2, near, !multi, let id = pointHit ?? labelHit ?? objHit, ![.axes, .grid, .image, .ink, .button].contains(sketch[id]?.kind) {
            selection = [id]
            // 双击分段函数或数列本身（而非其标注）直接打开曲线编辑面板
            if pointHit == nil, labelHit == nil,
               { if case .piecewise? = sketch[id]?.definition { return true }
                 if case .sequence? = sketch[id]?.definition { return true }
                 return false }() {
                editCurve(id)
            } else {
                editRequest = LabelEditRequest(target: .object(id))
            }
            drag = .none
            return
        }

        // 坐标轴上的 O、x、y：拖动挪位置，双击改字
        if pointHit == nil, labelHit == nil, objHit == nil || [.axes, .grid].contains(sketch[objHit!]!.kind), !multi, let t = axisText(at: p) {
            selection = [t.id]
            guard let o = sketch[t.id], !o.locked, let spec = o.definition.axesPart else { return }
            if clickCount == 2, near {
                editRequest = LabelEditRequest(target: .axisText(t.id, t.part))
                drag = .none
            } else {
                drag = .axisText(id: t.id, part: t.part, start: p, startOffset: spec[style: t.part].offset, base: sketch)
            }
            return
        }

        if let id = pointHit ?? objHit {
            if multi {
                if selection.contains(id) { deselectOnUp = id } else { selection.insert(id) }
            } else if !selection.contains(id) {
                selection = [id]
            } else {
                selectOnlyOnUp = id   // 没有接着拖动的话，松手时只选它一个
            }
            beginObjectDrag(at: p, pressed: id)
        } else if let id = labelHit, let obj = sketch[id] {
            if multi {
                if selection.contains(id) { deselectOnUp = id } else { selection.insert(id) }
            } else {
                selection = [id]
            }
            var startOffset = obj.label.offset
            if obj.label.auto, let geo = geometry[id], let a = SketchRenderer.labelAnchor(geo, viewport),
               let r = SketchRenderer.labelRect(obj, geometry: geometry, viewport: viewport, context: evalContext, layout: labelLayout) {
                startOffset = Vec2(r.minX - a.x, r.minY - a.y)
            }
            drag = .label(id: id, start: p, startOffset: startOffset, base: sketch)
        } else {
            if !multi { selection = [] }
            drag = .marquee(start: p, base: selection, toggle: command)
        }
    }

    /// 选中的线段里以 endpoint 为端点的那条：另一端和它的样式
    private func extendableSegment(endpoint: UUID) -> (other: UUID, segment: UUID, style: Style)? {
        for id in selection {
            guard let o = sketch[id], case .lineThrough(let a, let b, .segment) = o.definition, a == endpoint || b == endpoint else { continue }
            if isPolygonEdge(a: a, b: b) { continue }   // 多边形自己的边不改端点
            return (a == endpoint ? b : a, id, o.style)
        }
        return nil
    }

    /// 这条线段是不是某个多边形自己的边（多边形的边改端点会和它的顶点对不上，不参与延长）
    private func isPolygonEdge(a: UUID, b: UUID) -> Bool {
        let pair = Set([a, b])
        for o in sketch.objects {
            guard case .polygon(let pts) = o.definition, pts.count >= 2 else { continue }
            for i in pts.indices where Set([pts[i], pts[(i + 1) % pts.count]]) == pair { return true }
        }
        return false
    }

    /// 延长线段：鼠标在 other → from 方向上的位置（from 处为 1）。靠近 2 时吸到 2（长度加倍）
    private func extensionParameter(origin a: Vec2, end b: Vec2, mouse: Vec2) -> (t: Double, doubled: Bool)? {
        let d = b - a, l2 = d.lengthSquared
        guard l2 > 1e-18 else { return nil }
        let t = (mouse - a).dot(d) / l2, len = l2.squareRoot() * viewport.scale
        if !snapPaused, abs(t - 2) * len < 8 { return (2, true) }
        return (t, false)
    }

    /// 把点直接挪到 p：自由点改坐标、线上的点改参数 t；其它（交点、中点等）不能直接移，返回 false
    private func movePoint(_ s: inout Sketch, id: UUID, to p: Vec2) -> Bool {
        guard let obj = s[id] else { return false }
        switch obj.definition {
        case .freePoint:
            s[id]?.definition = .freePoint(x: p.x, y: p.y)
            return true
        case .pointOnLine(let line, _):
            if case .line(let l)? = geometry[line] {
                let d = l.q - l.p, l2 = d.lengthSquared
                if l2 > 1e-18 {
                    s[id]?.definition = .pointOnLine(line: line, t: (p - l.p).dot(d) / l2)
                    return true
                }
            }
            return false
        default:
            return false
        }
    }

    private func beginObjectDrag(at p: CGPoint, pressed: UUID) {
        let base = sketch
        let movable = selection.filter { base[$0].map { !$0.locked && $0.kind != .axes } ?? false }
        let onObject = movable.filter {
            switch base[$0]?.definition {
            case .pointOnLine?, .pointOnCircle?, .pointOnCurve?, .solidEdgePoint?, .solidSurfacePoint?: return true
            default: return false
            }
        }
        // 拖立体图形的顶点：改形状。只有和别的图形一起选中时才是平移（插入模板后图形和顶点都选中着，也算改形状）
        if case .solidVertex(let sid, let i)? = base[pressed]?.definition, movable.contains(pressed), deformableSolid == sid,
           case .solid(let spec)? = base[sid]?.definition, base[sid]?.locked == false, SolidBuilder.isDraggable(spec, vertex: i),
           let at = geometry[pressed]?.asPoint {
            drag = .solidHandle(id: sid, handle: .vertex(i), offset: at - viewport.toWorld(p), base: base)
            return
        }
        // 只拖一个依赖点（交点、中点……），且它上游有曲线上的点：固定曲线，反过来移动那些点
        if movable.count == 1, onObject.isEmpty, let id = movable.first, let obj = base[id],
           obj.kind == .point, !obj.definition.isFree, let at = geometry[id]?.asPoint {
            let inv = InverseDrag.handles(for: id, in: base)
            if !inv.isEmpty {
                drag = .inverse(id: id, offset: at - viewport.toWorld(p), base: base, handles: inv)
                let names = inv.compactMap { base[$0]?.name }.joined(separator: "、")
                status.message = "拖动 \(obj.name)：\(names) 沿所在的线跟着移动"
                return
            }
        }
        let handles = base.freeHandles(for: movable.subtracting(onObject))
        drag = .objects(start: viewport.toWorld(p), base: base, handles: handles, onObject: onObject)
    }

    /// 以 endpoint 为端点的可见线段：(线段, 另一端, 样式)；多边形的边不算
    private func segments(withEndpoint endpoint: UUID) -> [(id: UUID, other: UUID, style: Style)] {
        var edgePairs = Set<[UUID]>()
        for o in sketch.objects {
            guard case .polygon(let pts) = o.definition, pts.count >= 2 else { continue }
            for i in pts.indices { edgePairs.insert([pts[i], pts[(i + 1) % pts.count]].sorted { $0.uuidString < $1.uuidString }) }
        }
        return sketch.objects.compactMap { o in
            guard !o.hidden, case .lineThrough(let a, let b, .segment) = o.definition, a == endpoint || b == endpoint else { return nil }
            if edgePairs.contains([a, b].sorted { $0.uuidString < $1.uuidString }) { return nil }
            return (o.id, a == endpoint ? b : a, o.style)
        }
    }

    /// 刚开始拖：方向和哪条线段的“往外”方向夹角小于 50°，就从那条线段延长
    private func startPendingExtension(to p: CGPoint) -> Bool {
        guard let pe = pendingExtend, pe.start.distance(to: p) >= 4 else { return false }
        pendingExtend = nil
        guard let from = geometry[pe.point]?.asPoint else { return false }
        let dir = (viewport.toWorld(p) - viewport.toWorld(pe.start)).normalized
        // 沿着线段方向（往外或往里都行）拖动：往外延长、往里缩短
        let best = segments(withEndpoint: pe.point).compactMap { s -> (id: UUID, other: UUID, style: Style, dot: Double)? in
            guard let o = geometry[s.other]?.asPoint else { return nil }
            let u = (from - o).normalized
            return u == .zero ? nil : (s.id, s.other, s.style, abs(u.dot(dir)))
        }.max { $0.dot < $1.dot }
        guard let best, best.dot > cos(50 * Double.pi / 180) else { return false }
        // 按下时的多选不算
        selection = pe.selection
        deselectOnUp = nil
        selectOnlyOnUp = nil
        guard let po = geometry[best.other]?.asPoint else { return false }
        drag = .extend(from: pe.point, other: best.other, segment: best.id, origin: po, end: from, base: sketch)
        status.message = "沿 \([best.other, pe.point].compactMap { sketch[$0]?.name }.joined()) 的方向拖动：往外延长、往里缩短，松手完成"
        return true
    }

    /// 把附着在线、圆、曲线、立体上的点沿着它滑到离 mouse 最近的位置
    func slide(_ id: UUID, in s: inout Sketch, geometry g: [UUID: Geometry], to mouse: Vec2) {
        switch s[id]?.definition {
        case .pointOnLine(let l, _)?:
            if let lg = g[l]?.asLine { s[id]?.definition = .pointOnLine(line: l, t: lineParameter(l, line: lg, at: mouse)) }
        case .pointOnCircle(let c, _)?:
            if let (center, _) = g[c]?.asCircle {
                let d = mouse - center
                s[id]?.definition = .pointOnCircle(circle: c, angle: atan2(d.y, d.x))
            }
        case .pointOnCurve(let c, _)?:
            if case .function(let f)? = g[c], f.isGraph {
                s[id]?.definition = .pointOnCurve(curve: c, t: f.clamp(mouse.x))
            } else if let geo = g[c], let best = closestOnCurve(geo, to: mouse, viewport) {
                s[id]?.definition = .pointOnCurve(curve: c, t: best.t)
            }
        case .solidEdgePoint(let sid, let i, let j, _)?:
            if case .solid(let sg)? = g[sid], i < sg.points.count, j < sg.points.count {
                let e = LineGeom(p: sg.points[i], q: sg.points[j], kind: .segment)
                s[id]?.definition = .solidEdgePoint(solid: sid, i: i, j: j, t: e.clamp(e.parameter(of: mouse)))
            }
        case .solidSurfacePoint(let sid, let a, let t)?:
            if case .solid(let spec)? = s[sid]?.definition {
                s[id]?.definition = Self.dragSurfacePoint(spec, solid: sid, angle: a, t: t, to: mouse)
            }
        default: break
        }
    }

    func mouseDragged(to p: CGPoint) {
        if pictureDrag != nil { pictureMove(p); return }
        if floatingAnglePrompt != nil { return }
        mouseScreen = p
        if rotating != nil, case .none = drag { updateDragRotation(to: p); return }
        if let pr = press, !pr.moved {
            if pr.multi, pr.point.distance(to: p) < 4 { return }
            press?.moved = true
        }
        if pendingExtend != nil { _ = startPendingExtension(to: p) }
        switch drag {
        case .none:
            break

        case .pan(let last):
            pan(byScreen: CGSize(width: p.x - last.x, height: p.y - last.y))
            drag = .pan(last: p)

        case .objects(let start, let base, let handles, let onObject):
            // 拖动开始后画板的对象有增减（不应发生）：放弃这次拖动，绝不用旧快照覆盖
            guard tool == .select, base.objects.count == sketch.objects.count,
                  zip(base.objects, sketch.objects).allSatisfy({ $0.id == $1.id }) else {
                drag = .none
                return
            }
            let mouse = viewport.toWorld(p)
            var delta = mouse - start
            var s = base
            s.view = document.sketch.view
            // 吸附：以离鼠标最近的那个被拖动的自由点为准（拖线段 / 多边形时也生效）
            if onObject.isEmpty {
                let anchor = handles.compactMap { id -> Vec2? in
                    if case .freePoint(let x, let y)? = base[id]?.definition { return Vec2(x, y) }
                    if case .grid(let g)? = base[id]?.definition, handles.count == 1 { return g.origin }
                    if case .image(let s)? = base[id]?.definition, s.space == nil, handles.count == 1 {
                        // 从画面中央拖动时用中心，靠近角拖动时用转过的角。
                        return (ImageGeom(s).corners + [s.center]).min { $0.distance(to: start) < $1.distance(to: start) }
                    }
                    return nil
                }.min { $0.distance(to: start) < $1.distance(to: start) }
                if let anchor {
                    let moving = handles.union(base.descendants(of: handles))
                    // 只拖一个自由点时：靠近线、圆或交点会吸上去，松手后附着（按住暂停吸附键不附着）
                    let singlePoint = handles.count == 1 && selection.count == 1 && selection == handles
                        && !snapPaused && base[handles.first!]?.kind == .point
                    if singlePoint, let id = handles.first,
                       let t = attachTarget(for: anchor + delta, excluding: moving) {
                        delta = t.point - anchor
                        guides = (nil, nil)
                        attach = (id, t)
                        feedback(key: "attach-" + t.curves.map(\.uuidString).joined())
                        let names = t.curves.compactMap { base[$0]?.name }.joined(separator: " 与 ")
                        status.message = t.curves.count == 2
                            ? "松手后成为 \(names) 的交点（按住 \(prefs.pauseKey.name) 拖动可不吸附）"
                            : "松手后附着到 \(names) 上（按住 \(prefs.pauseKey.name) 拖动可不吸附）"
                    } else {
                        if attach != nil { status.message = nil }
                        attach = nil
                        let r = snap(anchor + delta, excluding: moving)
                        delta = r.point - anchor
                        guides = (r.guideX, r.guideY)
                        feedbackIfNeeded(r)
                    }
                }
            }
            for id in handles {
                if let d = base[id]?.definition { s[id]?.definition = d.translated(by: delta) }
            }
            if !onObject.isEmpty {
                let g = Solver.evaluate(s)
                for id in onObject { slide(id, in: &s, geometry: g, to: mouse) }
            }
            setSketchContinuously(s)
            recordTraces()

        case .freeTransform(let h, let start, let from, _):
            dragFreeTransform(h, start: start, from: from, to: p)

        case .circleSize(let id, let c, let r, let offset, let base):
            resizeCircle(id, center: c, radius: r, offset: offset, base: base, to: p)
            recordTraces()

        case .slider(let id, _):
            setSliderValue(id, screenX: p.x)
            recordTraces()

        case .imageCorner(let id, let anchor, let base):
            guard case .image(var spec)? = base[id]?.definition else { break }
            // 在图片自身的方向上等比缩放，拖动期间对角始终不动。
            let axis = Vec2(cos(spec.radians), sin(spec.radians))
            let offset = viewport.toWorld(p) - anchor
            let d = Vec2(offset.dot(axis), offset.dot(axis.perp))
            let k = max(8 / viewport.scale / min(spec.width, spec.height), abs(d.x) / spec.width, abs(d.y) / spec.height)
            spec.width *= k
            spec.height *= k
            spec.center = anchor + (axis * (d.x < 0 ? -spec.width : spec.width) + axis.perp * (d.y < 0 ? -spec.height : spec.height)) / 2
            var changed = base
            changed.view = document.sketch.view
            changed.adjustPicture(id, to: spec)
            document.sketch = changed

        case .solidHandle(let id, let h, let offset, let base):
            // 抖动几个像素不算，免得单击选顶点时改了形状
            guard let pr = press, pr.point.distance(to: p) >= 3 || document.sketch != base else { break }
            guard case .solid(let spec)? = base[id]?.definition, sketch.contains(id) else { break }
            let r = SolidBuilder.drag(spec, h, to: viewport.toWorld(p) + offset, snap: snapPaused ? 0 : 8 * prefs.snapStrength / viewport.scale,
                                      keep: spec.keepShape != modifiers.contains(.shift))
            status.smartHint = r.hint
            guard let new = r.spec else { break }        // 不合理的位置：停在最后一个合理的样子
            document.sketch[id]?.definition = .solid(new)
            recordTraces()

        case .axisEnd(let id, let axis, let upper, _):
            dragAxisEnd(id, axis: axis, upper: upper, to: p)

        case .inverse(let id, let offset, let base, let handles):
            guard tool == .select, base.objects.count == sketch.objects.count,
                  zip(base.objects, sketch.objects).allSatisfy({ $0.id == $1.id }) else {
                drag = .none
                return
            }
            setSketchContinuously(InverseDrag.solve(document.sketch, point: id, to: viewport.toWorld(p) + offset, handles: handles))
            recordTraces()

        case .extend(let from, let other, let segId, let origin, let end, let base):
            guard tool == .select, let (t, doubled) = extensionParameter(origin: origin, end: end, mouse: viewport.toWorld(p)) else { break }
            // [改动] 端点本身移动：往外是延长、往里是缩短；不新建点、不接新线段
            // 端点到另一端点之间至少留 3 像素，别压成一个点
            let len = (end - origin).length
            let minT = 3 / max(1e-9, len * viewport.scale)
            let tt = max(minT, t)
            var s = base
            s.view = document.sketch.view
            guard movePoint(&s, id: from, to: origin + (end - origin) * tt) else {
                if document.sketch != base { setSketchContinuously(base) }
                status.message = "这个端点不是自由点，不能直接延长或缩短"
                break
            }
            _ = segId
            setSketchContinuously(s)
            let n = { (id: UUID) in s[id]?.name ?? "" }
            let verb = tt >= 1 ? "延长" : "缩短"
            status.message = "\(verb) \(n(other))\(n(from))" + (doubled ? "（长度加倍）" : "")

        case .label(let id, let start, let startOffset, _):
            let off = startOffset + Vec2(p.x - start.x, p.y - start.y)
            document.sketch[id]?.label.offset = off
            document.sketch[id]?.label.auto = false

        case .axisText(let id, let part, let start, let startOffset, _):
            guard var spec = sketch[id]?.definition.axesPart else { break }
            let off = startOffset + Vec2(p.x - start.x, p.y - start.y)
            // 拖回默认位置附近就归位
            spec[style: part].offset = off.length < 3 ? .zero : Vec2(off.x.rounded(), off.y.rounded())
            document.sketch[id]?.definition.axesPart = spec

        case .marquee(let start, let base, let toggle):
            let rect = CGRect(from: start, to: p)
            marquee = rect
            let found = objects(in: rect), now = toggle ? base.symmetricDifference(found) : base.union(found)
            if now != selection { selection = now; orderMarqueePoints() } else { canvasChanged.send() }

        case .inkDraw:
            guard var stroke = activeInk else { break }
            let w = viewport.toWorld(p)
            if stroke.points.last.map({ viewport.toScreen($0).distance(to: p) >= 0.5 }) ?? true {
                stroke.points.append(w)
                activeInk = stroke
                canvasChanged.send()
            }

        case .inkErase(let last, let base, var erased):
            erased += eraseInk(from: last, to: p)
            drag = .inkErase(last: p, base: base, erased: erased)
            canvasChanged.send()   // 没擦到东西时也要重画，橡皮擦的圆环才会跟着鼠标走

        case .buttonPress(let id, let startScreen, let startWorld, let base, var dragging):
            guard let obj = sketch[id], case .button = obj.definition else {
                pressedButton = nil
                drag = .none
                return
            }
            if !dragging {
                if startScreen.distance(to: p) >= 4 {
                    if !obj.locked {
                        dragging = true
                        pressedButton = nil
                        drag = .buttonPress(id: id, startScreen: startScreen, startWorld: startWorld, base: base, dragging: true)
                    } else {
                        let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(id), viewport: viewport)
                        pressedButton = rect.insetBy(dx: -4, dy: -4).contains(p) ? id : nil
                        canvasChanged.send()
                        return
                    }
                } else {
                    let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(id), viewport: viewport)
                    let nextPressed = rect.insetBy(dx: -4, dy: -4).contains(p) ? id : nil
                    if nextPressed != pressedButton { pressedButton = nextPressed; canvasChanged.send() }
                    return
                }
            }
            if dragging, let baseDef = base[id]?.definition {
                let d = viewport.toWorld(p) - startWorld
                var s = document.sketch
                s[id]?.definition = baseDef.translated(by: d)
                document.sketch = s
            }
        }
    }

    // MARK: - 拖动把手

    func solidHandles(of id: UUID) -> [(handle: SolidHandle, at: Vec2)] {
        guard case .solid(let spec)? = sketch[id]?.definition else { return [] }
        return SolidBuilder.handles(spec)
    }

    /// 看得见的拖动把手：只选中立体图形（或它的一个顶点）时才有
    func visibleSolidHandles() -> [(id: UUID, handle: SolidHandle, at: Vec2)] {
        guard tool == .select, freeTransform == nil, let id = deformableSolid, let o = sketch[id], !o.locked, !o.hidden || showHidden else { return [] }
        return solidHandles(of: id).map { (id, $0.handle, $0.at) }
    }

    func solidHandle(at p: CGPoint) -> (UUID, SolidHandle, Vec2)? {
        visibleSolidHandles().filter { viewport.toScreen($0.at).distance(to: p) <= 8 * Self.reach }
            .min { viewport.toScreen($0.at).distance(to: p) < viewport.toScreen($1.at).distance(to: p) }.map { ($0.id, $0.handle, $0.at) }
    }

    /// 选中的图片的四个角（锁定的不能改）
    func imageCorners() -> [(id: UUID, point: CGPoint, opposite: Vec2)] {
        guard freeTransform == nil else { return [] }
        return selectedObjects.flatMap { o -> [(id: UUID, point: CGPoint, opposite: Vec2)] in
            guard case .image = o.definition, !o.locked, case .image(let g)? = geometry[o.id] else { return [] }
            return g.corners.map { (o.id, viewport.toScreen($0), 2 * g.center - $0) }
        }
    }

    /// 选中的坐标轴的端点（有限延伸时）
    func axisHandles() -> [(id: UUID, handle: AxesPlan.Handle)] {
        guard freeTransform == nil else { return [] }
        return selectedObjects.flatMap { o -> [(id: UUID, handle: AxesPlan.Handle)] in
            guard !o.locked, let plan = AxesPlan.make(for: o, viewport: viewport) else { return [] }
            return plan.handles.map { (o.id, $0) }
        }
    }

    func axisHandle(at p: CGPoint) -> (UUID, AxesPlan.Handle)? {
        axisHandles().filter { $0.handle.point.distance(to: p) <= 9 * Self.reach }
            .min { $0.handle.point.distance(to: p) < $1.handle.point.distance(to: p) }.map { ($0.id, $0.handle) }
    }

    /// 端点吸附到半个刻度（按住暂停吸附键不吸附），两端至少隔一个像素级的距离
    private func dragAxisEnd(_ id: UUID, axis: Int, upper: Bool, to p: CGPoint) {
        if case .grid(var g)? = sketch[id]?.definition {
            // 两个角：按整格增减，原点不动
            let q = viewport.toWorld(p) - g.origin, x = q.x / g.cell.x, y = q.y / g.cell.y
            func cells(_ v: Double, _ least: Int, _ most: Int) -> Int { Int(min(Double(most), max(Double(least), v.rounded()))) }
            if upper {
                g.right = cells(x, g.left == 0 ? 1 : 0, GridSpec.maxCells - g.left); g.up = cells(y, g.down == 0 ? 1 : 0, GridSpec.maxCells - g.down)
            } else {
                g.left = cells(-x, g.right == 0 ? 1 : 0, GridSpec.maxCells - g.right); g.down = cells(-y, g.up == 0 ? 1 : 0, GridSpec.maxCells - g.up)
            }
            document.sketch[id]?.definition = .grid(g)
            status.message = "\(g.columns) 列 × \(g.rows) 行"
            return
        }
        guard case .axes(var spec)? = sketch[id]?.definition else { return }
        let w = viewport.toWorld(p)
        var v = axis == 0 ? w.x : w.y
        if !snapPaused {
            let half = (axis == 0 ? AxesLayout.xStep(spec, scale: viewport.scale) : AxesLayout.yStep(spec, scale: viewport.scale)) / 2
            v = (v / half).rounded() * half
        }
        let gap = 20 / viewport.scale
        switch (axis, upper) {
        case (0, false): spec.xMin = min(v, spec.xMax - gap)
        case (0, true): spec.xMax = max(v, spec.xMin + gap)
        case (_, false): spec.yMin = min(v, spec.yMax - gap)
        case (_, true): spec.yMax = max(v, spec.yMin + gap)
        }
        document.sketch[id]?.definition = .axes(spec)
    }

    // MARK: - 松开与悬停

    func mouseUp(at p: CGPoint) {
        if pictureDrag != nil { pictureUp(p); return }
        if floatingAnglePrompt != nil { return }
        pendingExtend = nil
        defer {
            if !heldAnimations.isEmpty {
                let ids = heldAnimations.filter { sketch.contains($0) }
                heldAnimations = []
                if !ids.isEmpty {
                    if animationStart == nil { animationStart = document.sketch }
                    animating = ids
                    updateTimer()
                }
            }
        }
        if animating.isEmpty { endContinuousChange() }
        if rotating != nil, case .none = drag { finishDragRotation(); press = nil; return }
        if let id = deselectOnUp, press?.moved == false { selection.remove(id) }
        if let id = selectOnlyOnUp, press?.moved == false { selection = [id] }
        deselectOnUp = nil
        selectOnlyOnUp = nil
        press = nil
        switch drag {
        case .objects(_, let base, _, _):
            if let (id, t) = attach, document.sketch.contains(id),
               t.curves.allSatisfy({ document.sketch.contains($0) }) {
                var s = document.sketch
                s[id]?.definition = t.definition
                s.sortTopologically()
                document.sketch = s
                registerUndo(from: base, action: "附着点")
                let name = s[id]?.name ?? ""
                let names = t.curves.compactMap { s[$0]?.name }.joined(separator: " 与 ")
                status.message = t.curves.count == 2
                    ? "\(name) 现在是 \(names) 的交点；可在右侧“变为自由点”解除"
                    : "\(name) 已附着到 \(names)，只能沿它移动；可在右侧“变为自由点”解除"
            } else {
                registerUndo(from: base, action: "移动")
            }
        case .freeTransform(_, _, _, let base): endFreeTransformDrag(base: base)
        case .label(_, _, _, let base): registerUndo(from: base, action: "移动标注")
        case .slider(_, let base): registerUndo(from: base, action: "调整滑块")
        case .circleSize(_, _, _, _, let base):
            status.smartHint = nil
            registerUndo(from: base, action: "改变圆的大小")
        case .imageCorner(_, _, let base): registerUndo(from: base, action: "缩放图片")
        case .solidHandle(_, _, _, let base):
            status.smartHint = nil
            if document.sketch != base { registerUndo(from: base, action: "改变立体图形") }
        case .axisEnd(_, let axis, _, let base): registerUndo(from: base, action: axis == 2 ? "调整网格大小" : "调整坐标轴范围")
        case .axisText(_, _, _, _, let base): registerUndo(from: base, action: "移动坐标轴文字")
        case .inverse(_, _, let base, _): registerUndo(from: base, action: "移动")
        case .extend(_, _, _, _, _, let base):
            if document.sketch != base {
                registerUndo(from: base, action: "延长线段")
            } else {
                status.message = nil
            }
        case .inkDraw:
            if var stroke = activeInk {
                activeInk = nil
                let w = viewport.toWorld(p)
                if stroke.points.last.map({ viewport.toScreen($0).distance(to: p) >= 0.5 }) ?? true {
                    stroke.points.append(w)
                }
                let tol = 0.6 / max(viewport.scale, 1e-9)
                var pts = InkSpec.simplify(stroke.points, tolerance: tol)
                if pts.count == 2, pts[0].distance(to: pts[1]) <= tol {
                    pts = [pts[0]]
                }
                if !pts.isEmpty {
                    let spec = InkSpec(points: pts, highlighter: stroke.highlighter)
                    perform(stroke.highlighter ? "荧光笔批注" : "手写批注") {
                        $0.add(.ink(spec), style: stroke.style, label: LabelSpec(visible: false))
                    }
                }
            }
        case .inkErase(_, let base, let erased):
            if erased > 0 { registerUndo(from: base, action: "擦除手写批注") }
        case .buttonPress(let id, _, _, let base, let dragging):
            pressedButton = nil
            if dragging {
                registerUndo(from: base, action: "移动按钮")
            } else if let obj = sketch[id] {
                let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(id), viewport: viewport)
                if rect.insetBy(dx: -4, dy: -4).contains(p) {
                    drag = .none
                    triggerButton(id)
                }
            }
        default: break
        }
        drag = .none
        attach = nil
        marquee = nil
        guides = (nil, nil)
        lastSnapKey = nil
        refreshSmart()
        objectWillChange.send()
    }

    func mouseMoved(to p: CGPoint?) {
        if imageEdit != nil { mouseScreen = p; canvasChanged.send(); return }
        mouseScreen = p
        guard let p else {
            hover = nil
            status.coordinate = nil
            smart = nil
            status.smartHint = nil
            return
        }
        status.coordinate = viewport.toWorld(p)
        if freeTransform != nil { hover = nil; return }
        let kinds = tool.hoverKinds
        var h: UUID?
        if kinds?.isEmpty != true {
            h = hitTest(p, kinds: kinds)
            if h == nil && tool == .select { h = hitLabel(p) ?? axisText(at: p)?.id }
        }
        if h != hover { hover = h }
        updateFillPreview(at: p)
        updateTrimPreview(at: p)
        refreshSmart()
        if !pending.isEmpty || tool.isCustom { canvasChanged.send() }   // 刷新构造预览
        if tool == .ink && prefs.inkMode == .eraser { canvasChanged.send() }
    }

    /// 框选：框内的点 / 文本，所有父对象都被选中的对象，以及整个落在框里的图形。
    /// 最后一条用于没有父对象的图形（函数图像、参数曲线、方程画的圆锥曲线、立体图形、滑块），
    /// 和父对象被隐藏的图形。
    func objects(in rect: CGRect) -> Set<UUID> {
        let vp = viewport, g = geometry
        let lo = vp.toWorld(CGPoint(x: rect.minX, y: rect.minY)), hi = vp.toWorld(CGPoint(x: rect.maxX, y: rect.maxY))
        var result = Set<UUID>()
        for obj in sketch.objects where !obj.hidden || showHidden {
            if case .axisLine = obj.definition { continue }
            if obj.kind == .ink && !showInk { continue }
            guard let geo = g[obj.id] else { continue }
            if case .axes = geo {
                if case .axes(let spec) = obj.definition, let plan = AxesPlan.make(spec, style: obj.style, viewport: vp),
                   Self.encloses(rect, axes: plan, canvas: CGRect(origin: .zero, size: vp.size)) { result.insert(obj.id) }
                continue
            }
            if case .slider(let sg) = geo {
                let (p0, len) = SketchRenderer.sliderTrack(sg, vp)
                if rect.contains(p0), rect.contains(CGPoint(x: p0.x + len, y: p0.y)) { result.insert(obj.id) }
                continue
            }
            if case .button = geo {
                let r = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(obj.id), viewport: vp)
                if rect.contains(r) { result.insert(obj.id) }
                continue
            }
            let byParents = !obj.parents.isEmpty && obj.kind != .point && obj.parents.allSatisfy(result.contains)
            if byParents || Marquee.encloses(geo, lo: lo, hi: hi, viewLo: vp.worldMin, viewHi: vp.worldMax) {
                result.insert(obj.id)
            }
        }
        return result
    }

    /// 框住坐标轴：有限的两条轴线都在框里；无限延伸的框不全，看得见的部分有一半以上在框里就算（和函数图像一样）
    private static func encloses(_ rect: CGRect, axes plan: AxesPlan, canvas: CGRect) -> Bool {
        // 极坐标纸按可见外圆框选，不要求框住伸出去的箭头、角度和轴名。
        if let (o, r) = plan.circles.last {
            let dx = max(0, canvas.minX - o.x, o.x - canvas.maxX)
            let dy = max(0, canvas.minY - o.y, o.y - canvas.maxY)
            guard hypot(dx, dy) < r else { return false }
            let w = sqrt(r * r - dy * dy), h = sqrt(r * r - dx * dx)
            let visible = CGRect(x: o.x - w, y: o.y - h, width: 2 * w, height: 2 * h).intersection(canvas)
            return !visible.isEmpty && rect.insetBy(dx: -5, dy: -5).contains(visible)
        }
        guard !plan.axes.isEmpty else { return false }
        if plan.frame != nil { return plan.axes.allSatisfy { rect.contains($0.a) && rect.contains($0.b) } }
        let box = LabelLayout.Box(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height)
        let total = plan.axes.reduce(0) { $0 + Double($1.a.distance(to: $1.b)) }
        return plan.axes.reduce(0) { $0 + box.length(of: $1.a.vec, $1.b.vec) } >= total * 0.5
    }

    var isDragging: Bool {
        if case .none = drag { return false }
        return true
    }
}
