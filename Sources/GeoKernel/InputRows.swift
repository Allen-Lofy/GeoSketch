import Foundation

/// 输入区列出来的一行：画板上的一个对象。
/// 分工：定下图形的条件（坐标、式子、边长）能改；由条件推出来的（正方形的 C、D）只读，写明由谁决定。
public struct InputRow: Identifiable, Equatable, Sendable {
    public enum Group: Sendable { case formula, shape, built }
    public struct Field: Equatable, Sendable {
        public var key: String
        /// 字段的名字，LaTeX
        public var label: String
        public var value: String
        /// 不为空时不能改，写着原因
        public var fixed: String?
        /// 不为空时是几选一：(显示, 值)
        public var choices: [Choice] = []
    }
    public struct Choice: Equatable, Sendable { public var title: String, value: String, reason: String? = nil }
    /// 名字排成公式：a_1、α
    public var nameTex: String {
        if ExprParser.greek.contains(name) { return "\\" + name }
        guard let i = name.firstIndex(of: "_") else { return name }
        return name[..<i] + "_{" + name[name.index(after: i)...] + "}"
    }
    /// 顺手能作的：焦点、准线、渐近线
    public struct Extra: Equatable, Sendable { public var key: String, title: String, on: Bool }

    public var id: UUID
    public var name: String
    public var group: Group
    public var title: String
    /// 这一行显示的式子（LaTeX）；图形类没有式子，显示 title + 名字
    public var latex: String?
    /// 点进去改的原文；nil 是不能直接改式子
    public var source: String?
    /// 不能改式子的原因，或者一句说明
    public var note: String?
    public var fields: [Field] = []
    public var extras: [Extra] = []
    public var slider: ClosedRange<Double>?
}

extension GeoObject {
    /// 还作数的原文：改了数、拖动过以后就不用了，改用标准写法
    func validTyped(_ form: ConicForm?) -> String? {
        guard let t = typed else { return nil }
        if case .function(let e, _, _) = definition {
            let s = InputLine.sides(t)
            return s.count == 2 && s[1] == e && s[0].replacingOccurrences(of: " ", with: "").hasPrefix(name) ? t : nil
        }
        guard let form, let now = ConicForm.read(t) ?? ConicForm.read(t, isName: { _ in true }) else { return nil }
        return now.matches(form) ? t : nil
    }
}

extension ConicForm {
    func matches(_ o: ConicForm) -> Bool {
        if case .line(let a, let b, let c) = self, case .line(let d, let e, let f) = o {
            let s = max(hypot(a, b) * hypot(d, e), 1e-300)
            return abs(a * e - b * d) <= 1e-9 * s && abs(a * f - c * d) + abs(b * f - c * e) <= 1e-9 * s * max(1, abs(c), abs(f))
        }
        return self == o
    }
}

extension Sketch {
    /// 对象现在的方程。圆只认“圆心 + 半径”的；直线只认用隐藏点表示的
    func conicForm(_ o: GeoObject) -> ConicForm? {
        switch o.definition {
        case .conicEquation(let k, let a, let b, let h, let kk, let v): return .conic(kind: k, a: a, b: k == .parabola ? "0" : b, h: h, k: kk, vertical: v)
        case .circleRadius(let c, let r):
            switch self[c]?.definition {
            case .freePoint(let x, let y)?: return .circle(h: ConicForm.text(x), k: ConicForm.text(y), r: r)
            case .computedPoint(let x, let y)?: return .circle(h: x, k: y, r: r)
            default: return nil
            }
        case .lineThrough(let a, let b, .line):
            guard let p = self[a], let q = self[b], SmartSnap.isHelper(p), SmartSnap.isHelper(q),
                  case .freePoint(let x, let y) = p.definition, case .freePoint(let u, let v) = q.definition, x != u || y != v else { return nil }
            return .line(a: v - y, b: x - u, c: x * v - u * y)
        default: return nil
        }
    }
    private func verticalText(_ o: GeoObject) -> String? {
        guard case .lineThrough(let a, let b, .line) = o.definition, let p = self[a], let q = self[b], SmartSnap.isHelper(p), SmartSnap.isHelper(q),
              case .computedPoint(let x, "0") = p.definition, case .computedPoint(x, "1") = q.definition else { return nil }
        return x
    }

    // MARK: 列出来

    public func inputRows(_ result: SolveResult? = nil) -> [InputRow] {
        let r = result ?? Solver.solve(self), g = r.geometry
        return objects.compactMap { o in
            if SmartSnap.isHelper(o) { return nil }
            switch o.kind {
            case .axes, .grid, .image, .ink, .button, .text: return nil
            default: break
            }
            if case .axisLine = o.definition { return nil }
            if case .solidVertex = o.definition { return nil }
            // 圆的隐藏圆心：在圆那一行里改
            if o.hidden, o.kind == .point, objects.contains(where: { if case .circleRadius(o.id, _) = $0.definition { return true }; return false }) { return nil }
            return row(o, g)
        }
    }

    public func inputRow(_ id: UUID, _ result: SolveResult) -> InputRow? { self[id].map { row($0, result.geometry) } }

    private func row(_ o: GeoObject, _ g: [UUID: Geometry]) -> InputRow {
        func tex(_ s: String) -> String { InputLine.sides(s).map { (try? ExprParser.parse($0))?.latex ?? $0 }.joined(separator: "=") }
        func num(_ v: Double) -> String { ConicForm.text(v) }
        var row = InputRow(id: o.id, name: o.name, group: .formula, title: o.kind.chineseName)
        let name = row.nameTex
        let lock = o.locked ? "已锁定，先解锁" : nil
        func field(_ k: String, _ l: String, _ v: String) -> InputRow.Field { .init(key: k, label: l, value: v, fixed: lock) }
        func center(_ id: UUID) -> String? {
            guard let c = self[id] else { return nil }
            if c.locked { return "圆心 \(c.name) 已锁定" }
            switch c.definition { case .freePoint, .computedPoint: return lock; default: return "圆心 \(c.name) 由作图决定" }
        }
        row.note = lock

        switch o.definition {
        case .freePoint(let x, let y):
            row.latex = "\(name)=\\left(\(num(x)),\\,\(num(y))\\right)"
            row.source = "\(o.name)=(\(num(x)),\(num(y)))"
            row.fields = [field("x", "x", num(x)), field("y", "y", num(y))]
        case .computedPoint(let x, let y):
            row.latex = "\(name)=\\left(\(tex(x)),\\,\(tex(y))\\right)"
            row.source = "\(o.name)=(\(x),\(y))"
            row.fields = [field("x", "x", x), field("y", "y", y)]
        case .slider(let v, let lo, let hi, let step, _, _):
            row.latex = "\(name)=\(num(v))"; row.source = "\(o.name)=\(num(v))"
            row.slider = min(lo, hi)...max(lo, hi)
            row.fields = [field("min", "", num(lo)), field("max", "", num(hi)), field("step", "", num(step))]
        case .function(let e, let lo, let hi):
            let t = o.validTyped(nil)
            row.title = "函数"
            row.latex = t.map(tex) ?? "y=" + tex(e); row.source = t ?? "y=" + e
            row.fields = [field("min", "", lo.map(num) ?? ""), field("max", "", hi.map(num) ?? "")]
        case .polarCurve(let e, let lo, let hi):
            row.title = "极坐标曲线"
            row.latex = "r=" + tex(e); row.source = "r=" + e
            row.fields = [field("min", "", num(lo)), field("max", "", num(hi))]
        case .parametric(let x, let y, let lo, let hi):
            row.title = "参数曲线"
            row.latex = "\\left(\(tex(x)),\\,\(tex(y))\\right)"; row.source = "(\(x),\(y))"
            row.fields = [field("min", "", num(lo)), field("max", "", num(hi))]
        case .implicit(let e, _):
            row.title = "隐函数"
            row.latex = InputLine.sides(e).count == 2 ? tex(e) : tex(e) + "=0"; row.source = e
        case .conicEquation(let k, let a, let b, let h, let kk, let v):
            guard let f = conicForm(o) else { break }
            let t = o.validTyped(f)
            row.title = k.title
            row.latex = t.map(tex) ?? f.latex; row.source = t ?? f.latex
            row.fields = k == .parabola ? [field("a", "p", a)] : [field("a", "a", a), field("b", "b", b)]
            row.fields += [field("h", "x_0", h), field("k", "y_0", kk),
                           .init(key: "axis", label: k == .parabola ? "开口沿" : "焦点在", value: v ? "y" : "x", fixed: lock,
                                 choices: [.init(title: "x 轴", value: "x"), .init(title: "y 轴", value: "y")])]
            row.extras = extras(of: o)
        case .circleRadius(let c, let r):
            row.title = "圆"
            if let f = conicForm(o), case .circle(let h, let k, _) = f {
                let t = o.validTyped(f), why = center(c)
                row.latex = t.map(tex) ?? f.latex
                if why == nil { row.source = t ?? f.latex } else { row.note = why }
                row.fields = [field("r", "r", r), .init(key: "h", label: "x_0", value: h, fixed: why), .init(key: "k", label: "y_0", value: k, fixed: why)]
            } else {
                row.group = .built; row.note = describe(o)
                row.fields = [field("r", "r", r)]
            }
        case .lineThrough:
            if let f = conicForm(o) {
                let t = o.validTyped(f)
                row.latex = t.map(tex) ?? f.latex; row.source = t ?? f.latex
            } else if let x = verticalText(o) {
                row.latex = "x=" + tex(x); row.source = "x=" + x
            } else { row.group = .built; row.note = describe(o) }
        case .piecewise(let s):
            // 有好几个框，式子只看，点开在下面改（见 InputDetail）
            row.title = "分段函数"; row.latex = s.previewLatex(name: o.name)
        case .sequence(let s):
            row.title = "数列"; row.latex = s.previewLatex(name: o.name)
        case .polygon(let pts):
            row.group = .shape
            guard let p = PolygonEdit(self, o.id, g) else { row.note = "有顶点作不出来"; break }
            let shape = p.actualShape(in: self)
            row.title = InputLine.shapeTitle(shape, pts.count) + " " + p.names.joined()
            // 只列还能自己定的那几个：正方形一个边长，矩形两条边，菱形一条边一个角
            let free = shape == .free ? [] : (Array(0..<p.count) + (0..<p.count).map { ~$0 }).filter { p.dependency($0, shape: shape) == nil && (!p.choices($0, in: self).isEmpty || p.lock($0) != nil) }
            row.fields = free.prefix(4).map { k in
                .init(key: k < 0 ? "angle\(~k)" : "side\(k)", label: k < 0 ? "\\angle " + p.names[~k] : p.name(k), value: p.lock(k)?.expression ?? num(p.value(k)), fixed: lock)
            }
            row.fields.insert(.init(key: "shape", label: "形状", value: "\(shape.rawValue)-\(p.info.corner)", fixed: lock,
                                    choices: p.shapeChoices(in: self)), at: 0)
            if shape != .free { row.note = "拖动顶点、改边长都还是\(InputLine.shapeTitle(shape, pts.count))；要拆开选“恢复任意”" }
        default:
            row.group = .built; row.note = describe(o)
        }
        return row
    }

    // MARK: 改

    /// 能不能把这个对象改成那一行写的
    func canEdit(_ o: GeoObject, to line: InputLine) -> Bool {
        switch line.content {
        case .point: return o.kind == .point
        case .slider: return o.kind == .slider
        case .sequence: return o.kind == .sequence
        case .curve, .conic, .vertical: return [.function, .conic, .circle, .line].contains(o.kind)
        default: return false
        }
    }

    /// 把一行改成新写的式子。椭圆改成圆、隐函数，编号不变，上面的点和切线能留就留
    public mutating func editRow(_ id: UUID, _ text: String, place: InputPlace = .init()) throws {
        guard let o = self[id] else { throw ExprError("这一行已经删掉了") }
        if o.locked { throw ExprError("\(o.name) 已锁定，先解锁") }
        let line = try InputLine.read(text, in: self)
        guard canEdit(o, to: line) else {
            throw ExprError(line.content.isPoint || line.content.isSlider || o.kind == .point || o.kind == .slider ? "这一行是\(o.kind.chineseName)，不能改成\(line.title)；另起一行写" : "这一行不能改成\(line.title)，另起一行写")
        }
        var s = self
        for n in line.missing { s.addParameter(n, value: CurveAssistant.suggestedValue(for: n, in: InputLine.sides(line.text)), place: place) }
        try s.edit(id, to: line)
        if let n = line.name, n != o.name {
            s.takeName(n)
            guard !s.objects.contains(where: { $0.name == n }) else { throw ExprError("已经有叫 \(n) 的对象了") }
            s.rename(id, to: n)
        }
        self = s
    }

    mutating func edit(_ id: UUID, to line: InputLine) throws {
        guard let old = self[id] else { return }
        let before = self, g = Solver.evaluate(self)
        var s = self
        switch line.content {
        case .point(let x, let y):
            switch old.definition {
            case .freePoint, .computedPoint: s[id]?.definition = InputLine.pointDefinition(x, y)
            default: throw ExprError("\(old.name) 是作出来的点（\(describe(old))），坐标跟着别的图形走，不能直接改")
            }
        case .slider(let v):
            guard case .slider(_, let lo, let hi, let st, let x, let y) = old.definition else { return }
            s[id]?.definition = .slider(value: v, min: min(lo, v), max: max(hi, v), step: st, x: x, y: y)
        case .sequence(var new):
            // 只换式子，项数、画法、首项都留着
            guard case .sequence(var spec) = old.definition else { return }
            if new.mode == spec.mode, SequenceSpec.splitInitialTerms(spec.first).count >= new.recursiveOrder(name: old.name) { new.first = spec.first }
            spec.mode = new.mode; spec.expr = new.expr; spec.first = new.first
            if !SequenceSpec.PlotStyle.available(for: spec.mode, order: spec.recursiveOrder(name: old.name)).contains(spec.plotStyle) { spec.plotStyle = .points }
            s[id]?.definition = .sequence(spec)
        case .conic(.circle(let h, let k, let r)):
            if case .circleRadius(let c, _) = old.definition, let p = self[c] {
                let d = InputLine.pointDefinition(h, k)
                if d != p.definition {
                    if p.locked { throw ExprError("圆心 \(p.name) 已锁定") }
                    switch p.definition { case .freePoint, .computedPoint: s[c]?.definition = d; default: throw ExprError("圆心 \(p.name) 由作图决定，不能改；只能改半径") }
                }
                s[id]?.definition = .circleRadius(center: c, radius: r)
            } else {
                try requireOwn(old)
                let c = s.add(InputLine.pointDefinition(h, k), name: s.freeCenterName, hidden: true)
                s[id]?.definition = .circleRadius(center: c, radius: r)
            }
        case .conic(.line), .vertical:
            guard let (p, q) = line.linePoints else { return }
            if case .lineThrough(let a, let b, .line) = old.definition, let x = self[a], let y = self[b], SmartSnap.isHelper(x), SmartSnap.isHelper(y) {
                s[a]?.definition = p; s[b]?.definition = q
            } else {
                try requireOwn(old)
                let a = s.add(p, name: SmartSnap.nextHelperName(s), label: LabelSpec(visible: false), hidden: true)
                let b = s.add(q, name: SmartSnap.nextHelperName(s), label: LabelSpec(visible: false), hidden: true)
                s[id]?.definition = .lineThrough(a: a, b: b, kind: .line)
            }
        default:
            try requireOwn(old)
            guard var d = line.definition(.init()) else { return }
            // 范围是另外设的，改式子时留着
            switch (d, old.definition) {
            case (.function(let e, _, _), .function(_, let lo, let hi)): d = .function(expr: e, xMin: lo, xMax: hi)
            case (.polarCurve(let e, _, _), .polarCurve(_, let lo, let hi)): d = .polarCurve(expr: e, tMin: lo, tMax: hi)
            case (.parametric(let x, let y, _, _), .parametric(_, _, let lo, let hi)): d = .parametric(x: x, y: y, tMin: lo, tMax: hi)
            default: break
            }
            s[id]?.definition = d
        }
        if let d = s[id]?.definition, let n = s.nameCycle(id, d) { throw ExprError("\(n) 是由这个图形作出来的，式子里不能再用它") }
        s[id]?.typed = { if case .conic = line.content { return line.text }; if line.name != nil, case .curve(.function) = line.content { return line.text }; return nil }()
        if let t = s[id], t.label.text != nil { let now = s.row(t, [:]).latex; s[id]?.label.text = now }
        s.dropUnusedCenter(of: before, id)
        s.sortTopologically()
        if let why = s.undefinedReason(id) { throw ExprError(why) }
        if s[id]?.kind != old.kind { try s.carryPoints(on: id, from: g) }
        s.moveExtras(of: before, id)
        self = s
    }

    /// 由点、线作出来的圆和直线，条件在别处，不能换成一个方程
    private func requireOwn(_ o: GeoObject) throws {
        switch o.definition {
        case .function, .polarCurve, .parametric, .implicit, .conicEquation: return
        case .circleRadius(let c, _): if let p = self[c], p.hidden { return }
        case .lineThrough(let a, let b, _): if let p = self[a], let q = self[b], SmartSnap.isHelper(p), SmartSnap.isHelper(q) { return }
        default: break
        }
        throw ExprError("\(describe(o))，要改就改作它用的点")
    }

    /// 圆改成椭圆以后，藏着的圆心、辅助点没人用了就删掉
    private mutating func dropUnusedCenter(of old: Sketch, _ id: UUID) {
        guard let d = old[id]?.definition, d != self[id]?.definition else { return }
        let used = Set(objects.flatMap { $0.definition.dependencies } + objects.flatMap { namedParents(of: $0.definition) })
        let gone = d.dependencies.filter { p in !used.contains(p) && self[p]?.hidden == true }
        objects.removeAll { gone.contains($0.id) }
    }

    /// 曲线换了种类：上面的点按原来的位置重新贴上去；切线、交点作不出来就不让改
    private mutating func carryPoints(on id: UUID, from g: [UUID: Geometry]) throws {
        guard let now = Solver.evaluate(self)[id] else { return }
        for i in objects.indices {
            let o = objects[i]
            guard let p = g[o.id]?.asPoint else { continue }
            switch o.definition {
            case .pointOnCircle(id, _), .pointOnCurve(id, _), .pointOnLine(id, _):
                let d: Definition?
                switch now {
                case .circle, .line: d = FixedValue.pointOn(id, at: p, [id: now])
                case .conic(let k): d = .pointOnCurve(curve: id, t: k.closestParameter(to: p))
                case .function(let f) where f.isBaseGraph: d = .pointOnCurve(curve: id, t: p.x)
                default: d = nil
                }
                guard let d else { throw ExprError("上面有点 \(o.name)，它不能留在\(title(of: id))上；先删掉它，或者另起一行写") }
                objects[i].definition = d
            default: break
            }
        }
        sortTopologically()
        let after = Solver.evaluate(self)
        let lost = descendants(of: [id]).filter { g[$0]?.isDefined == true && after[$0]?.isDefined != true && self[$0]?.hidden == false }
        if !lost.isEmpty {
            let names = objects.filter { lost.contains($0.id) }.map(\.name)
            throw ExprError("改成\(title(of: id))以后，\(names.prefix(4).joined(separator: "、")) 就作不出来了；先删掉，或者另起一行写")
        }
    }
    private func title(of id: UUID) -> String { self[id].map { row($0, [:]).title } ?? "" }

    /// 改行里的一个数：a、b、圆心、范围、边长、形状
    public mutating func setRowField(_ id: UUID, _ key: String, _ value: String, place: InputPlace = .init()) throws {
        guard let o = self[id] else { return }
        if o.locked { throw ExprError("\(o.name) 已锁定，先解锁") }
        if key == "label" { toggleFormulaLabel(id); return }
        if ["foci", "directrix", "asymptotes"].contains(key) { toggleRowExtra(id, key); return }
        if key == "range" {
            // 常用范围：两头一起换，免得先改的一头超过另一头
            let p = value.components(separatedBy: "|")
            guard p.count == 2 else { return }
            try setRange(id, p[0], p[1]); return
        }
        let v = InputLine.clean(value)
        func number() throws -> Double {
            guard let e = try? ExprParser.parse(v), let n = try? e.evaluate(EvalContext.of(self, geometry: Solver.evaluate(self))), n.isFinite else { throw ExprError("“\(value)”不是数") }
            return n
        }
        var s = self
        switch o.definition {
        case .polygon:
            guard let p = PolygonEdit(self, id) else { throw ExprError("有顶点作不出来") }
            if key == "shape" {
                let part = v.split(separator: "-")
                guard let shape = part.first.flatMap({ PolygonInfo.Shape(rawValue: String($0)) }) else { return }
                do { s = try p.reshape(self, to: shape, corner: part.count > 1 ? Int(part[1]) ?? 2 : 2) } catch { throw ExprError(String(describing: error)) }
            } else {
                let angle = key.hasPrefix("angle"), i = Int(key.filter(\.isNumber)) ?? 0, k = angle ? ~i : i
                guard let m = p.choices(k, in: self).first else { throw ExprError(p.dependency(k, shape: p.actualShape(in: self)) ?? "这几个顶点由别的图形决定，改不了") }
                let had = p.info.marked
                do { s = try p.change(self, key: k, expression: v, moving: m, locked: p.lock(k) != nil) } catch { throw ExprError(String(describing: error)) }
                s[id]?.polygonInfo?.marked = had   // 在输入区里改的不往图上标数
            }
        case .conicEquation(let k, var a, var b, var h, var kk, var vert):
            try requireNames(v)
            switch key {
            case "a": a = v
            case "b": b = v
            case "h": h = v
            case "k": kk = v
            default: vert = v == "y"
            }
            s[id]?.definition = .conicEquation(kind: k, a: a, b: b, h: h, k: kk, vertical: vert)
        case .circleRadius(let c, let r):
            if key == "r" { try requireNames(v); s[id]?.definition = .circleRadius(center: c, radius: v); break }
            guard case .circle(let h, let k, _)? = conicForm(o) else { throw ExprError("圆心由作图决定") }
            try requireNames(v)
            var line = InputLine(name: nil, content: .conic(.circle(h: key == "h" ? v : h, k: key == "k" ? v : k, r: r)), text: "")
            line.missing = []
            try s.edit(id, to: line)
            s[id]?.typed = nil
        case .freePoint, .computedPoint:
            guard let row = Optional(row(o, [:])), row.fields.count == 2 else { return }
            try requireNames(v)
            s[id]?.definition = InputLine.pointDefinition(key == "x" ? v : row.fields[0].value, key == "y" ? v : row.fields[1].value)
        case .slider(var x, var lo, var hi, var st, let px, let py):
            let n = try number()
            switch key {
            case "min": lo = n; x = max(x, n)
            case "max": hi = n; x = min(x, n)
            case "step": guard n > 0 else { throw ExprError("步长要大于 0") }; st = n
            default: x = n; lo = min(lo, n); hi = max(hi, n)
            }
            guard hi > lo else { throw ExprError("右边的数要比左边大") }
            s[id]?.definition = .slider(value: x, min: lo, max: hi, step: st, x: px, y: py)
        case .function(let e, var lo, var hi):
            let n = v.isEmpty || v == "不限" ? nil : try number()
            if key == "min" { lo = n } else { hi = n }
            if let lo, let hi, hi <= lo { throw ExprError("右边的数要比左边大") }
            s[id]?.definition = .function(expr: e, xMin: lo, xMax: hi)
        case .polarCurve(let e, var lo, var hi):
            let n = try number()
            if key == "min" { lo = n } else { hi = n }
            guard hi > lo else { throw ExprError("右边的数要比左边大") }
            s[id]?.definition = .polarCurve(expr: e, tMin: lo, tMax: hi)
        case .parametric(let x, let y, var lo, var hi):
            let n = try number()
            if key == "min" { lo = n } else { hi = n }
            guard hi > lo else { throw ExprError("右边的数要比左边大") }
            s[id]?.definition = .parametric(x: x, y: y, tMin: lo, tMax: hi)
        case .piecewise(let spec):
            let new = try edited(spec, key, v), e = new.pieces.flatMap { [$0.expr, $0.lo, $0.hi] } + [new.periodLo, new.periodHi, new.rangeLo, new.rangeHi]
            for n in CurveAssistant.missingParameters(expressions: e, independentVariables: ["x"], in: self) { s.addParameter(n, value: CurveAssistant.suggestedValue(for: n, in: e), place: place) }
            _ = try PiecewiseGeom(spec: new, variables: EvalContext.of(s, geometry: Solver.evaluate(s)).variables(for: e), validatingInput: true)
            s[id]?.definition = .piecewise(new)
        case .sequence(let spec):
            let new = try edited(spec, key, v, name: o.name)
            for n in new.missingParameters(name: o.name, existingVariables: Set(Solver.variables(of: self).keys), existingObjectNames: heldNames) {
                s.addParameter(n, value: CurveAssistant.suggestedValue(for: n, in: [new.expr]), place: place)
            }
            if let why = SequenceSolver.validate(new, context: EvalContext.of(s, geometry: Solver.evaluate(s)), name: o.name) { throw ExprError(why) }
            s[id]?.definition = .sequence(new)
        default: return
        }
        s.sortTopologically()
        if let d = s[id]?.definition, let n = s.nameCycle(id, d) { throw ExprError("\(n) 是由这个图形作出来的，这里不能再用它") }
        if let why = s.undefinedReason(id) { throw ExprError(why) }
        if let t = s[id], t.label.text != nil { let now = s.row(t, [:]).latex; s[id]?.label.text = now }
        s.moveExtras(of: self, id)
        self = s
    }

    private mutating func setRange(_ id: UUID, _ a: String, _ b: String) throws {
        var s = self
        func n(_ t: String) -> Double? { (try? ExprParser.parse(t))?.constant }
        switch self[id]?.definition {
        case .function(let e, _, _)?: s[id]?.definition = .function(expr: e, xMin: n(a), xMax: n(b))
        case .polarCurve(let e, let lo, let hi)?: s[id]?.definition = .polarCurve(expr: e, tMin: n(a) ?? lo, tMax: n(b) ?? hi)
        case .parametric(let x, let y, let lo, let hi)?: s[id]?.definition = .parametric(x: x, y: y, tMin: n(a) ?? lo, tMax: n(b) ?? hi)
        default: return
        }
        if let why = s.undefinedReason(id) { throw ExprError(why) }
        self = s
    }

    private func requireNames(_ v: String) throws {
        let e = try ExprParser.parse(v)
        if let n = e.constant, !n.isFinite { throw ExprError("“\(v)”不是数") }
        let need = CurveAssistant.missingParameters(expressions: [v], independentVariables: [], in: self)
        if let n = need.first { throw ExprError("还没有滑块 \(n)，先写一行 \(n)=1") }
    }

    // MARK: 焦点、准线、渐近线

    /// 跟着圆锥曲线走的点和线。式子里写的是 a、b，改了曲线时一起改（moveExtras）
    private func extraDefinitions(_ d: Definition) -> [(key: String, title: String, names: [String], parts: [Definition])] {
        guard case .conicEquation(let kind, let a, let b, let h, let k, let v) = d else { return [] }
        func p(_ s: String) -> String { "(" + s + ")" }
        func num(_ s: String) -> Double? { (try? ExprParser.parse(s))?.constant }
        func value(_ s: String) -> String { num(s).map(ConicForm.text) ?? s }
        func at(_ along: String, _ across: String) -> Definition { v ? InputLine.pointDefinition(value(across), value(along)) : InputLine.pointDefinition(value(along), value(across)) }
        let (u0, w0) = v ? (k, h) : (h, k)
        /// 垂直于对称轴的线：准线
        func across(_ u: String) -> Definition { v ? .function(expr: value(u), xMin: nil, xMax: nil) : .implicit(equation: "x=" + value(u), polar: false) }
        if kind == .parabola {
            return [("foci", "焦点", ["F"], [at("\(p(u0))+\(p(a))/2", w0)]), ("directrix", "准线", ["l"], [across("\(p(u0))-\(p(a))/2")])]
        }
        // 椭圆的长轴在大的那边：数字比得出来就换过去
        var (A, B, swap) = (a, b, false)
        if kind == .ellipse, let x = num(a), let y = num(b) {
            if x == y { return [] }
            if y > x { (A, B, swap) = (b, a, true) }
        }
        let c = "sqrt(\(p(A))^2\(kind == .ellipse ? "-" : "+")\(p(B))^2)"
        var out: [(key: String, title: String, names: [String], parts: [Definition])] = []
        if swap {
            func turned(_ s: String) -> Definition { v ? InputLine.pointDefinition(value("\(p(h))\(s)"), value(k)) : InputLine.pointDefinition(value(h), value("\(p(k))\(s)")) }
            return [("foci", "焦点", ["F_1", "F_2"], [turned("-" + c), turned("+" + c)])]
        }
        out.append(("foci", "焦点", ["F_1", "F_2"], [at("\(p(u0))-\(c)", w0), at("\(p(u0))+\(c)", w0)]))
        out.append(("directrix", "准线", ["l_1", "l_2"], [across("\(p(u0))-\(p(A))^2/\(c)"), across("\(p(u0))+\(p(A))^2/\(c)")]))
        if kind == .hyperbola {
            let m = v ? "\(p(a))/\(p(b))" : "\(p(b))/\(p(a))"
            func line(_ s: String) -> Definition {
                let slope = num(m).map { ConicForm.text(s == "-" ? -$0 : $0) } ?? s + p(m), shift = num(h) == 0 ? "x" : "(x-\(p(h)))"
                return .function(expr: "\(slope)*\(shift)" + (num(k) == 0 ? "" : "+\(p(k))"), xMin: nil, xMax: nil)
            }
            out.append(("asymptotes", "渐近线", ["m_1", "m_2"], [line(""), line("-")]))
        }
        return out
    }
    private func extras(of o: GeoObject) -> [InputRow.Extra] {
        extraDefinitions(o.definition).map { e in .init(key: e.key, title: e.title, on: e.parts.allSatisfy { d in objects.contains { $0.definition == d && !$0.hidden } }) }
    }

    /// 画上焦点、准线、渐近线；已经有的再点一次就去掉。返回新画的
    @discardableResult
    public mutating func toggleRowExtra(_ id: UUID, _ key: String) -> [UUID] {
        guard let o = self[id], let e = extraDefinitions(o.definition).first(where: { $0.key == key }) else { return [] }
        let old = e.parts.compactMap { d in objects.first { $0.definition == d } }
        if old.count == e.parts.count {
            if old.contains(where: \.hidden) { for x in old { self[x.id]?.hidden = false }; return old.map(\.id) }
            remove(Set(old.map(\.id)))
            return []
        }
        let isPoint = e.parts[0].kind == .point
        return zip(e.parts, e.names).compactMap { d, n in
            if let x = objects.first(where: { $0.definition == d }) { return x.id }
            let name = objects.contains { $0.name == n } ? nextName(for: d.kind) : n
            var st = Style.default(for: d)
            if !isPoint { st.dash = .dashed; st.lineWidth = 1; st.color = .gray }
            return add(d, name: name, style: st, label: isPoint ? nil : LabelSpec(visible: false))
        }
    }

    /// 曲线改了数，跟着它画的焦点、准线、渐近线也换
    private mutating func moveExtras(of old: Sketch, _ id: UUID) {
        guard let a = old[id]?.definition, let b = self[id]?.definition, a != b else { return }
        let was = extraDefinitions(a), now = extraDefinitions(b)
        for e in was {
            guard let f = now.first(where: { $0.key == e.key }), f.parts.count == e.parts.count else { continue }
            for (x, y) in zip(e.parts, f.parts) where x != y {
                for i in objects.indices where objects[i].definition == x { objects[i].definition = y }
            }
        }
    }
}

extension InputLine.Content {
    var isPoint: Bool { if case .point = self { return true }; return false }
    var isSlider: Bool { if case .slider = self { return true }; return false }
}

extension PolygonEdit {
    /// 脚本 square(A,B,C,D) 作的没有记形状，看顶点的作法认出来
    func actualShape(in s: Sketch) -> Shape {
        if info.shape == .regular { return count == 3 ? .equilateral : count == 4 ? .square : .regular }
        if info.shape != .free { return info.shape }
        let ok = (2..<count).allSatisfy { i in
            if case .regularVertex(let a, let b, let n, _)? = s[ids[i]]?.definition { return n == count && Set([a, b]) == Set(ids.prefix(2)) }
            return false
        }
        return ok ? (count == 3 ? .equilateral : count == 4 ? .square : .regular) : .free
    }
    func dependency(_ key: Int, shape: Shape) -> String? {
        if info.shape == .free, shape != .free { return key == 0 ? nil : "由 \(name(0)) 决定" }
        return dependency(key)
    }
    func shapeChoices(in s: Sketch) -> [InputRow.Choice] {
        Shape.choices(count).filter { !(count < 5 && $0 == .regular) }.flatMap { sh -> [InputRow.Choice] in
            let why = reason(sh, in: s)
            guard sh.needsCorner else { return [.init(title: InputLine.shapeTitle(sh, count) == "三角形" || sh == .free ? "恢复任意" : InputLine.shapeTitle(sh, count), value: "\(sh.rawValue)-2", reason: why)] }
            return [2, 0, 1].map { .init(title: "\(sh.title)，\(sh == .isosceles ? "顶角" : "直角") \(names[$0])", value: "\(sh.rawValue)-\($0)", reason: why) }
        }
    }
}
