import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 变换

    func applyTransform(_ spec: TransformSpec) {
        let created = document.sketch.applyTransform(transformSources, spec)
        finishSession(tool.title, created: nil)
        selection = Set(created)
        transformSources = []
        status.message = created.isEmpty ? "没有可以变换的对象" : "已生成\(tool.title)后的图形（\(created.count) 个对象）"
    }

    func askMatrix() {
        guard !transformSources.isEmpty else { return }
        steps = []
        activeSheet = .matrix(sources: Array(transformSources))
    }

    func commitMatrix(_ m: MatrixSpec, sources: [UUID]) {
        var created: [UUID] = []
        perform("矩阵变换") { created = $0.applyTransform(Set(sources), .matrix(m)) }
        selection = Set(created)
        transformSources = []
        if tool == .matrix { tool = .select }
        if created.isEmpty { status.message = "没有可以变换的对象" }
    }

    /// 矩阵写得对不对；nil 为没有问题
    func matrixProblem(_ m: MatrixSpec) -> String? {
        var v: [Double] = []
        for t in m.entries {
            guard let e = try? ExprParser.parse(t) else { return t.trimmingCharacters(in: .whitespaces).isEmpty ? "每一格都要填" : "“\(t)”不是正确的表达式" }
            guard let x = try? e.evaluate(evalContext), x.isFinite else { return "“\(t)”算不出来（滑块、点的名字写对了吗？）" }
            v.append(x)
        }
        return abs(v[0] * v[3] - v[1] * v[2]) < 1e-12 ? "行列式为 0，图形会压成一条线" : nil
    }

    /// 改已有的像：同一次变换得到的几个像用的是同一个矩阵，一起改
    func editMatrix(_ id: UUID, _ m: MatrixSpec) {
        guard matrixProblem(m) == nil, case .transformed(_, .matrix(let old), _)? = sketch[id]?.definition else { return }
        let ids = sketch.objects.filter { if case .transformed(_, .matrix(old), _) = $0.definition { return true }; return false }.map(\.id)
        edit(Set(ids), action: "修改变换矩阵", coalesce: true) { o in
            if case .transformed(let s, .matrix, let k) = o.definition { o.definition = .transformed(source: s, transform: .matrix(m), kind: k) }
        }
    }

    /// 输入框、原地旋转和旋转角标记用同一次求值。保留表达式，让像随原角变化。
    struct RotationInput {
        let expression: String
        let degrees: Double?
        let error: String?
        var preview: String? {
            guard let degrees, Double(expression) == nil else { return nil }
            return "= \(AxesLayoutFormat.format(degrees, decimals: 3))°"
        }
    }

    func rotationInput(_ text: String) -> RotationInput {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "－", with: "-")
        // 允许从题面粘贴 90°−ang1；只接受数值后的度数符号，避免把 9°0 拼成 90。
        var expression = ""
        for i in t.indices {
            let c = t[i]
            if c == "°", expression.last?.isNumber == true {
                let next = t[t.index(after: i)...].first { !$0.isWhitespace }
                if next.map({ "+-−*/^)".contains($0) }) ?? true { continue }
            }
            expression.append(c)
        }
        guard let e = try? ExprParser.parse(expression) else {
            return RotationInput(expression: expression, degrees: nil, error: "请输入完整的角度表达式")
        }
        guard let deg = try? e.evaluate(evalContext), deg.isFinite else {
            return RotationInput(expression: expression, degrees: nil, error: "无法计算，请检查角标记或滑块的名字")
        }
        return RotationInput(expression: expression, degrees: deg, error: nil)
    }

    /// 只列出当前可引用的角，按钮上的度数与直接输入名字时一致。
    var rotationAngles: [(name: String, title: String)] {
        let vars = solved.variables
        return sketch.objects.reversed().compactMap { o in
            guard o.kind == .angle, !o.hidden, let d = vars[o.name],
                  (try? ExprParser.parse(o.name)) == .variable(o.name) else { return nil }
            return (o.name, "\(o.name) (\(AxesLayoutFormat.format(d, decimals: 3))°)")
        }
    }

    var rotationHint: String {
        "可输入滑块名或角标记名，例如 2a+30、90-ang1。" + (prefs.rotateKeepsOriginal
            ? "滑块或角度变化时，旋转后的图形会跟着变。" : "直接转动原图形，按当前角度计算一次。")
    }

    static func insertingAngle(_ name: String, into text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = t.last, "+-−－*/^(×÷".contains(last) { return t + name }
        return name
    }

    /// 旋转 / 位似：输入角度或位似比后生成像。旋转可以不保留原图形、自动标出旋转角
    func commitTransformParam(rotate: Bool, sources: [UUID], center: UUID, value: String) {
        let input = rotate ? rotationInput(value) : nil
        guard input?.error == nil else { return }
        let value = input?.expression ?? value
        if let deg = input?.degrees, !prefs.rotateKeepsOriginal {
            rotateInPlace(Set(sources), center: center, value: value, degrees: deg)
        } else {
            let spec: TransformSpec = rotate ? .rotate(center: center, angle: value) : .dilate(center: center, factor: value)
            var created: [UUID] = []
            perform(rotate ? "旋转" : "位似") { s in
                created = s.applyTransform(Set(sources), spec)
                if let deg = input?.degrees, prefs.rotateMarksAngle, !created.isEmpty {
                    markRotation(Set(sources), spec, center: center, value: value, degrees: deg, in: &s)
                }
            }
            selection = Set(created)
        }
        transformSources = []
        if rotate, tool == .rotate { tool = .select }
    }

    private func rotateInPlace(_ ids: Set<UUID>, center: UUID, value: String, degrees deg: Double) {
        guard let c = geometry[center]?.asPoint else { return }
        var left = Set<UUID>(), now = ids
        perform("旋转") { s in
            left = s.rotateInPlace(ids, about: c, radians: deg * .pi / 180)
            // 函数图像这类没有可动的点：作出转过之后的像，把原来的藏起来
            let images = left.filter { s[$0]?.kind == .function || s[$0]?.kind == .conic }
            let made = images.isEmpty ? [] : s.applyTransform(images, .rotate(center: center, angle: value))
            if !made.isEmpty {
                for id in images { s[id]?.hidden = true }
                now = ids.subtracting(images).union(made)
            }
        }
        selection = now
        status.message = "已旋转 \(AxesLayoutFormat.format(deg, decimals: 1))°"
    }

    /// 在中心处标出旋转角：取所选图形上的一个点和它的像
    private func markRotation(_ sources: Set<UUID>, _ spec: TransformSpec, center: UUID, value: String, degrees: Double, in s: inout Sketch) {
        let g = geometry
        guard let c = g[center]?.asPoint, abs(degrees) < 180, degrees != 0 else { return }
        let points = s.objects.filter { sources.contains($0.id) || s.ancestors(of: sources).contains($0.id) }
            .filter { $0.kind == .point && $0.id != center && (g[$0.id]?.asPoint?.distance(to: c) ?? 0) > 1e-9 }
        guard let a = points.first(where: { sources.contains($0.id) }) ?? points.first else { return }
        let def = Definition.transformed(source: a.id, transform: spec, kind: .point)
        let image = s.objects.first { $0.definition == def }?.id ?? {
            let used = Set(s.objects.map(\.name))
            var i = 1
            while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
            return s.add(def, name: "\(SmartSnap.helperPrefix)\(i)", label: LabelSpec(visible: false), hidden: true)
        }()
        let plain = Double(value.trimmingCharacters(in: .whitespaces)) != nil
        let text = plain ? "\(AxesLayoutFormat.format(abs(degrees), decimals: 1))^\\circ" : "{{abs(\(value)):0}}^\\circ"
        s.add(.angleMark(a: a.id, vertex: center, c: image, radius: 24),
              label: LabelSpec(text: text, visible: true, offset: .zero, fontSize: LabelSpec.angleSize, auto: prefs.labelAuto))
    }

    // MARK: 拖动旋转

    struct DragRotation: Equatable {
        var sources: Set<UUID>
        var center: UUID
        /// 按下时鼠标的方向；还没按下时为 nil
        var start: Double?
        var degrees = 0.0
    }

    func beginDragRotation(sources: [UUID], center: UUID) {
        tool = .select
        shownDegrees = 0
        rotating = DragRotation(sources: Set(sources), center: center)
        selection = Set(sources)
    }

    func cancelDragRotation() {
        rotating = nil
        status.smartHint = nil
    }

    private func direction(from center: UUID, to p: CGPoint) -> Double? {
        guard let c = geometry[center]?.asPoint else { return nil }
        let d = viewport.toWorld(p) - c
        return d.length * viewport.scale > 4 ? atan2(d.y, d.x) : nil
    }

    func updateDragRotation(to p: CGPoint) {
        guard var r = rotating, let t = direction(from: r.center, to: p) else { return }
        guard let start = r.start else { r.start = t; rotating = r; return }
        var d = (t - start) * 180 / .pi - r.degrees
        d -= (d / 360).rounded() * 360                       // 连续转，可以超过一圈
        var deg = r.degrees + d
        r.degrees = deg
        rotating = r
        if !snapPaused {
            let near = (deg / 15).rounded() * 15
            if abs(near - deg) < 3 { deg = near }
        }
        shownDegrees = (deg * 10).rounded() / 10
        status.smartHint = "旋转 \(AxesLayoutFormat.format(shownDegrees, decimals: 1))°，松手确定（按住 \(prefs.pauseKey.name) 不吸附到 15° 的倍数，Esc 取消）"
    }

    func finishDragRotation() {
        guard let r = rotating else { return }
        rotating = nil
        status.smartHint = nil
        guard r.start != nil, shownDegrees != 0 else { return }
        commitTransformParam(rotate: true, sources: Array(r.sources), center: r.center, value: AxesLayoutFormat.format(shownDegrees, decimals: 1))
    }

    /// 拖动旋转的预览：转过之后的图形
    var rotationPreview: (sketch: Sketch, ids: Set<UUID>)? {
        guard let r = rotating, r.start != nil, shownDegrees != 0 else { return nil }
        var s = sketch
        let ids = s.applyTransform(r.sources, .rotate(center: r.center, angle: "\(shownDegrees)"))
        return ids.isEmpty ? nil : (s, Set(ids))
    }

    // MARK: - n 等分点

    /// 所选的可以等分的对象：一条线段、圆弧、圆，或两个点
    var divideTarget: DivideTarget? {
        let objs = selectedObjects
        if objs.count == 2, objs.allSatisfy({ $0.kind == .point }) { return .points(objs[0].id, objs[1].id) }
        return objs.count == 1 ? divideTarget(of: objs[0]) : nil
    }

    func divideTarget(of o: GeoObject) -> DivideTarget? {
        switch geometry[o.id] {
        case .line(let l)? where l.kind.isFinite:
            if case .lineThrough(let a, let b, _) = o.definition { return .points(a, b) }
            return .curve(o.id)
        case .arc?, .circle?: return .curve(o.id)
        default: return nil
        }
    }

    func isCircle(_ t: DivideTarget) -> Bool {
        if case .curve(let id) = t, case .circle? = geometry[id] { return true }
        return false
    }

    /// only：只作第几个；nil 为全部
    func divide(_ t: DivideTarget, into n: Int, only: Int? = nil) {
        guard n >= 2, n <= 200 else { return }
        var defs: [Definition] = []
        switch t {
        case .points(let a, let b):
            defs = (1..<n).map { n == 2 ? .midpoint(a: a, b: b) : .divisionPoint(a: a, b: b, n: n, index: $0) }
        case .curve(let id):
            var from: UUID?
            switch sketch[id]?.definition {
            case .circle(_, let p)?: from = p
            case .circle3(let a, _, _)?: from = a
            default: break
            }
            // 圆：起点已经有点了就不重复作
            let first = isCircle(t) ? (from == nil ? 0 : 1) : 1
            defs = (first..<n).map { .curveDivision(curve: id, n: n, index: $0, from: from) }
        }
        if let k = only {
            defs = defs.filter {
                switch $0 {
                case .divisionPoint(_, _, _, let i), .curveDivision(_, _, let i, _): return i == k
                default: return k == 1
                }
            }
        }
        var ids: [UUID] = []
        perform("\(n) 等分点") { s in
            for d in defs { ids.append(s.objects.first { $0.definition == d && !$0.hidden }?.id ?? s.add(d)) }
        }
        selection = Set(ids)
        status.message = ids.isEmpty ? "没有第 \(only ?? 0) 个等分点" : "已作 \(ids.count) 个 \(n) 等分点"
    }

    // MARK: - 极坐标

    /// 定长线段。没给方向：和 GeoGebra 一样，终点在以起点为圆心、长度为半径的（隐藏）圆上，拖动时绕起点转动、长度不变；
    /// 给了方向（度，表达式）：终点用极坐标定在起点的这个方向上，长度、方向都固定（跟着起点走）
    func commitFixedSegment(start a: UUID, length: String, direction: String?) {
        var seg: UUID?
        let dir = direction?.trimmingCharacters(in: .whitespaces)
        perform("定长线段") { s in
            let b: UUID
            if let dir, !dir.isEmpty {
                b = s.add(.polarPoint(origin: a, r: length, angle: dir))
            } else {
                let c = s.add(.circleRadius(center: a, radius: length), hidden: true)
                b = s.add(.pointOnCircle(circle: c, angle: 0))
            }
            seg = s.add(.lineThrough(a: a, b: b, kind: .segment))
        }
        if let seg { selection = [seg] }
    }

    /// 改极坐标点的长度 / 方向（表达式）
    func editPolarPoint(_ id: UUID, r: String?, angle: String?) {
        guard r.map(evaluates) ?? true, angle.map(evaluates) ?? true else { return }
        edit([id], action: "修改极坐标", coalesce: true) { o in
            guard case .polarPoint(let origin, let r0, let a0) = o.definition else { return }
            o.definition = .polarPoint(origin: origin, r: r ?? r0, angle: angle ?? a0)
        }
    }

    /// 属性栏里点的坐标：由式子决定的点显示式子，其余显示现在的数
    func coordinateText(_ id: UUID, axis: Int) -> String {
        if case .computedPoint(let x, let y)? = sketch[id]?.definition { return axis == 0 ? x : y }
        guard let p = geometry[id]?.asPoint else { return "" }
        return AxesLayoutFormat.format(axis == 0 ? p.x : p.y, decimals: 4)
    }

    /// 在属性栏里改点的一个坐标。自由点写了滑块或 x(A) 这样的式子，就变成由式子决定的点；两个坐标都写回数字又变回自由点
    func setCoordinate(_ id: UUID, axis: Int, _ text: String) {
        guard evaluates(text), let e = try? ExprParser.parse(text), let v = try? e.evaluate(evalContext) else { return }
        func fixed(_ s: String) -> Double? { (try? ExprParser.parse(s)).flatMap { try? $0.evaluate(EvalContext()) } }
        switch sketch[id]?.definition {
        case .freePoint(let x, let y)?:
            edit([id], action: "修改坐标", coalesce: true) { o in
                if e.dependsOnBoard {
                    let other = AxesLayoutFormat.format(axis == 0 ? y : x, decimals: 6)
                    o.definition = axis == 0 ? .computedPoint(x: text, y: other) : .computedPoint(x: other, y: text)
                } else { o.definition = axis == 0 ? .freePoint(x: v, y: y) : .freePoint(x: x, y: v) }
            }
        case .computedPoint(let x, let y)?:
            let (nx, ny) = axis == 0 ? (text, y) : (x, text)
            edit([id], action: "修改坐标", coalesce: true) { o in
                if let a = fixed(nx), let b = fixed(ny) { o.definition = .freePoint(x: a, y: b) } else { o.definition = .computedPoint(x: nx, y: ny) }
            }
        default: _ = setPointCoordinate(id, axis: axis, value: v)
        }
    }

    /// 给所选图形设显示条件；写空去掉。用不了时返回原因，画板不变
    func setCondition(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces), ids = selection
        if !t.isEmpty, let why = ShowCondition.problem(t, in: evalContext) { return why }
        perform("显示条件", group: "显示条件" + ids.map(\.uuidString).sorted().joined()) { s in
            for id in ids where s[id]?.showWhen?.text != (t.isEmpty ? nil : t) { s.setCondition(t.isEmpty ? nil : t, for: id) }
        }
        return nil
    }
    /// 所选图形的显示条件（不一样时为空）
    var conditionText: String {
        let all = Set(selectedObjects.map { $0.showWhen?.text ?? "" })
        return all.count == 1 ? all.first! : ""
    }
    static let conditionHelp = "条件成立时才显示，例如 a > 1、0 < k <= 3、dist(A,B) < 2。几个条件用“且”“或”连起来。"

    /// 自由点相对原点的极坐标 (r, θ°)
    func polarCoordinates(of id: UUID) -> (r: Double, degrees: Double)? {
        guard let p = geometry[id]?.asPoint else { return nil }
        var deg = atan2(p.y, p.x) * 180 / .pi
        if deg < 0 { deg += 360 }
        return (p.length, deg)
    }

    /// 按极坐标把自由点放到 (r cos θ, r sin θ)
    func setPolar(_ id: UUID, r: Double, degrees: Double) {
        guard r.isFinite, degrees.isFinite, case .freePoint? = sketch[id]?.definition else { return }
        let a = degrees * .pi / 180
        edit([id], action: "极坐标", coalesce: true) { $0.definition = .freePoint(x: r * cos(a), y: r * sin(a)) }
    }

    // MARK: - 坐标系按钮

    /// 有坐标系就显示 / 隐藏它，没有就插入一个（菜单和右键里的“坐标系”）
    func toggleAxes() {
        if let ax = sketch.objects.first(where: { $0.kind == .axes }) {
            let hide = !ax.hidden
            perform(hide ? "隐藏坐标系" : "显示坐标系") { s in s[ax.id]?.hidden = hide }
            status.message = hide ? "坐标系已隐藏；再点一次显示" : "坐标系已显示"
        } else if let objs = try? ConstructionScript.parse("ax = axes()") {
            insertTemplate(SketchTemplate(name: "坐标系", category: "坐标系", objects: objs, view: nil))
            status.message = "已插入坐标系；网格、刻度、范围在右侧属性里改，再点一次隐藏"
        }
    }

    var hasVisibleAxes: Bool { sketch.objects.contains { $0.kind == .axes && !$0.hidden } }

    /// 画板属性里的两个开关：坐标轴、网格，各管各的
    var showsBoardAxes: Bool { visibleAxesSpec.map { $0.showXAxis || $0.showYAxis } ?? false }
    var showsBoardGrid: Bool { visibleAxesSpec?.showGrid ?? false }
    private var visibleAxesSpec: AxesSpec? {
        guard let o = sketch.objects.first(where: { $0.kind == .axes }), !o.hidden, case .axes(let s) = o.definition else { return nil }
        return s
    }

    func setBoardAxes(_ on: Bool) {
        guard on != showsBoardAxes else { return }
        guard let ax = sketch.objects.first(where: { $0.kind == .axes }) else {
            toggleAxes()
            selection = []   // 插入后会选中它；开关在画板属性里，别跳走
            return
        }
        perform(on ? "显示坐标轴" : "隐藏坐标轴") { s in
            guard case .axes(var spec)? = s[ax.id]?.definition else { return }
            if on {
                if !spec.showXAxis, !spec.showYAxis { spec.showXAxis = true; spec.showYAxis = true }
                s[ax.id]?.hidden = false
            } else if spec.showGrid {
                spec.showXAxis = false; spec.showYAxis = false
            } else {
                s[ax.id]?.hidden = true   // 网格也没开：整个藏起来，只开着一根轴的下次还是那一根
            }
            s[ax.id]?.definition = .axes(spec)
        }
    }

    func setBoardGrid(_ on: Bool) {
        guard on != showsBoardGrid else { return }
        guard let ax = sketch.objects.first(where: { $0.kind == .axes }) else {
            guard var objs = try? ConstructionScript.parse("ax = axes()") else { return }
            for i in objs.indices { objs[i].definition.axesPart?.showXAxis = false; objs[i].definition.axesPart?.showYAxis = false; objs[i].definition.axesPart?.showGrid = true }
            insertTemplate(SketchTemplate(name: "网格", category: "坐标系", objects: objs, view: nil))
            selection = []
            return
        }
        perform(on ? "显示网格" : "隐藏网格") { s in
            guard case .axes(var spec)? = s[ax.id]?.definition else { return }
            spec.showGrid = on
            if on, ax.hidden { spec.showXAxis = false; spec.showYAxis = false }
            s[ax.id]?.hidden = on ? false : !(spec.showXAxis || spec.showYAxis)
            s[ax.id]?.definition = .axes(spec)
        }
    }

    // MARK: - 定角：弧度、用已有的角

    /// 弧度写的角度换成度的表达式（存进构造的都是度）
    static func degreesExpression(_ text: String, radians: Bool) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        return radians ? "(\(t))*180/pi" : t
    }

    /// 反过来：认出 degreesExpression 写的弧度，重新打开时还原成弧度显示
    static func splitRadians(_ s: String) -> (text: String, radians: Bool) {
        let suffix = ")*180/pi"
        guard s.hasPrefix("("), s.hasSuffix(suffix), s.count > suffix.count + 1 else { return (s, false) }
        let inner = String(s.dropFirst().dropLast(suffix.count))
        // 括号要配对：(a)*(b)*180/pi 这种不是
        var depth = 0
        for c in inner { if c == "(" { depth += 1 } else if c == ")" { depth -= 1; if depth < 0 { return (s, false) } } }
        return depth == 0 ? (inner, true) : (s, false)
    }

    /// 画板里已有的角（角标记），定角时可以直接拿来用
    struct KnownAngle: Identifiable, Hashable {
        let a: UUID, vertex: UUID, c: UUID
        let title: String
        let degrees: Double
        var id: String { "\(a)-\(vertex)-\(c)" }
    }

    func knownAngles(excluding vertex: UUID? = nil) -> [KnownAngle] {
        var out: [KnownAngle] = []
        for o in sketch.objects.reversed() where !o.hidden {
            guard case .angleMark(let a, let v, let c, _) = o.definition, let pa = geometry[a]?.asPoint,
                  let pv = geometry[v]?.asPoint, let pc = geometry[c]?.asPoint else { continue }
            let u = pa - pv, w = pc - pv
            guard u.length > 0, w.length > 0 else { continue }
            let deg = atan2(abs(u.cross(w)), u.dot(w)) * 180 / .pi
            let names = [a, v, c].map { sketch[$0]?.name ?? "?" }
            out.append(KnownAngle(a: a, vertex: v, c: c, title: "∠" + names.joined(), degrees: deg))
            if out.count >= 8 { break }
        }
        return out
    }

    /// 定角：A 绕顶点 V 转过已有的 ∠PQR，原来的角变，新角跟着变
    func commitCopiedAngle(side a: UUID, vertex v: UUID, from k: KnownAngle, clockwise: Bool) {
        // [改动] 新角不再生成角度标记，只选中新点
        var newPoint: UUID?
        perform("作等角") { s in
            let want = (s[a]?.name ?? "A") + "'"
            let name = s.objects.contains { $0.name == want } ? s.nextName(for: .point) : want
            let a2 = s.add(.transformed(source: a, transform: .rotateByAngle(center: v, a: k.a, vertex: k.vertex, c: k.c, clockwise: clockwise), kind: .point),
                           name: name, style: Style.default(for: .freePoint(x: 0, y: 0)))
            let hasSide = s.objects.contains {
                if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([a, v]) }
                return false
            }
            if !hasSide { s.add(.lineThrough(a: v, b: a, kind: .segment)) }
            s.add(.lineThrough(a: v, b: a2, kind: .segment))
            newPoint = a2
        }
        if let newPoint { selection = [newPoint] }
        status.message = "已作出等于 \(k.title) 的角；拖动 \(k.title) 的点，新角跟着变"
    }

    // MARK: - 定长线段 / 圆心半径 / 正多边形

    func commitValuePrompt(_ prompt: ValuePrompt, value: String) {
        switch prompt {
        case .setLength, .setAngle:
            commitFixedValue(prompt, value: value)
        case .angle(let a, let v, _):
            // 定角：A 绕顶点 V 旋转得到 A′，画出两条边（[改动] 不再生成角度标记）
            var newPoint: UUID?
            perform("定角") { s in
                let want = (s[a]?.name ?? "A") + "'"
                let name = s.objects.contains { $0.name == want } ? s.nextName(for: .point) : want
                let a2 = s.add(.transformed(source: a, transform: .rotate(center: v, angle: value), kind: .point), name: name,
                               style: Style.default(for: .freePoint(x: 0, y: 0)))
                let hasSide = s.objects.contains {
                    if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([a, v]) }
                    return false
                }
                if !hasSide { s.add(.lineThrough(a: v, b: a, kind: .segment)) }
                s.add(.lineThrough(a: v, b: a2, kind: .segment))
                newPoint = a2
            }
            if let newPoint { selection = [newPoint] }
        case .radius(let c):
            var id: UUID?
            perform("圆（圆心 + 半径）") { s in id = s.add(.circleRadius(center: c, radius: value)) }
            if let id { selection = [id] }
        case .length(let a):
            commitFixedSegment(start: a, length: value, direction: nil)
        case .sides(let a, let b):
            guard let n = Int(value.trimmingCharacters(in: .whitespaces)), n >= 3, n <= 60 else { return }
            var poly: UUID?
            perform("正\(n)边形") { s in
                var pts = [a, b]
                for k in 2..<n { pts.append(s.add(.regularVertex(a: a, b: b, n: n, index: k))) }
                let (polyStyle, edgeStyle) = prefs.polygonStyles
                for i in pts.indices {
                    let p = pts[i], q = pts[(i + 1) % n]
                    let exists = s.objects.contains {
                        if case .lineThrough(let x, let y, .segment) = $0.definition { return Set([x, y]) == Set([p, q]) }
                        return false
                    }
                    if !exists { s.add(.lineThrough(a: p, b: q, kind: .segment), style: edgeStyle) }
                }
                poly = s.add(.polygon(points: pts), style: polyStyle)
                if let poly {
                    var info = PolygonInfo()
                    info.shape = .regular
                    s[poly]?.polygonInfo = info
                }
            }
            if let poly { selection = [poly] }
        }
    }

    // MARK: - 输入栏

    /// 执行输入栏里的构造脚本。成功返回 true（清空输入框）
    func runInput(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        do {
            let made = try applyScript(t, action: "输入")
            if inputHistory.last != t { inputHistory.append(t) }
            status.message = made.broken.isEmpty
                ? (made.new.isEmpty ? "已重新定义" : "已创建 " + made.new.map(\.name).joined(separator: "、"))
                : "已执行，但这些对象此刻作不出来：" + made.broken.joined(separator: "；")
            return true
        } catch let e as ScriptError {
            NSSound.beep()
            status.message = "输入有误：" + e.message
            return false
        } catch {
            return false
        }
    }

    // MARK: - 三角形的心

    func commitTriangleCenters(a: UUID, b: UUID, c: UUID, choice: Set<String>, aux: Bool) {
        var created: [UUID] = []
        perform("三角形的心") { s in
            let auxStyle = Style(color: .gray, lineWidth: 1, dash: .dashed)
            let small = Style(color: .gray, pointSize: 3)
            func name(_ want: String) -> String { s.objects.contains { $0.name == want } ? s.nextName(for: .point) : want }
            /// 已有的过两点的线（任意类型），没有就建一条隐藏直线
            func sideLine(_ p: UUID, _ q: UUID) -> UUID {
                if let l = s.objects.first(where: {
                    if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([p, q]) }
                    return false
                }) { return l.id }
                return s.add(.lineThrough(a: p, b: q, kind: .line), hidden: true)
            }
            // 三条边（缺的补上）
            for (p, q) in [(a, b), (b, c), (c, a)] {
                let exists = s.objects.contains {
                    if case .lineThrough(let x, let y, let k) = $0.definition { return k.isFinite && Set([x, y]) == Set([p, q]) }
                    return false
                }
                if !exists { s.add(.lineThrough(a: p, b: q, kind: .segment)) }
            }
            // 先建各个心，让它们拿到习惯的字母 O、I、G、H（辅助点之后再建）
            let kinds = TriangleCenterKind.allCases.filter { choice.contains($0.rawValue) }
            for kind in kinds {
                created.append(s.add(.triangleCenter(a: a, b: b, c: c, kind: kind), name: name(kind.letter)))
            }
            for kind in kinds {
                if aux {
                    switch kind {
                    case .circumcenter:
                        s.add(.perpendicularBisector(a: a, b: b), style: auxStyle)
                        s.add(.perpendicularBisector(a: b, b: c), style: auxStyle)
                        s.add(.perpendicularBisector(a: c, b: a), style: auxStyle)
                    case .incenter:
                        s.add(.angleBisector(a: b, vertex: a, c: c), style: auxStyle)
                        s.add(.angleBisector(a: a, vertex: b, c: c), style: auxStyle)
                        s.add(.angleBisector(a: a, vertex: c, c: b), style: auxStyle)
                    case .centroid:
                        for (v, p, q) in [(a, b, c), (b, c, a), (c, a, b)] {
                            let m = s.add(.midpoint(a: p, b: q), style: small)
                            s.add(.lineThrough(a: v, b: m, kind: .segment), style: auxStyle)
                        }
                    case .orthocenter:
                        for (v, p, q) in [(a, b, c), (b, c, a), (c, a, b)] {
                            let side = sideLine(p, q)
                            let h = s.add(.perpendicular(line: side, point: v), hidden: true)
                            let foot = s.add(.intersection(a: h, b: side, branch: 0), style: small)
                            s.add(.lineThrough(a: v, b: foot, kind: .segment), style: auxStyle)
                        }
                    }
                }
            }
            if choice.contains("circumcircle") { created.append(s.add(.circle3(a: a, b: b, c: c), style: Style(color: .blue))) }
            if choice.contains("incircle") { created.append(s.add(.incircle(a: a, b: b, c: c), style: Style(color: .blue))) }
        }
        selection = Set(created)
    }

    /// 所选的三角形：恰好选中三个不共线的点，或一个三角形
    var selectedTriangle: [UUID]? {
        var ids: [UUID]
        let objs = selectedObjects
        if objs.count == 3, objs.allSatisfy({ $0.kind == .point }) {
            ids = objs.map(\.id)
        } else if objs.count == 1, case .polygon(let p)? = objs.first?.definition, p.count == 3 {
            ids = p
        } else {
            return nil
        }
        let p = ids.compactMap { geometry[$0]?.asPoint }
        guard p.count == 3 else { return nil }
        let size = max(p[0].distance(to: p[1]), p[1].distance(to: p[2]), p[2].distance(to: p[0]))
        guard abs((p[1] - p[0]).cross(p[2] - p[0])) > 1e-6 * size * size else { return nil }
        ids.sort { (sketch[$0]?.name ?? "") < (sketch[$1]?.name ?? "") }
        return ids
    }

    /// 给所选的三角形标出各个心；不补边、不画辅助线。已有的不重复作
    func markCenters(_ kinds: [TriangleCenterKind], circumcircle: Bool = false, incircle: Bool = false) {
        guard let t = selectedTriangle else { status.message = "先选中三个不共线的点，或一个三角形"; return }
        let (a, b, c) = (t[0], t[1], t[2]), same = Set(t)
        var made: [UUID] = []
        perform(kinds.count == 1 ? kinds[0].title : "三角形的心") { s in
            for k in kinds {
                let exists = s.objects.first {
                    if case .triangleCenter(let x, let y, let z, let kk) = $0.definition { return kk == k && Set([x, y, z]) == same && !$0.hidden }
                    return false
                }
                if let exists { made.append(exists.id); continue }
                let taken = s.objects.contains { $0.name == k.letter }
                made.append(s.add(.triangleCenter(a: a, b: b, c: c, kind: k), name: taken ? s.nextName(for: .point) : k.letter))
            }
            if circumcircle { made.append(s.add(.circle3(a: a, b: b, c: c), style: Style(color: .blue))) }
            if incircle { made.append(s.add(.incircle(a: a, b: b, c: c), style: Style(color: .blue))) }
        }
        selection = Set(made)
    }

    // MARK: - 修改构造参数

    /// 线上 / 圆上 / 曲线上的点：输入 x（axis = 0）或 y（axis = 1），在所在的对象上找对应的、离当前位置最近的点
    @discardableResult
    func setPointCoordinate(_ id: UUID, axis: Int, value: Double) -> Bool {
        guard let def = sketch[id]?.definition, value.isFinite else { return false }
        let name = axis == 0 ? "横" : "纵"
        var newDef: Definition?
        switch def {
        case .pointOnLine(let l, let t):
            guard let lg = geometry[l]?.asLine else { return false }
            let d = lg.direction, p0 = axis == 0 ? lg.p.x : lg.p.y, dv = axis == 0 ? d.x : d.y
            guard abs(dv) > 1e-12 * max(1, d.length) else {
                status.message = "这条线与\(axis == 0 ? "y" : "x") 轴平行，\(name)坐标不能改"
                return false
            }
            let nt = (value - p0) / dv
            if !lg.contains(parameter: nt) { status.message = "线上没有\(name)坐标为 \(AxesLayoutFormat.format(value)) 的点" }
            newDef = .pointOnLine(line: l, t: lg.clamp(nt.isFinite ? nt : t))
        case .pointOnCircle(let c, let angle):
            var center = Vec2(0, 0), r = 0.0
            var arc: ArcGeom?
            switch geometry[c] {
            case .circle(let cc, let rr)?: center = cc; r = rr
            case .arc(let a)?: center = a.center; r = a.radius; arc = a
            default: return false
            }
            let k = (value - (axis == 0 ? center.x : center.y)) / r
            guard abs(k) <= 1 + 1e-12 else {
                status.message = "圆上没有\(name)坐标为 \(AxesLayoutFormat.format(value)) 的点"
                return false
            }
            let base = axis == 0 ? acos(min(1, max(-1, k))) : asin(min(1, max(-1, k)))
            let candidates = axis == 0 ? [base, -base] : [base, .pi - base]
            func dist(_ a: Double) -> Double {
                let d = (a - angle).truncatingRemainder(dividingBy: 2 * .pi)
                return min(abs(d), 2 * .pi - abs(d))
            }
            var best = candidates.min { dist($0) < dist($1) }!
            if let arc { best = arc.clamp(angle: best) }
            newDef = .pointOnCircle(circle: c, angle: best)
        case .pointOnCurve(let c, let t):
            guard let geo = geometry[c] else { return false }
            if axis == 0, case .function(let f) = geo, f.isGraph {
                newDef = .pointOnCurve(curve: c, t: f.clamp(value))
            } else if let nt = GeoMath.curveParameter(geo, axis: axis, value: value, near: t) {
                newDef = .pointOnCurve(curve: c, t: nt)
            } else {
                status.message = "曲线上没有\(name)坐标为 \(AxesLayoutFormat.format(value)) 的点"
                return false
            }
        default:
            return false
        }
        guard let newDef else { return false }
        edit([id], action: "修改坐标", coalesce: true) { $0.definition = newDef }
        return true
    }

    /// 定长线段 / 圆心半径的圆：修改长度（半径）
    func editRadius(_ circle: UUID, _ value: String) {
        guard evaluates(value) else { return }
        edit([circle], action: "修改长度", coalesce: true) { o in
            if case .circleRadius(let c, _) = o.definition { o.definition = .circleRadius(center: c, radius: value) }
        }
    }

    /// 定长线段 AB 的那个隐藏圆（B 在以 A 为圆心的 circleRadius 上）
    func fixedLengthCircle(of segment: GeoObject) -> UUID? {
        guard case .lineThrough(let a, let b, .segment) = segment.definition else { return nil }
        for (start, end) in [(a, b), (b, a)] {
            if case .pointOnCircle(let c, _)? = sketch[end]?.definition,
               case .circleRadius(let center, _)? = sketch[c]?.definition, center == start { return c }
        }
        return nil
    }

    /// 修改旋转角 / 位似比
    func editTransformValue(_ id: UUID, _ value: String) {
        var value = value
        if case .transformed(_, .rotate, _)? = sketch[id]?.definition {
            let input = rotationInput(value)
            guard input.error == nil else { return }
            value = input.expression
        } else if !evaluates(value) { return }
        edit([id], action: "修改变换参数", coalesce: true) { o in
            guard case .transformed(let src, let t, let k) = o.definition else { return }
            switch t {
            case .rotate(let c, _): o.definition = .transformed(source: src, transform: .rotate(center: c, angle: value), kind: k)
            case .dilate(let c, _): o.definition = .transformed(source: src, transform: .dilate(center: c, factor: value), kind: k)
            default: break
            }
        }
    }
}
