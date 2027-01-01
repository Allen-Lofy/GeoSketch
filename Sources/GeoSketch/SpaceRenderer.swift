import AppKit
import GeoKernel

/// 三维画板的绘制（屏幕、PNG、PDF、SVG、网页共用）。视觉约定见 docs/3D第一阶段设计.md 第 5.2 节：
/// 白底；坐标轴墨色细线带箭头；xOy 网格浅灰；看不见的线画虚线；面浅色半透明；
/// 点是实心圆点，被挡住的点画成空心；选中、悬停和二维一样用蓝色高亮。
@MainActor
struct SpaceRenderer {
    var scene: SpaceScene
    var geometry: [UUID: SpaceGeometry]
    var plan: SpacePlan
    var size: CGSize
    var selection: Set<UUID> = []
    var hover: UUID? = nil
    /// 没画圆点、但现在能拖的端点：画成小空心圆
    var handles: Set<UUID> = []
    /// 平面的角能不能拖（选择工具时）
    var resizable = false
    /// 动态标注 {{…}} 的求值环境
    var context: EvalContext = EvalContext()
    /// 导出时不画选中、悬停高亮
    var forExport = false
    /// 标注上一帧的方向：转动、拖动时标注不会来回换边
    var memory: LabelMemory? = nil

    final class LabelMemory { var directions: [UUID: Vec2] = [:] }

    static let accent = SketchRenderer.accent
    static let axisColor = RGBA.ink
    /// 坐标轴的粗细，轴名、刻度数字的字号
    static let axisWidth = 1.5, nameSize = 18.0, tickSize = 13.0
    static let gridColor = RGBA(0.45, 0.47, 0.52)

    /// 有曲面时换成格子大一倍的，TikZ 代码短得多
    func coarse() -> SpaceRenderer {
        guard geometry.values.contains(where: { if case .surface = $0 { return true }; return false }) else { return self }
        var r = self
        r.geometry = geometry.mapValues { if case .surface(let s) = $0 { return .surface(s.coarse()) }; return $0 }
        r.plan = SpacePlan.build(scene, r.geometry, scene.view, size, axes: plan.axes)
        return r
    }

    private var objects: [UUID: SpaceObject] {
        Dictionary(scene.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func draw(in ctx: some DrawingSurface) {
        let objs = objects
        let labels = labelOrigins()
        if scene.axes.showGrid { drawGrid(in: ctx) }
        drawFaces(objs, in: ctx)
        drawLines(objs, visible: false, in: ctx)
        drawLines(objs, visible: true, in: ctx)
        drawArrows(objs, labels, in: ctx)
        if scene.axes.showAxes { drawAxisDecorations(labels, in: ctx) }
        if !forExport { drawCorners(objs, in: ctx) }
        drawPoints(objs, in: ctx)
        drawLabels(objs, labels, in: ctx)
    }

    // MARK: 标注的位置

    static let originLabel = UUID()
    static let axisLabels = [UUID(), UUID(), UUID()]
    static let axisNames = ["x", "y", "z"]

    /// 坐标系对象的轴名（x/y/z）对应的稳定标注编号
    static func arrowLabelID(_ id: UUID, _ label: String) -> UUID {
        var u = id.uuid
        let tag: UInt8 = label == "x" ? 0x58 : label == "y" ? 0x59 : 0x5A
        u.15 ^= tag
        return UUID(uuid: u)
    }

    private func labelItem(_ o: SpaceObject) -> LatexRenderer.Item {
        let latex = DynamicText.substitute(o.label.text.flatMap { $0.isEmpty ? nil : $0 } ?? o.name, context: context)
        return LatexRenderer.shared.item(latex, size: o.label.fontSize, color: o.label.color ?? SketchRenderer.labelDefault)
    }
    private static func axisItem(_ name: String) -> LatexRenderer.Item {
        LatexRenderer.shared.item(name, size: name == "O" ? 17 : nameSize, color: axisColor)
    }
    private static let axisVectors = [Vec3.unitX, .unitY, .unitZ]

    /// 三条轴的末端和屏幕方向；正对着屏幕的轴（俯视时的 z 轴）没有方向
    func axisTips() -> [(tip: CGPoint, dir: Vec2?)] {
        let o = scene.view.project(.zero, in: size).point
        return zip(Self.axisVectors, [plan.axes.max.x, plan.axes.max.y, plan.axes.max.z]).map { v, length in
            let tip = scene.view.project(v * length, in: size).point
            let d = tip.vec - o.vec
            return (tip, d.length > 18 ? d.normalized : nil)     // 太短时箭头和 O 会叠在一起
        }
    }

    /// 每个标注左下角的位置，包括原点 O 和轴名：避开线、点和别的标注（和二维画板同一套避让）
    func labelOrigins() -> [UUID: CGPoint] {
        var ob = LabelLayout.Obstacles(view: .init(x: 0, y: 0, w: size.width, h: size.height))
        for line in plan.lines {
            let axis = line.id == nil
            for s in line.segments { ob.segments.append(.init(s.a.vec, s.b.vec, weight: axis ? 0.6 : 1)) }
        }
        let objs = objects
        for p in plan.points where objs[p.id]?.style.showDot == true {
            ob.dots.append((p.position.vec, objs[p.id]!.style.pointSize))
        }
        var result: [UUID: CGPoint] = [:]
        var requests: [LabelLayout.Request] = []
        // 手动摆的标注、文字先占位置。按对象顺序安排，结果才稳定
        for o in scene.objects where o.label.visible {
            guard let anchor = plan.labels[o.id] else { continue }
            let s = labelItem(o).size
            if o.label.auto, o.definition.kind != .text {
                let point = o.definition.kind == .point
                var r = LabelLayout.Request(id: o.id, anchor: anchor.vec, size: Vec2(s.width, s.height),
                                            gap: point ? (o.style.showDot ? o.style.pointSize + 1 : 2) : 4)
                if point { r.clearance = 3; r.margin = 2 }
                if case .angle(let k)? = geometry[o.id] {
                    // 度数写在角平分线方向
                    let v = scene.view.project(k.vertex, in: size).point.vec
                    let d = scene.view.project(k.vertex + k.bisector, in: size).point.vec - v
                    if d.length > 1 { r.direction = d.normalized }
                    r.gap = 2
                }
                if case .planePatch(let s) = o.definition {
                    // α 写在这个角的里面：沿角平分线往里
                    let c = s.corners.map { scene.view.project($0, in: size).point.vec }
                    if let i = c.indices.min(by: { (c[$0] - anchor.vec).length < (c[$1] - anchor.vec).length }) {
                        let a = c[(i + 1) % 4] - c[i], b = c[(i + 3) % 4] - c[i]
                        if a.length > 1, b.length > 1 {
                            let d = a.normalized + b.normalized
                            if d.length > 0.1 { r.direction = d.normalized }
                        }
                    }
                    r.gap = 15
                }
                r.previous = memory?.directions[o.id]
                requests.append(r)
            } else {
                // 文本对象的锚点是左上角；其余对象的锚点在标注左下角（已经加上了偏移）
                let q = o.definition.kind == .text ? CGPoint(x: anchor.x, y: anchor.y - s.height) : anchor
                result[o.id] = q
                ob.boxes.append(.init(x: q.x, y: q.y, w: s.width, h: s.height))
            }
        }
        for t in ticks() { ob.boxes.append(.init(x: t.origin.x, y: t.origin.y, w: t.item.size.width, h: t.item.size.height)) }
        // 坐标系对象（SpaceFrame）的 x、y、z 轴名
        for a in plan.arrows {
            guard let id = a.id, let name = a.label else { continue }
            let color = objs[id]?.style.color ?? Self.axisColor
            let s = LatexRenderer.shared.item(name, size: Self.nameSize, color: color).size
            var r = LabelLayout.Request(id: Self.arrowLabelID(id, name), anchor: a.tip.vec, size: Vec2(s.width, s.height), gap: 3)
            r.prefer = (a.direction + Vec2(-a.direction.y, a.direction.x) * 0.7).normalized
            requests.append(r)
        }
        if scene.axes.showAxes {
            let tips = axisTips()
            for (i, t) in tips.enumerated() {
                guard let d = t.dir else { continue }
                let s = Self.axisItem(Self.axisNames[i]).size
                // 轴名放在箭头外侧，稍微偏开轴线
                var r = LabelLayout.Request(id: Self.axisLabels[i], anchor: t.tip.vec, size: Vec2(s.width, s.height), gap: 3)
                r.prefer = (d + Vec2(-d.y, d.x) * 0.7).normalized
                requests.append(r)
            }
            // 已经有一个显示名字的点在原点上时，不再写 O
            let origin = scene.view.project(.zero, in: size).point
            let taken = scene.objects.contains { o in
                o.label.visible && !o.hidden && o.definition.kind == .point && (geometry[o.id]?.asPoint?.length ?? 1) < 1e-9
            }
            if !taken {
                let s = Self.axisItem("O").size
                var r = LabelLayout.Request(id: Self.originLabel, anchor: origin.vec, size: Vec2(s.width, s.height), gap: 3)
                r.margin = 2
                r.prefer = Self.originDirection(tips.compactMap(\.dir))
                r.previous = memory?.directions[Self.originLabel]
                requests.append(r)
            }
        }
        var dirs = memory?.directions ?? [:]
        for (id, p) in LabelLayout.place(requests, around: ob, directions: &dirs) { result[id] = CGPoint(p) }
        memory?.directions = dirs
        return result
    }

    /// 每个标注的中心（TikZ 用：正文字体的宽度和这里不同，按中心放最不容易碰到线）
    func labelCenters() -> [UUID: CGPoint] {
        let objs = objects
        var arrowLabels: [UUID: (String, RGBA)] = [:]
        for a in plan.arrows {
            if let id = a.id, let name = a.label {
                arrowLabels[Self.arrowLabelID(id, name)] = (name, objs[id]?.style.color ?? Self.axisColor)
            }
        }
        return Dictionary(uniqueKeysWithValues: labelOrigins().map { id, p in
            let size: CGSize
            if let o = objs[id] { size = labelItem(o).size }
            else if let (name, c) = arrowLabels[id] { size = LatexRenderer.shared.item(name, size: Self.nameSize, color: c).size }
            else { size = Self.axisItem(Self.axisLabels.firstIndex(of: id).map { Self.axisNames[$0] } ?? "O").size }
            return (id, CGPoint(x: p.x + size.width / 2, y: p.y + size.height / 2))
        })
    }

    /// O 放在坐标轴之间最大的空隙里；几个空隙差不多大时取靠左的（课本习惯）
    private static func originDirection(_ axes: [Vec2]) -> Vec2? {
        let angles = axes.map { atan2($0.y, $0.x) }.sorted()
        guard angles.count > 1 else { return nil }
        let gaps = angles.indices.map { i -> (size: Double, dir: Vec2) in
            let next = i + 1 < angles.count ? angles[i + 1] : angles[0] + 2 * .pi
            let mid = (angles[i] + next) / 2
            return (next - angles[i], Vec2(cos(mid), sin(mid)))
        }
        let best = gaps.map(\.size).max()!
        return gaps.filter { $0.size > best - 0.15 }.min { $0.dir.x < $1.dir.x }?.dir
    }

    // MARK: 网格

    /// xOy 平面上的网格：比坐标轴略浅的参考，间距取刻度间距（太密时加倍）
    private func drawGrid(in ctx: some DrawingSurface) {
        let g = plan.axes.grid, n = plan.axes.min, m = plan.axes.max
        var step = max(scene.axes.tickStep, 1e-6)
        while 2 * g / step > 40 { step *= 2 }
        let view = scene.view
        func p(_ x: Double, _ y: Double) -> CGPoint { view.project(Vec3(x, y, 0), in: size).point }
        ctx.saveGState()
        ctx.setStrokeColor(Self.gridColor.withAlpha(0.16))
        ctx.setLineWidth(0.6)
        ctx.setLineDash(phase: 0, lengths: [])
        // 坐标轴那两条线在画了轴的一段不重复画
        func line(_ from: Double, _ to: Double, _ at: (Double) -> CGPoint) {
            if to - from > 1e-9 { ctx.move(to: at(from)); ctx.addLine(to: at(to)) }
        }
        let count = Int(limited: (g / step + 1e-9).rounded(.down), 1e4)
        for i in -count...count {
            let t = Double(i) * step
            if i == 0, scene.axes.showAxes {
                line(-g, n.x) { p($0, 0) }; line(m.x, g) { p($0, 0) }
                line(-g, n.y) { p(0, $0) }; line(m.y, g) { p(0, $0) }
            } else {
                line(-g, g) { p($0, t) }
                line(-g, g) { p(t, $0) }
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: 面

    private func drawFaces(_ objs: [UUID: SpaceObject], in ctx: some DrawingSurface) {
        for f in plan.faces {
            guard let o = objs[f.id], f.points.count >= 3 else { continue }
            let selected = !forExport && selection.contains(o.id)
            let hovered = !forExport && hover == o.id
            if let shade = f.shade {
                drawSurfaceCell(f, o, shade: shade, tint: selected ? 0.35 : hovered ? 0.15 : 0, in: ctx)
                continue
            }
            // 立体的每个面都画一遍会让前后叠起来的地方变深，所以立体的面淡一些
            var alpha = o.style.fillOpacity * (o.definition.kind == .solid ? 0.55 : 1)
            if selected { alpha += 0.08 } else if hovered { alpha += 0.04 }
            guard alpha > 0.001 else { continue }
            ctx.beginPath()
            ctx.addLines(between: f.points)
            ctx.closePath()
            ctx.setFillColor(o.style.color.withAlpha(min(alpha, 0.9)))
            ctx.fillPath(using: .winding)
        }
    }

    /// 曲面的颜色：对象颜色冲淡，朝着光的地方更浅
    static func surfaceColor(_ c: RGBA, shade: Double) -> RGBA {
        let k = 0.62 - 0.42 * shade
        func mix(_ v: Double) -> Double { 1 - (1 - v) * k }
        return RGBA(mix(c.r), mix(c.g), mix(c.b))
    }
    /// 网格线用对象颜色加深一点
    static func meshColor(_ c: RGBA) -> RGBA { RGBA(c.r * 0.7, c.g * 0.7, c.b * 0.7, 0.6) }
    static func meshWidth(_ st: Style, rim: Bool) -> Double { rim ? st.lineWidth : max(0.35, st.lineWidth * 0.4) }

    private func drawSurfaceCell(_ f: SpacePlan.Face, _ o: SpaceObject, shade: Double, tint: Double, in ctx: some DrawingSurface) {
        let a = o.style.fillOpacity
        if a > 0.001 {
            var c = Self.surfaceColor(o.style.color, shade: shade)
            c = RGBA(c.r + (Self.accent.r - c.r) * tint, c.g + (Self.accent.g - c.g) * tint, c.b + (Self.accent.b - c.b) * tint)
            ctx.beginPath()
            ctx.addLines(between: f.points)
            ctx.closePath()
            ctx.setFillColor(c.withAlpha(a))
            ctx.fillPath(using: .winding)
            if a > 0.6 {
                // 相邻两格之间的抗锯齿会露出一条白缝，用同色细线盖住
                ctx.beginPath()
                ctx.addLines(between: f.points)
                ctx.closePath()
                ctx.setStrokeColor(c.withAlpha(a * a))
                ctx.setLineWidth(0.6)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.strokePath()
            }
        }
        guard o.style.lineWidth > 0 else { return }
        ctx.setLineCap(.round)
        for l in f.lines {
            ctx.move(to: f.points[l.start])
            ctx.addLine(to: f.points[(l.start + 1) % f.points.count])
            ctx.setStrokeColor(l.rim ? o.style.color.cgColor : Self.meshColor(o.style.color).cgColor)
            ctx.setLineWidth(Self.meshWidth(o.style, rim: l.rim))
            ctx.strokePath()
        }
    }

    // MARK: 线

    private func lineStyle(_ line: SpacePlan.Line, _ objs: [UUID: SpaceObject]) -> Style? {
        if let id = line.id, let o = objs[id] {
            var st = o.style
            // 平面、多边形的边框比线细一点，和二维的多边形一致
            if case .boundary = line.source, o.definition.kind == .polygon { st.lineWidth = max(0.8, st.lineWidth * 0.8) }
            if line.source == .helper { st.lineWidth *= 0.8 }
            return st
        }
        if case .axis = line.source { return Style(color: Self.axisColor, lineWidth: Self.axisWidth) }
        return nil
    }

    private func drawLines(_ objs: [UUID: SpaceObject], visible: Bool, in ctx: some DrawingSurface) {
        if !visible && !scene.axes.dashHidden && forExport { return }
        for (line, seen, behind) in plan.strokes(geometry) {
            guard let st = lineStyle(line, objs), st.lineWidth > 0 else { continue }
            let chains = visible ? seen : behind
            guard !chains.isEmpty else { continue }
            let id = line.id
            let selected = !forExport && id.map(selection.contains) == true
            let hovered = !forExport && id != nil && hover == id
            let path = CGMutablePath()
            for c in chains { path.move(to: c[0]); for q in c.dropFirst() { path.addLine(to: q) } }
            if selected || hovered {
                ctx.addPath(path)
                ctx.setStrokeColor(Self.accent.withAlpha(selected ? 0.35 : 0.18))
                ctx.setLineWidth(st.lineWidth + 7)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setLineCap(.round)
                ctx.strokePath()
            }
            // 看不见的部分：按设置画虚线，或者不画（不画时只在选中、悬停时淡淡地画出来，方便找）
            if !visible && !scene.axes.dashHidden && !(selected || hovered) { continue }
            ctx.addPath(path)
            ctx.setLineCap(.round)
            if visible {
                ctx.setStrokeColor(st.color.cgColor)
                ctx.setLineWidth(st.lineWidth)
                SketchRenderer.applyDash(st.dash, width: st.lineWidth, ctx)
            } else {
                ctx.setStrokeColor(st.color.withAlpha(scene.axes.dashHidden ? 1 : 0.35))
                ctx.setLineWidth(max(0.5, st.lineWidth * 0.85))
                SketchRenderer.applyDash(.dashed, width: st.lineWidth, ctx)
            }
            ctx.strokePath()
        }
        ctx.setLineDash(phase: 0, lengths: [])
    }

    /// 向量与坐标系对象的箭头及轴名
    private func drawArrows(_ objs: [UUID: SpaceObject], _ labels: [UUID: CGPoint], in ctx: some DrawingSurface) {
        for a in plan.arrows {
            guard let id = a.id, let o = objs[id] else { continue }
            let color = o.style.color
            let tip = a.tip, d = a.direction, n = CGPoint(x: -d.y, y: d.x)
            let scale = a.label == nil ? CGFloat(o.style.arrowSize) : 1
            let L: CGFloat = 9 * scale, W: CGFloat = 3.6 * scale
            ctx.beginPath()
            ctx.move(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x - d.x * L + n.x * W, y: tip.y - d.y * L + n.y * W))
            ctx.addLine(to: CGPoint(x: tip.x - d.x * L - n.x * W, y: tip.y - d.y * L - n.y * W))
            ctx.closePath()
            ctx.setFillColor(color.cgColor)
            ctx.fillPath(using: .winding)
            if let name = a.label, let p = labels[Self.arrowLabelID(id, name)] {
                LatexRenderer.shared.draw(LatexRenderer.shared.item(name, size: Self.nameSize, color: color), at: p, in: ctx)
            }
        }
    }

    // MARK: 坐标轴的箭头、轴名、刻度

    private func drawAxisDecorations(_ labels: [UUID: CGPoint], in ctx: some DrawingSurface) {
        for t in axisTips() {
            // 轴伸出画布时线裁在边上，箭头也不画
            guard let d = t.dir, CGRect(origin: .zero, size: size).insetBy(dx: -2, dy: -2).contains(t.tip) else { continue }
            let tip = t.tip, n = CGPoint(x: -d.y, y: d.x)
            let L: CGFloat = 9, W: CGFloat = 3.6
            ctx.beginPath()
            ctx.move(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x - d.x * L + n.x * W, y: tip.y - d.y * L + n.y * W))
            ctx.addLine(to: CGPoint(x: tip.x - d.x * L - n.x * W, y: tip.y - d.y * L - n.y * W))
            ctx.closePath()
            ctx.setFillColor(Self.axisColor.cgColor)
            ctx.fillPath(using: .winding)
        }
        for (id, name) in zip(Self.axisLabels + [Self.originLabel], Self.axisNames + ["O"]) {
            if let p = labels[id] { LatexRenderer.shared.draw(Self.axisItem(name), at: p, in: ctx) }
        }
        ctx.setStrokeColor(Self.axisColor.cgColor)
        ctx.setLineWidth(1.3)
        for t in ticks() {
            ctx.move(to: CGPoint(x: t.at.x - t.normal.x * 3, y: t.at.y - t.normal.y * 3))
            ctx.addLine(to: CGPoint(x: t.at.x + t.normal.x * 3, y: t.at.y + t.normal.y * 3))
            ctx.strokePath()
            LatexRenderer.shared.draw(t.item, at: t.origin, in: ctx)
        }
    }

    struct Tick { var at: CGPoint, normal: Vec2, text: String, item: LatexRenderer.Item, origin: CGPoint }

    /// 刻度短线（垂直于轴的屏幕方向）和数字的位置
    func ticks() -> [Tick] {
        let view = scene.view, step = scene.axes.tickStep
        guard scene.axes.showAxes, scene.axes.showTicks, step > 1e-6 else { return [] }
        var result: [Tick] = []
        for axis in Self.axisVectors {
            let lo = axis.dot(plan.axes.min), hi = axis.dot(plan.axes.max)
            let d = view.project(axis, in: size).point.vec - view.project(.zero, in: size).point.vec
            guard d.length > 4, (hi - lo) / step < 200 else { continue }
            let n = Vec2(-d.y, d.x).normalized
            var t = (lo / step).rounded(.up) * step
            while t <= hi - step * 0.5 {
                if abs(t) > 1e-9 {
                    let p = view.project(axis * t, in: size).point
                    let text = AxesLayoutFormat.format(t), item = LatexRenderer.shared.plain(text, size: Self.tickSize, color: Self.axisColor)
                    result.append(Tick(at: p, normal: n, text: text, item: item,
                                       origin: CGPoint(x: p.x - n.x * 11 - item.size.width / 2, y: p.y - n.y * 11 - item.size.height / 2)))
                }
                t += step
            }
        }
        return result
    }

    /// 指着或选中一块平面：四个角显出小方块，拖它改大小
    private func drawCorners(_ objs: [UUID: SpaceObject], in ctx: some DrawingSurface) {
        for id in selection.union(hover.map { [$0] } ?? []) {
            guard resizable, let o = objs[id], !o.locked, case .planePatch(let s) = o.definition else { continue }
            for q in s.corners {
                let c = scene.view.project(q, in: size).point, box = CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.addPath(CGPath(rect: box, transform: nil))
                ctx.setFillColor(.white)
                ctx.fillPath(using: .winding)
                ctx.addPath(CGPath(rect: box, transform: nil))
                ctx.setStrokeColor(Self.accent.cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokePath()
            }
        }
    }

    // MARK: 点

    private func drawPoints(_ objs: [UUID: SpaceObject], in ctx: some DrawingSurface) {
        // 远的先画，近的盖在上面
        for p in plan.points.sorted(by: { $0.depth < $1.depth }) {
            guard let o = objs[p.id] else { continue }
            let st = o.style
            let selected = !forExport && selection.contains(o.id)
            let hovered = !forExport && hover == o.id
            let r = st.pointSize + (hovered ? 1 : 0)
            let c = p.position
            if selected {
                ctx.setFillColor(Self.accent.withAlpha(0.35))
                ctx.fillEllipse(in: CGRect(x: c.x - r - 4, y: c.y - r - 4, width: 2 * r + 8, height: 2 * r + 8))
            }
            guard st.showDot || (!forExport && (handles.contains(o.id) || hovered)) else { continue }
            if !st.showDot {
                let h = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                ctx.setFillColor(.white)
                ctx.fillEllipse(in: h)
                ctx.setStrokeColor(Self.accent.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.strokeEllipse(in: h)
                continue
            }
            let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            if p.visible {
                ctx.setFillColor(st.color.cgColor)
                ctx.fillEllipse(in: rect)
                ctx.setStrokeColor(st.color.darker.cgColor)
            } else {
                // 被挡住的点画成空心（讲义惯例）
                ctx.setFillColor(.white)
                ctx.fillEllipse(in: rect)
                ctx.setStrokeColor(st.color.cgColor)
            }
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.strokeEllipse(in: rect)
        }
    }

    // MARK: 标注

    private func drawLabels(_ objs: [UUID: SpaceObject], _ labels: [UUID: CGPoint], in ctx: some DrawingSurface) {
        for o in scene.objects where o.label.visible {
            guard let origin = labels[o.id] else { continue }
            let item = labelItem(o), id = o.id
            let rect = CGRect(origin: origin, size: item.size)
            if !forExport, selection.contains(id) || hover == id, o.definition.kind == .text {
                let path = CGPath(roundedRect: rect.insetBy(dx: -3, dy: -2), cornerWidth: 4, cornerHeight: 4, transform: nil)
                ctx.addPath(path)
                ctx.setFillColor(Self.accent.withAlpha(selection.contains(id) ? 0.14 : 0.07))
                ctx.fillPath(using: .winding)
            }
            LatexRenderer.shared.draw(item, at: origin, in: ctx)
        }
    }
}

extension SpaceEditorModel {
    /// 画布上的一帧（Mac 和网页共用）：场景加上作图途中的预览、吸附参考线（临时对象画成淡蓝色虚线）
    func drawCanvas(in ctx: some DrawingSurface) {
        var scene = self.scene, geo = geometry
        let preview = self.preview, axes = plan.axes
        for g in preview {
            let id = UUID()
            var o = SpaceObject(id: id, name: "", definition: .point(x: "0", y: "0", z: "0"))
            // 预览的球、长方体也是透明的
            if Self.sphereTools.contains(tool), case .solid = g { o.definition = .circumsphere([]) }
            o.style = Style(color: SketchRenderer.accent, lineWidth: 1.2, dash: .dashed, pointSize: 3.5, fillOpacity: 0.08)
            o.label.visible = false
            scene.objects.append(o)
            geo[id] = g
        }
        // 坐标轴长度按真正的图形算，不随预览伸缩
        let plan = preview.isEmpty ? self.plan : SpacePlan.build(scene, geo, scene.view, viewSize, axes: axes)
        var r = SpaceRenderer(scene: scene, geometry: geo, plan: plan, size: viewSize)
        r.selection = highlighted
        r.hover = hover
        r.handles = handles
        r.resizable = tool == .select
        r.context = evalContext
        r.memory = labelMemory
        r.draw(in: ctx)
        drawSnapMark(in: ctx)
    }

    /// 吸住时：点外面一个圈，旁边一个小标签写吸到了什么
    private func drawSnapMark(in ctx: some DrawingSurface) {
        guard let mark = snapMark else { return }
        let c = view.project(mark.point, in: viewSize).point, accent = SketchRenderer.accent
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
        guard let hint = mark.hint else { return }
        let item = LatexRenderer.shared.plain(hint, size: 12, color: RGBA(1, 1, 1))
        let w = item.size.width + 14, h = item.size.height + 8
        // 放在右下方，不挡住正在画的线；靠边时翻到另一侧
        var box = CGRect(x: c.x + 14, y: c.y - 14 - h, width: w, height: h)
        if box.maxX > viewSize.width - 4 { box.origin.x = c.x - 14 - w }
        if box.minY < 4 { box.origin.y = c.y + 14 }
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.setFillColor(accent.cgColor)
        ctx.fillPath(using: .winding)
        LatexRenderer.shared.draw(item, at: CGPoint(x: box.minX + 7, y: box.minY + 4), in: ctx)
    }
}
