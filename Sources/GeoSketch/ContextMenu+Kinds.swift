import AppKit
import GeoKernel

extension ObjectKind {
    var menuName: String {
        switch self {
        case .point: "点"
        case .line: "直线"
        case .circle: "圆"
        case .polygon: "多边形"
        case .axes: "坐标轴"
        case .grid: "网格"
        case .text: "文字"
        case .function: "曲线"
        case .angle: "角标记"
        case .solid: "立体"
        case .conic: "圆锥曲线"
        case .arc: "圆弧"
        case .slider: "滑块"
        case .locus: "轨迹"
        case .image: "图片"
        case .ink: "手写"
        case .button: "按钮"
        case .iteration: "迭代"
        case .sequence: "数列"
        }
    }
}

extension LineKind {
    var menuTool: Tool {
        switch self {
        case .line: .line
        case .segment: .segment
        case .ray: .ray
        case .vector: .vector
        }
    }
}

extension EditorModel {
    var selectionTitle: String {
        let objects = orderedSelectedObjects
        guard let first = objects.first else { return "" }
        if objects.count == 1 {
            if first.kind == .polygon, let poly = PolygonEdit(sketch, first.id, geometry) { return poly.title }
            if case .lineThrough(let a, let b, let k) = first.definition, let x = sketch[a], let y = sketch[b] {
                return k.menuTool.title + " " + x.name + y.name
            }
            return first.kind.menuName + " " + first.name
        }
        let kind = objects.allSatisfy { $0.kind == first.kind } ? (first.kind == .line ? "线" : first.kind.menuName) : "对象"
        return "\(objects.count) 个\(kind)：" + objects.prefix(4).map(\.name).joined(separator: "、") + (objects.count > 4 ? "…" : "")
    }

    func toolItem(_ t: Tool, _ title: String, _ run: @escaping (EditorModel) -> Void) -> MenuEntry {
        let key = ShortcutStore.shared.combo(t).map { "（\($0.display)）" } ?? ""
        return .item(title + key) { [weak self] in if let self { run(self) } }
    }

    /// 复用工具的最后一步。输入是对象编号，即便几何位置重合也不会选到别的对象。
    private func construct(_ t: Tool, _ title: String, _ ids: [UUID], feature: FunctionPointKind? = nil) -> MenuEntry {
        toolItem(t, title) { e in
            guard let last = ids.last, ids.allSatisfy({ e.sketch.contains($0) }) else { return }
            e.tool = t
            e.pending = Array(ids.dropLast())
            e.toolClick(at: .zero, using: last, feature: feature)
            let message = e.status.message
            e.tool = .select
            e.status.message = message
        }
    }

    private func start(_ t: Tool, _ title: String, _ id: UUID) -> MenuEntry {
        toolItem(t, title) { e in e.tool = t; e.pending = [id] }
    }

    private func properties(_ name: String) -> MenuEntry {
        .item(name) { [weak self] in self?.revealProperties += 1 }
    }

    private func add(_ title: String, _ make: @escaping (inout Sketch) -> UUID) -> MenuEntry {
        .item(title) { [weak self] in
            guard let self else { return }
            var result: UUID?
            perform(title) { result = make(&$0) }
            if let result { selection = [result] }
        }
    }

    private func marks(_ o: GeoObject, angle: Bool) -> MenuEntry {
        let title = angle ? "弧的条数" : "等长标记"
        return .submenu(title, ((angle ? 1 : 0)...3).map { n in
            .item(n == 0 ? "无" : "\(n) 条", checked: max(angle ? 1 : 0, o.style.marks) == n) { [weak self] in
                self?.edit([o.id], action: title) { $0.style.marks = n }
            }
        })
    }

    private func endpoints(_ a: UUID, _ b: UUID) -> [MenuEntry] {
        [construct(.midpoint, "中点", [a,b]), construct(.perpBisector, "垂直平分线", [a,b]),
         toolItem(.regularPolygon, "以此为边作正多边形…") { $0.activeSheet = .valuePrompt(.sides(a: a, b: b)) },
         add("以此为直径作圆") { s in
            let m = s.add(.midpoint(a: a, b: b), hidden: true)
            return s.add(.circle(center: m, through: a))
         }]
    }

    private func pointActions(_ pts: [GeoObject]) -> [MenuEntry] {
        let ids = pts.map(\.id), a = ids[0], name = pts[0].name
        switch pts.count {
        case 1:
            let canSet: Bool
            switch pts[0].definition {
            case .freePoint, .computedPoint: canSet = !pts[0].locked
            default: canSet = false
            }
            var m: [MenuEntry] = [canSet ? properties("设坐标…") : .note("设坐标（\(name) 已锁定或由构造确定）"),
                start(.perpendicular, "过此点作垂线…", a), start(.parallel, "过此点作平行线…", a),
                start(.circle, "以此点为圆心作圆…", a), start(.tangent, "过此点作切线…", a),
                .item("测量坐标") { [weak self] in
                    self?.addMeasurementText(.init(title: "坐标", value: .nan, unit: "", text: "\(name)=({{x(\(name))}},{{y(\(name))}})"), near: pts[0])
                }]
            if canAnimate(pts[0]) { m.insert(playItem(a), at: 1) }
            return m + fixedValueMenu()
        case 2:
            let b = ids[1], other = pts[1].name
            return [construct(.segment, "连线段", ids), construct(.line, "过两点作直线", ids)] + endpoints(a,b) + [
                construct(.circle, "以 \(name) 为圆心过 \(other) 作圆", ids),
                construct(.ray, "射线 \(name)\(other)", ids), construct(.vector, "向量 \(name)\(other)", ids),
                .item("测距离") { [weak self] in
                    self?.addMeasurementText(.init(title: "距离", value: .nan, unit: "", text: "|\(name)\(other)|={{len(\(name),\(other))}}"), near: pts[0])
                }]
        case 3:
            let names = pts.map(\.name).joined()
            guard selectedTriangle != nil else { return [.note("三点共线，无法作三角形或外接圆"), construct(.angleMark, "标 ∠" + names, ids)] }
            return [construct(.polygon, "作三角形", ids + [a]), construct(.polygon, "作多边形", ids + [a]), construct(.circle3, "过三点作圆", ids),
                    construct(.angleMark, "标 ∠" + names, ids), construct(.angleBisector, "角平分线", ids)]
        default:
            return [construct(.polygon, "作多边形", ids + [a]), add("依次连线") { s in
                var last = a
                for (x,y) in zip(ids, ids.dropFirst()) { last = s.add(.lineThrough(a: x, b: y, kind: .segment)) }
                return last
            }]
        }
    }

    private func playItem(_ id: UUID) -> MenuEntry {
        .item(animating.contains(id) ? "暂停动画" : "播放动画") { [weak self] in self?.toggleAnimation(id) }
    }

    private func takePoint(_ id: UUID, at p: CGPoint) -> MenuEntry {
        .item("在此取一点") { [weak self] in
            guard let self, let q = nearest(on: id, to: viewport.toWorld(p)) else { return }
            var result: UUID?
            perform("取一点") { result = $0.add(q.definition) }
            if let result { selection = [result] }
        }
    }

    private func lineActions(_ o: GeoObject, at p: CGPoint) -> [MenuEntry] {
        var m: [MenuEntry] = []
        if case .lineThrough(let a, let b, let kind) = o.definition {
            if kind.isFinite {
                m = endpoints(a,b)
                if kind == .segment {
                    let fixed = fixedValuePrompt(.setLength(a: a, b: b)) != nil && !o.locked
                    m.insert(contentsOf: fixed ? fixedValueMenu() : [.note("设长度（端点受约束或已锁定）")], at: 2)
                    m.append(marks(o, angle: false))
                }
                if let length = measurements(for: o).first {
                    m.insert(.item("标出长度") { [weak self] in self?.addMeasurementText(length, near: o) }, at: 2)
                }
            }
            let choices: [LineKind] = [.segment,.line,.ray,.vector]
            let items: [MenuEntry] = choices.filter { $0 != kind }.map { k in
                .item(k.menuTool.title) { [weak self] in
                    self?.edit([o.id], action: "更改线的类型") { $0.definition = .lineThrough(a: a, b: b, kind: k) }
                }
            }
            if !o.locked { m.append(.submenu("改成", items)) }
        }
        return m + [takePoint(o.id, at: p), start(.perpendicular, "过点作垂线…", o.id), start(.parallel, "过点作平行线…", o.id)]
    }

    private func pointLine(_ point: GeoObject, _ line: GeoObject) -> [MenuEntry] {
        let a = point.id, b = line.id
        func foot(_ s: inout Sketch, hidden: Bool) -> UUID {
            if case .lineThrough(let x, let y, _) = line.definition {
                return s.add(.footPoint(p: a, a: x, b: y), hidden: hidden)
            }
            let normal = s.add(.perpendicular(line: b, point: a), hidden: true)
            return s.add(.intersection(a: normal, b: b, branch: 0), hidden: hidden)
        }
        let w = geometry[a]?.asPoint ?? .zero
        return [construct(.perpendicular, "过点作垂线", [b,a]), construct(.parallel, "过点作平行线", [b,a]),
                add("垂足") { foot(&$0, hidden: false) },
                add("关于此线的对称点") { $0.add(.transformed(source: a, transform: .reflectLine(line: b), kind: .point)) },
                add("测点到线的距离") { s in
                    let f = foot(&s, hidden: true)
                    let expr = "len(\(point.name),\(s[f]!.name))"
                    return s.add(.text(x: w.x, y: w.y), label: LabelSpec(text: "d={{\(expr)}}", offset: Vec2(16, -30)))
                }]
    }

    private func circleActions(_ o: GeoObject, at p: CGPoint) -> [MenuEntry] {
        let id = o.id
        let radius: MenuEntry
        if case .circleRadius = o.definition, !o.locked { radius = properties("设半径…") }
        else { radius = .note(o.locked ? "半径（圆已锁定）" : "半径由构造确定") }
        let center = MenuEntry.item("标圆心") { [weak self] in
            guard let self else { return }
            var result: UUID?
            perform("标圆心") { s in
                switch o.definition {
                case .circle(let c,_), .circleRadius(let c,_), .compassCircle(let c,_,_):
                    s[c]?.hidden = false
                    s[c]?.label.visible = true
                    s[c]?.style.showDot = true
                    result = c
                case .circle3(let a,let b,let c):
                    result = s.add(.triangleCenter(a: a, b: b, c: c, kind: .circumcenter))
                default:
                    let a = s.add(.curveDivision(curve: id, n: 2, index: 0, from: nil), hidden: true)
                    let b = s.add(.curveDivision(curve: id, n: 2, index: 1, from: nil), hidden: true)
                    result = s.add(.midpoint(a: a, b: b))
                }
            }
            if let result { selection = [result] }
        }
        let styles = prefs.polygonStyles
        let shapes = (3...12).map { n in
            add("正\(n)边形") { s in
                let points = (0..<n).map { s.add(.curveDivision(curve: id, n: n, index: $0, from: nil)) }
                for i in points.indices { s.add(.lineThrough(a: points[i], b: points[(i+1)%n], kind: .segment), style: styles.1) }
                return s.add(.polygon(points: points), style: styles.0)
            }
        }
        return [center, takePoint(id, at: p), start(.tangent, "过点作切线…", id), radius, .submenu("内接正多边形", shapes)]
    }

    func lineAngleSides(_ a: UUID, _ c: UUID, at hit: Vec2) -> (Double, Double)? {
        guard let x = geometry[a]?.asLine, let y = geometry[c]?.asLine else { return nil }
        // 两线上的辅助点取远离交点的一端，位置始终依赖原线。
        func parameter(_ l: LineGeom) -> Double { l.p.distance(to: hit) > l.point(at: 1).distance(to: hit) ? 0 : 1 }
        return (parameter(x), parameter(y))
    }

    static func addLineAngle(_ a: UUID, _ c: UUID, _ u: Double, _ v: Double, bisect: Bool,
                             in s: inout Sketch, reuse: Bool = false) -> UUID {
        let left = Definition.pointOnLine(line: a, t: u), right = Definition.pointOnLine(line: c, t: v)
        let vertex = Definition.intersection(a: a, b: c, branch: 0)
        if reuse, let old = s.objects.first(where: { o in
            guard !o.hidden, case .angleBisector(let x, let b, let y) = o.definition else { return false }
            return (s[b]?.definition == vertex || s[b]?.definition == .intersection(a: c, b: a, branch: 0))
                && ((s[x]?.definition == left && s[y]?.definition == right) || (s[x]?.definition == right && s[y]?.definition == left))
        }) { return old.id }
        let x = s.add(left, hidden: true)
        let b = s.add(vertex, hidden: true)
        let y = s.add(right, hidden: true)
        return s.add(bisect ? .angleBisector(a: x, vertex: b, c: y) : .angleMark(a: x, vertex: b, c: y, radius: 20))
    }

    private func pairActions(_ objs: [GeoObject]) -> [MenuEntry] {
        let ids = objs.map(\.id)
        if let pt = objs.first(where: { $0.kind == .point }), let other = objs.first(where: { $0.kind != .point }) {
            if other.kind == .line { return pointLine(pt, other) }
            if [.circle,.function,.conic,.arc].contains(other.kind) {
                return [construct(.tangent, "过点作切线", [pt.id,other.id])]
            }
        }
        guard objs.allSatisfy({ [.line,.circle,.function,.conic,.arc].contains($0.kind) }) else { return [] }
        let a = ids[0], c = ids[1]
        let hits = intersectionCandidates(a, c).compactMap { $0 }
        guard let hit = hits.first else { return [.note("交点（当前不相交）")] }
        var m = [construct(.intersection, "交点", ids)]
        if let (u, v) = lineAngleSides(a, c, at: hit) {
            for bisect in [true,false] {
                m.append(add(bisect ? "角平分线" : "标夹角") { s in
                    Self.addLineAngle(a, c, u, v, bisect: bisect, in: &s)
                })
            }
        }
        return m
    }

    func constructionItems(at p: CGPoint) -> [MenuEntry] {
        let objs = orderedSelectedObjects
        guard let o = objs.first else { return [] }
        if objs.allSatisfy({ $0.kind == .point }) { return pointActions(objs) }
        let vertices = objs.filter { $0.kind == .point }.map(\.id)
        if vertices.count >= 3, objs.allSatisfy({ $0.kind == .point || $0.kind == .line }) {
            return [construct(.polygon, "作多边形", vertices + [vertices[0]])]
        }
        if objs.count == 2 { return pairActions(objs) }
        guard objs.count == 1 else { return [] }
        let id = o.id
        switch o.kind {
        case .polygon: return polygonActions(id)
        case .line: return lineActions(o, at: p)
        case .circle: return circleActions(o, at: p)
        case .angle:
            guard case .angleMark(let a,let v,let c,_) = o.definition else { return [] }
            let shown = o.label.visible && (o.label.text ?? "").contains("{{")
            let right = binding(\.style.rightAngle, fallback: nil, action: "直角符号", coalesce: false)
            let fixed = !o.locked && fixedValuePrompt(.setAngle(a: a, vertex: v, c: c)) != nil
            return (fixed ? fixedValueMenu() : [.note("设角度（端点受约束或已锁定）")]) + [
                .item("显示度数", checked: shown) { [weak self] in self?.setAngleValueShown(id, !shown) },
                construct(.angleBisector, "角平分线", [a,v,c]),
                .submenu("直角符号", [("跟随设置",nil),("显示",true),("隐藏",false)].map { name,value in
                    .item(name, checked: right.wrappedValue == value) { right.wrappedValue = value }
                }), marks(o, angle: true)]
        case .function, .arc, .conic:
            var items: [MenuEntry] = []
            switch o.definition {
            case .function, .parametric, .piecewise, .polarCurve, .implicit:
                items.append(o.locked ? .note("编辑式子（请先解锁）") :
                    .item("编辑式子…") { [weak self] in self?.editCurve(id) })
            default: break
            }
            if case .function(let f)? = geometry[id], f.isGraph {
                items += FunctionPointKind.allCases.map { construct(.functionPoints, $0.title, [id], feature: $0) }
                items.append(.item("与 x 轴围成的区域…") { [weak self] in self?.activeSheet = .region(upper: id, lower: nil) })
            }
            return items + [takePoint(id, at: p), start(.tangent, "过点作切线…", id)]
        case .axes, .grid:
            var m = [properties("刻度和间距…")]
            for grid in [true,false] {
                let name = grid ? "显示网格" : "显示数字"
                let on: Bool
                switch o.definition {
                case .axes(let spec): on = grid ? spec.showGrid : spec.showNumbers
                case .grid(let spec):
                    if !grid && !spec.hasAxes { continue }
                    on = grid ? spec.showGrid : spec.axes.showNumbers
                default: continue
                }
                m.append(.item(name, checked: on) { [weak self] in
                    self?.edit([id], action: name) { obj in
                        switch obj.definition {
                        case .axes(var spec):
                            if grid { spec.showGrid.toggle() } else { spec.showNumbers.toggle() }
                            obj.definition = .axes(spec)
                        case .grid(var spec):
                            if grid { spec.showGrid.toggle() } else { spec.axes.showNumbers.toggle() }
                            obj.definition = .grid(spec)
                        default: break
                        }
                    }
                })
            }
            return m
        case .slider:
            let direction = animationBinding(id, \.direction)
            return [playItem(id), properties("范围和步长…"), .submenu("动画方向", AnimationSpec.Direction.allCases.map { d in
                .item(d.title, checked: (direction.wrappedValue ?? .bounce) == d) { direction.wrappedValue = d }
            })]
        case .image:
            guard case .image(let spec) = o.definition, spec.space == nil else { return [] }
            if o.locked { return [.note("编辑图片（请先解锁）")] }
            return [.item("编辑图片…") { [weak self] in self?.openPictureEditor() }, properties("角度…"),
                    .item("锁定当描图") { [weak self] in self?.toggleLock() }]
        case .text:
            return [.submenu("字号", [10,12,14,16,18,20,24,32,48].map { size in
                .item("\(size)", checked: o.label.fontSize == Double(size)) { [weak self] in
                    self?.edit([id], action: "字号") { $0.label.fontSize = Double(size) }
                }
            })]
        default: return fixedValueMenu()
        }
    }
}

#if !os(iOS)
extension SpaceEditorModel {
    private func spaceAction(_ t: SpaceTool, _ inputs: [UUID]) -> MenuEntry {
        let title = t.title + (t.defaultKey.map { "（\($0.uppercased())）" } ?? "")
        return .item(title) { [weak self] in
            guard let self else { return }
            tool = t
            for id in inputs { toolClick(at: .zero, using: Input(id: id)) }
            if pending.isEmpty { tool = .select }
        }
    }

    func contextMenu(at p: CGPoint) -> [MenuEntry] {
        if let hit = hitTest(p), !selection.contains(hit) { selection = [hit] }
        let objs = selectedObjects
        guard let o = objs.first else {
            return [.item("适应窗口") { [weak self] in self?.zoomToFit() },
                    .item("标准视图") { [weak self] in self?.resetView() },
                    .item("显示坐标轴", checked: scene.axes.showAxes) { [weak self] in self?.toggleAxes() }]
        }
        let ids = objs.map(\.id), set = Set(ids), kinds = Set(objs.map(\.definition.kind))
        var actions: [MenuEntry] = []
        var name = o.definition.kind.menuName + " " + o.name
        if ids.count == 1 {
            switch o.definition {
            case .segment(let a, let b):
                name = "线段 " + (object(a)?.name ?? "") + (object(b)?.name ?? "")
                actions = [spaceAction(.midpoint, [a,b]), spaceAction(.intersection, ids)]
            case .solid where !o.definition.isAuxiliarySolid && !o.definition.isNet:
                actions = [.item("展开图") { [weak self] in self?.makeNet(o.id) }]
            case .surface, .curve:
                actions = [.item("编辑式子…") { [weak self] in self?.activeSheet = .surface(edit: o.id) }]
            default:
                switch o.definition.kind {
                case .point: actions = [.segment,.line,.parallel,.perpendicular,.foot].map { spaceAction($0, ids) }
                case .polygon: actions = [spaceAction(.normalVector, ids), spaceAction(.intersection, ids)]
                case .line: actions = [spaceAction(.intersection, ids), spaceAction(.angle, ids)]
                default: break
                }
            }
            actions.append(.item(o.definition.kind == .text ? "编辑文字…" : "编辑标注…") { [weak self] in
                self?.editRequest = LabelEditRequest(target: .object(o.id))
            })
        } else {
            name = "\(ids.count) 个" + (kinds == [.point] ? "点" : "对象") + "：" + objs.prefix(4).map(\.name).joined(separator: "、")
            if kinds == [.point] {
                if ids.count == 2 {
                    actions = [.segment,.midpoint,.line,.ray,.vector].map { spaceAction($0, ids) }
                } else {
                    actions = [spaceAction(.polygon, ids + [o.id])]
                    if ids.count == 3 { actions += [spaceAction(.plane, ids), spaceAction(.angle, ids)] }
                }
            } else if ids.count == 2, kinds == [.point,.line] || kinds == [.point,.polygon] {
                let inputs = o.definition.kind == .point ? ids : Array(ids.reversed())
                let parallel: SpaceTool = kinds.contains(.line) ? .parallel : .parallelPlane
                actions = [.perpendicular, .foot, .perpSegment, parallel].map { spaceAction($0, inputs) }
            } else if ids.count == 2, kinds.isSubset(of: [.line,.polygon]) {
                actions = [spaceAction(.intersection, ids), spaceAction(.angle, ids)]
            }
        }
        func style<T: Equatable>(_ title: String, _ key: WritableKeyPath<Style,T>, _ choices: [(String,T)]) -> MenuEntry {
            let b = styleBinding(key, fallback: o.style[keyPath: key], action: title)
            return .submenu(title, choices.map { name,value in
                .item(name, checked: b.wrappedValue == value) { b.wrappedValue = value }
            })
        }
        var styles = [style("颜色", \.color, NamedColors.all)]
        if kinds.contains(.point) { styles.append(style("点大小", \.pointSize, [2,3,4,5,6].map { ("\($0)", Double($0)) })) }
        if !kinds.isSubset(of: [.point,.text]) {
            styles.append(style("粗细", \.lineWidth, [1.0,1.5,2,3,4].map { ("\($0)", $0) }))
            styles.append(style("线型", \.dash, [("实线", .solid),("虚线", .dashed),("点线", .dotted)]))
        }
        if !kinds.isDisjoint(with: [.polygon,.solid,.function]) {
            styles.append(style("填充", \.fillOpacity, [0,20,50,80,100].map { ("\($0)%", Double($0)/100) }))
        }
        let show = objs.contains { !$0.label.visible }, lock = objs.contains { !$0.locked }
        var appearance: [MenuEntry] = [.submenu("样式", styles)]
        if kinds != [.text] {
            appearance.append(.item(show ? "显示标签" : "隐藏标签") { [weak self] in self?.edit(set, action: "标签") { $0.label.visible = show } })
        }
        var common: [MenuEntry] = [
            .item("隐藏") { [weak self] in self?.edit(set, action: "隐藏") { $0.hidden = true }; self?.selection = [] },
            .item(lock ? "锁定位置" : "解锁") { [weak self] in self?.edit(set, action: "锁定") { $0.locked = lock } }]
        let parents = Set(objs.flatMap { $0.parents(in: scene, includeLabel: false) }).subtracting(set)
        let children = Set(scene.objects.filter { !$0.parents(in: scene, includeLabel: false).isDisjoint(with: set) }.map(\.id)).subtracting(set)
        if !parents.isEmpty { common.append(.item("选中父对象") { [weak self] in self?.selection = parents }) }
        if !children.isEmpty { common.append(.item("选中子对象") { [weak self] in self?.selection = children }) }
        common += [.item("拷贝（⌘C）", clipboard: .copy) { [weak self] in if let self { _ = SpaceFigure.copy(self) } },
                   .item("剪切（⌘X）", clipboard: .cut) { [weak self] in if let self, SpaceFigure.copy(self) { deleteSelection() } },
                   .item("删除") { [weak self] in self?.deleteSelection() }]
        return MenuEntry.object(name, actions: actions, appearance: appearance, common: common)
    }
}
#endif
