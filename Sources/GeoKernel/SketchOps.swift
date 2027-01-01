import Foundation

extension Sketch {
    // MARK: 查询

    public func index(of id: UUID) -> Int? { objects.firstIndex { $0.id == id } }
    public func object(_ id: UUID) -> GeoObject? { objects.first { $0.id == id } }
    public func contains(_ id: UUID) -> Bool { objects.contains { $0.id == id } }

    public subscript(id: UUID) -> GeoObject? {
        get { object(id) }
        set {
            guard let i = index(of: id) else { return }
            if let v = newValue { objects[i] = v } else { objects.remove(at: i) }
        }
    }

    /// 方程里的滑块按名字引用，复制片段和追踪依赖时再换成画板内的 id。named：式子里用到坐标、长度的图形也算
    private func parents(of obj: GeoObject, named: Bool = true) -> [UUID] {
        let used = named ? namedParents(of: obj.definition).filter { $0 != obj.id } : []
        guard case .implicit(let e, let polar) = obj.definition else { return used.isEmpty ? obj.parents : obj.parents + used }
        let names = ImplicitGeom.freeVariables(e, polar: polar)
        guard !names.isEmpty else { return used }
        return used + objects.compactMap { $0.kind == .slider && names.contains($0.name) ? $0.id : nil }
    }

    /// 所有祖先（不含自身）
    public func ancestors(of ids: Set<UUID>, named: Bool = true) -> Set<UUID> {
        var result = Set<UUID>()
        var stack = Array(ids)
        let byId = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) })
        while let id = stack.popLast() {
            guard let obj = byId[id] else { continue }
            for p in parents(of: obj, named: named) where !result.contains(p) {
                result.insert(p)
                stack.append(p)
            }
        }
        return result
    }

    /// 所有后代（不含自身）。利用拓扑序一次扫描即可；式子里用到后面图形的坐标时才多扫几遍
    public func descendants(of ids: Set<UUID>) -> Set<UUID> {
        var marked = ids
        var result = Set<UUID>()
        for obj in inReferenceOrder().objects where !marked.contains(obj.id) {
            if parents(of: obj).contains(where: marked.contains) {
                marked.insert(obj.id)
                result.insert(obj.id)
            }
        }
        return result
    }

    public func withImageLabels(_ ids: Set<UUID>) -> Set<UUID> {
        ids.union(objects.compactMap { o in
            guard o.kind == .text, let id = o.imageOwner, ids.contains(id) else { return nil }
            return o.id
        })
    }

    /// 拖动这些对象时实际要平移的自由对象（自身或祖先中未锁定的自由点 / 文本；按钮只移动自身，不连带拖动目标）
    public func freeHandles(for ids: Set<UUID>) -> Set<UUID> {
        let nonButtons = ids.filter { self[$0]?.kind != .button }
        let all = withImageLabels(ids).union(ancestors(of: nonButtons, named: false))   // 拖曲线不该把式子里用到的点也拖走
        return Set(objects.filter { all.contains($0.id) && $0.definition.isFree && !$0.locked }.map(\.id))
    }

    // MARK: 命名

    /// 名字是自动取的、图上又没写出来：别人要用这个名字时可以让出去。
    /// 画过线段、写过 x=2 以后，a 就被占了，再写 a=1、y=ax^2 不该说“已经有叫 a 的直线”
    static func givesWay(_ o: GeoObject) -> Bool {
        guard !o.label.visible, let c = o.name.first, o.name.count == 1 || o.name.dropFirst().first == "_" else { return false }
        switch o.kind {
        case .line: return c.isLowercase
        case .circle: return c == "c"
        case .function: return o.typed == nil && "pqrsuvw".contains(c)
        default: return false
        }
    }
    /// 真正占着的名字
    var heldNames: Set<String> { Set(objects.filter { !Self.givesWay($0) }.map(\.name)) }
    /// 要用 name 这个名字：占着它又能让的，换一个
    mutating func takeName(_ name: String) {
        guard let o = objects.first(where: { $0.name == name }), Self.givesWay(o) else { return }
        rename(o.id, to: nextName(for: o.kind))
    }

    public func nextName(for kind: ObjectKind) -> String {
        let used = Set(objects.map(\.name))
        func first(_ candidates: (Int) -> [String]) -> String {
            var round = 0
            while true {
                if let n = candidates(round).first(where: { !used.contains($0) }) { return n }
                round += 1
            }
        }
        let upper = (65...90).map { String(UnicodeScalar($0)!) }
        let lower = (97...122).map { String(UnicodeScalar($0)!) }
        switch kind {
        case .point:
            return first { r in upper.map { r == 0 ? $0 : "\($0)_\(r)" } }
        case .line:
            return first { r in lower.map { r == 0 ? $0 : "\($0)_\(r)" } }
        case .circle:
            return first { r in [r == 0 ? "c" : "c_\(r)"] }
        case .polygon:
            return first { r in ["poly\(r + 1)"] }
        case .text:
            return first { r in ["text\(r + 1)"] }
        case .image:
            return first { r in ["img\(r + 1)"] }
        case .ink:
            return first { r in ["ink\(r + 1)"] }
        case .button:
            return first { r in ["btn\(r + 1)"] }
        case .axes:
            return first { r in [r == 0 ? "axes" : "axes\(r + 1)"] }
        case .grid:
            return first { r in ["grid\(r + 1)"] }
        case .function:
            let fs = ["f", "g", "h", "p", "q", "r", "s", "u", "v", "w"]
            return first { r in fs.map { r == 0 ? $0 : "\($0)_\(r)" } }
        case .angle:
            return first { r in ["ang\(r + 1)"] }
        case .solid:
            return first { r in ["solid\(r + 1)"] }
        case .conic:
            return first { r in ["conic\(r + 1)"] }
        case .arc:
            return first { r in ["arc\(r + 1)"] }
        case .locus:
            return first { r in ["locus\(r + 1)"] }
        case .iteration:
            return first { r in ["iter\(r + 1)"] }
        case .sequence:
            let seqs = ["a", "b", "c", "u", "v", "d", "w"]
            return first { r in seqs.map { r == 0 ? $0 : "\($0)_\(r)" } }
        case .slider:
            let vars = ["a", "b", "k", "m", "n", "p", "q", "r", "s", "u", "v", "w"]
            return first { r in vars.map { r == 0 ? $0 : "\($0)_\(r)" } }
        }
    }

    // MARK: 修改

    /// 追加对象（父对象必须已存在，从而保持拓扑序）
    @discardableResult
    public mutating func add(_ def: Definition, name: String? = nil, style: Style? = nil,
                             label: LabelSpec? = nil, hidden: Bool = false, locked: Bool = false) -> UUID {
        let obj = GeoObject(name: name ?? nextName(for: def.kind), definition: def,
                            style: style, label: label, hidden: hidden, locked: locked)
        objects.append(obj)
        return obj.id
    }

    /// 添加立体图形，并为每个顶点生成可用于作图的点（名字冲突时自动改名）
    @discardableResult
    public mutating func addSolid(_ spec: SolidSpec, style: Style? = nil) -> UUID {
        let id = add(.solid(spec), style: style, label: LabelSpec(visible: false))
        syncSolidVertices(id)
        return id
    }

    /// 让立体图形的顶点对象与当前参数一致（例如棱柱边数改变后增删顶点）
    public mutating func syncSolidVertices(_ id: UUID) {
        guard case .solid(let spec)? = self[id]?.definition else { return }
        let names = SolidBuilder.vertexNames(spec)
        let geo = SolidBuilder.build(spec)
        var existing: [Int: UUID] = [:]
        for o in objects {
            if case .solidVertex(let sid, let i) = o.definition, sid == id { existing[i] = o.id }
        }
        let extra = Set(existing.filter { $0.key >= names.count }.map(\.value))
        if !extra.isEmpty { remove(extra) }
        for (i, n) in names.enumerated() where existing[i] == nil {
            let name = objects.contains { $0.name == n } ? nextName(for: .point) : n
            // 标注位置由渲染时自动计算（避开连到该顶点的棱）
            add(.solidVertex(solid: id, index: i), name: name, label: LabelSpec(offset: .zero, auto: true))
        }
        _ = geo
    }

    /// 确保每个坐标轴对象都有对应的 x 轴、y 轴直线（它们不单独绘制，只用于作图）
    @discardableResult
    public mutating func ensureAxisLines() -> Bool {
        var changed = false
        for axes in objects where axes.kind == .axes {
            for axis in 0..<2 {
                let exists = objects.contains {
                    if case .axisLine(let a, let i) = $0.definition { return a == axes.id && i == axis }
                    return false
                }
                if exists { continue }
                let want = axis == 0 ? "x轴" : "y轴"
                let name = objects.contains { $0.name == want } ? nextName(for: .line) : want
                // 紧跟在坐标轴之后插入，保持拓扑序
                let obj = GeoObject(name: name, definition: .axisLine(axes: axes.id, axis: axis),
                                    style: axes.style, label: LabelSpec(visible: false))
                if let i = index(of: axes.id) { objects.insert(obj, at: min(i + 1 + axis, objects.count)) } else { objects.append(obj) }
                changed = true
            }
        }
        return changed
    }

    /// 可以作变换的对象类型
    public static func isTransformable(_ o: GeoObject) -> Bool {
        switch o.kind {
        case .point, .line, .circle, .polygon, .conic, .arc, .angle, .solid, .locus, .function: return true
        case .image:
            if case .image(let s) = o.definition { return s.space == nil }
            return true
        case .axes, .grid, .text, .slider, .ink, .button, .iteration, .sequence: return false
        }
    }

    /// 对一组对象作变换，生成它们的像。尽量保持构造关系：
    /// 线段 AB 的像是像点 A′B′ 之间的线段，多边形的像由像点组成，其余对象直接对几何作变换。
    /// 选中多边形时自动带上它的顶点和边。返回新对象的 id（按创建顺序）。
    @discardableResult
    public mutating func applyTransform(_ ids: Set<UUID>, _ t: TransformSpec) -> [UUID] {
        var set = ids
        for o in objects where ids.contains(o.id) {
            if case .polygon(let pts) = o.definition {
                set.formUnion(pts)
                let pairs = Set(pts.indices.map { Set([pts[$0], pts[($0 + 1) % pts.count]]) })
                for e in objects {
                    if case .lineThrough(let a, let b, .segment) = e.definition, pairs.contains([a, b]) { set.insert(e.id) }
                }
            }
        }
        // 镜像会反转方向
        let reverses: Bool = { if case .reflectLine = t { return true }; return false }()
        var img: [UUID: UUID] = [:]
        var created: [UUID] = []
        // 反演不把线变成线；矩阵不把圆变成圆。这些只能对几何作变换，不能只变几个点
        let bends: Bool = { if case .invert = t { return true }; return false }(), skews = t.changesKind
        let candidates = objects.filter { set.contains($0.id) && Sketch.isTransformable($0) && !(bends && [.angle, .solid, .image].contains($0.kind)) }
        for o in candidates {
            func i(_ x: UUID) -> UUID? { img[x] }
            let def: Definition
            switch o.definition {
            case _ where bends: def = .transformed(source: o.id, transform: t, kind: t.defaultKind(for: o))
            case .circle, .circle3, .arc:
                guard !skews else { def = .transformed(source: o.id, transform: t, kind: t.defaultKind(for: o)); break }
                def = pointImage(o, img, reverses) ?? .transformed(source: o.id, transform: t, kind: o.kind)
            case .lineThrough(let a, let b, let k) where i(a) != nil && i(b) != nil:
                def = .lineThrough(a: i(a)!, b: i(b)!, kind: k)
            case .midpoint(let a, let b) where i(a) != nil && i(b) != nil:
                def = .midpoint(a: i(a)!, b: i(b)!)
            case .polygon(let pts) where pts.allSatisfy({ i($0) != nil }):
                def = .polygon(points: pts.map { i($0)! })
            case .angleMark(let a, let v, let c, let r) where i(a) != nil && i(v) != nil && i(c) != nil:
                def = .angleMark(a: i(a)!, vertex: i(v)!, c: i(c)!, radius: r)
            default:
                def = .transformed(source: o.id, transform: t, kind: t.defaultKind(for: o))
            }
            let want = o.name + "'"
            // 函数的像不叫 f'（那是导函数），也不沿用方程标注
            let name = o.kind == .function || def.kind != o.kind || objects.contains { $0.name == want } ? nextName(for: o.kind) : want
            var label = o.label
            if o.kind == .function { label.text = nil; label.visible = false }
            if let text = label.text, !text.isEmpty { label.text = text + "'" }
            let id = add(def, name: name, style: o.style, label: label, hidden: o.hidden)
            img[o.id] = id
            created.append(id)
        }
        if skews { settleImageKinds(created) }
        return created
    }

    /// 圆、圆弧的像由像点组成（相似变换）
    private func pointImage(_ o: GeoObject, _ img: [UUID: UUID], _ reverses: Bool) -> Definition? {
        switch o.definition {
        case .circle(let c, let p):
            guard let c = img[c], let p = img[p] else { return nil }
            return .circle(center: c, through: p)
        case .circle3(let a, let b, let c):
            guard let a = img[a], let b = img[b], let c = img[c] else { return nil }
            return .circle3(a: a, b: b, c: c)
        case .arc(let c, let s, let e, let sector):
            guard let c = img[c], let s = img[s], let e = img[e] else { return nil }
            return .arc(center: c, start: reverses ? e : s, end: reverses ? s : e, sector: sector)
        default: return nil
        }
    }

    /// 反演、矩阵变换的像是哪一类，要算出来才知道（例如过反演中心的圆变成直线）
    mutating func settleImageKinds(_ ids: [UUID]) {
        // 像的像：前一个定了类型，后一个才算得对，所以按顺序一次定完（几何和类型无关，算一遍就够）
        let solved = Solver.solve(self)
        for id in ids {
            guard let o = self[id], case .transformed(let s, let t, let k) = o.definition, t.changesKind,
                  let now = solved.geometry[id]?.imageKind, now != k else { continue }
            self[id]?.definition = .transformed(source: s, transform: t, kind: now)
        }
    }

    /// 删除对象及其所有后代（按钮不连带删除，仅从其目标列表移除被删对象），返回实际删除的 id
    @discardableResult
    public mutating func remove(_ ids: Set<UUID>) -> Set<UUID> {
        var all = ids
        for obj in inReferenceOrder().objects where !all.contains(obj.id) && obj.kind != .button {
            if parents(of: obj).contains(where: all.contains) {
                all.insert(obj.id)
            }
        }
        objects.removeAll { all.contains($0.id) }
        for i in objects.indices {
            if case .button(var spec) = objects[i].definition {
                spec.removeTargets(all)
                objects[i].definition = .button(spec)
            }
        }
        return all
    }

    // MARK: 模板片段

    /// 取出这些对象及其全部祖先（保持顺序），用于保存模板
    public func extract(_ ids: Set<UUID>) -> [GeoObject] {
        var all = withImageLabels(ids).union(ancestors(of: ids))
        // 按条件显示的，条件里用到的图形也带上
        let more = Set(objects.filter { all.contains($0.id) && $0.showWhen != nil }.flatMap { namedParents(in: ShowCondition.sides($0.showWhen!.text)) })
        if !more.isSubset(of: all) { all.formUnion(more); all.formUnion(ancestors(of: more)) }
        return objects.filter { all.contains($0.id) }
    }

    /// 只看得见这些对象的样子（拷贝所选时画图用）；nil 不变
    public func showing(only: Set<UUID>?) -> Sketch {
        guard let only else { return self }
        var s = self
        for i in s.objects.indices where !only.contains(s.objects[i].id) { s.objects[i].hidden = true }
        return s
    }

    /// 插入一组对象：重新分配 id、重映射依赖、避免重名。返回新对象的 id。
    /// bound：片段里的这些对象不插入，换成画板上已有的（自定义工具的已知对象）
    @discardableResult
    public mutating func insert(_ fragment: [GeoObject], skipDuplicateAxes: Bool = true, bound: [UUID: UUID] = [:]) -> [UUID] {
        insertMapped(fragment, skipDuplicateAxes: skipDuplicateAxes, bound: bound).ids
    }

    /// 同 insert，另外返回片段里的对象各自成了画板上的哪一个（含 bound）
    @discardableResult
    public mutating func insertMapped(_ fragment: [GeoObject], skipDuplicateAxes: Bool = true, bound: [UUID: UUID] = [:]) -> (ids: [UUID], map: [UUID: UUID]) {
        var map = bound
        var newIds: [UUID] = []
        var renamed: [String: String] = [:]
        // 已有坐标系：片段里的坐标系和轴线都换成已有的
        let axes = skipDuplicateAxes ? objects.first { $0.kind == .axes }?.id : nil
        for var obj in fragment where bound[obj.id] == nil {
            if let axes {
                if obj.kind == .axes { map[obj.id] = axes; continue }
                if case .axisLine(_, let i) = obj.definition,
                   let mine = objects.first(where: { $0.definition == .axisLine(axes: axes, axis: i) }) { map[obj.id] = mine.id; continue }
            }
            let newId = UUID()
            map[obj.id] = newId
            obj.id = newId
            obj.imageOwner = obj.imageOwner.flatMap { map[$0] }
            obj.definition = obj.definition.remapped(map)
            // 依赖缺失（被跳过的对象）则丢弃
            guard obj.parents.allSatisfy({ contains($0) }) else { continue }
            if objects.contains(where: { $0.name == obj.name }) {
                let name = SmartSnap.isHelper(obj) ? SmartSnap.nextHelperName(self) : nextName(for: obj.kind)
                renamed[obj.name] = name
                obj.name = name
            }
            objects.append(obj)
            newIds.append(newId)
        }
        // 换成画板上已有对象的：名字也换成那个对象的
        for o in fragment { if let id = bound[o.id], let n = self[id]?.name, n != o.name { renamed[o.name] = n } }
        // 改了名的，片段内部的引用（动态文本、滑块变量、式子里的坐标）跟着改
        if !renamed.isEmpty {
            let mine = Set(newIds)
            let byNew = Dictionary(objects.filter { mine.contains($0.id) }.map { ($0.name, $0.kind) }, uniquingKeysWith: { a, _ in a })
            renameReferences(renamed, in: mine)
            let names = Set(fragment.map(\.name))
            let calls = Set(renamed.filter { byNew[$0.value] == .function }.keys)
            let variables = renamed.filter { byNew[$0.value] == .slider || byNew[$0.value] == .angle }
            for i in objects.indices where mine.contains(objects[i].id) {
                if let t = objects[i].label.text { objects[i].label.text = Self.renamingDynamic(t, renamed, calls: calls) }
                if !variables.isEmpty {
                    objects[i].definition = objects[i].definition.renamingSliders(variables, known: names)
                    objects[i].mapCondition { Self.replacing($0, variables, calls: [], products: true, known: names) }
                }
            }
        }
        ensureAxisLines()
        return (newIds, map)
    }

    /// 重新排成拓扑序（父对象在前），尽量保持原有相对顺序。
    /// 用于修改了对象的依赖关系之后（例如把自由点附着到后画的线上）。
    public mutating func sortTopologically() {
        var placed = Set<UUID>()
        var result: [GeoObject] = []
        var remaining = objects
        var used = Dictionary(objects.map { ($0.id, namedParents(of: $0.definition)) }, uniquingKeysWith: { a, _ in a }).filter { !$0.value.isEmpty }
        while !remaining.isEmpty {
            var next: [GeoObject] = []
            for o in remaining {
                if o.parents.allSatisfy(placed.contains), used[o.id]?.allSatisfy(placed.contains) != false {
                    result.append(o)
                    placed.insert(o.id)
                } else {
                    next.append(o)
                }
            }
            // 式子里的引用绕成了圈：放开一个，别的照常排
            if next.count == remaining.count, let o = next.first(where: { used[$0.id] != nil && $0.parents.allSatisfy(placed.contains) }) {
                used[o.id] = nil
                continue
            }
            if next.count == remaining.count {   // 有环或引用缺失：原样放回，避免丢对象
                result += next
                break
            }
            remaining = next
        }
        objects = result
    }

    /// 检查拓扑序和引用完整性
    public var isWellFormed: Bool {
        var seen = Set<UUID>()
        for o in objects {
            guard o.parents.allSatisfy(seen.contains), !seen.contains(o.id) else { return false }
            seen.insert(o.id)
        }
        return true
    }

    // MARK: 描述

    public func describe(_ obj: GeoObject) -> String {
        func n(_ id: UUID) -> String { object(id)?.name ?? "?" }
        switch obj.definition {
        case .freePoint: return obj.locked ? "固定点" : "自由点"
        case .pointOnLine(let l, _): return "\(n(l)) 上的点"
        case .pointOnCircle(let c, _):
            // 定长线段的终点：所在的圆是隐藏的辅助圆
            if let circle = object(c), circle.hidden, case .circleRadius(let center, let r) = circle.definition {
                return "到 \(n(center)) 的距离为 \(r) 的点"
            }
            return "\(n(c)) 上的点"
        case .midpoint(let a, let b): return "\(n(a))\(n(b)) 的中点"
        case .intersection(let a, let b, _): return "\(n(a)) 与 \(n(b)) 的交点"
        case .lineThrough(let a, let b, let k):
            switch k {
            case .segment: return "线段 \(n(a))\(n(b))"
            case .ray: return "射线 \(n(a))\(n(b))"
            case .line: return "直线 \(n(a))\(n(b))"
            case .vector: return "向量 \(n(a))\(n(b))"
            }
        case .perpendicular(let l, let p): return "过 \(n(p)) 垂直于 \(n(l)) 的直线"
        case .parallel(let l, let p): return "过 \(n(p)) 平行于 \(n(l)) 的直线"
        case .perpendicularBisector(let a, let b): return "\(n(a))\(n(b)) 的垂直平分线"
        case .angleBisector(let a, let v, let c): return "∠\(n(a))\(n(v))\(n(c)) 的平分线"
        case .tangent(let c, let p, _): return "过 \(n(p)) 的 \(n(c)) 的切线"
        case .tangentPoint(let t): return "\(n(t)) 的切点"
        case .circle(let c, let t): return "以 \(n(c)) 为圆心、过 \(n(t)) 的圆"
        case .triangleCenter(let a, let b, let c, let k): return "△\(n(a))\(n(b))\(n(c)) 的\(k.title)"
        case .incircle(let a, let b, let c): return "△\(n(a))\(n(b))\(n(c)) 的内切圆"
        case .compassCircle(let o, let a, let b): return "以 \(n(o)) 为圆心、\(n(a))\(n(b)) 为半径的圆"
        case .functionPoint(let c, let k, let i): return "\(n(c)) 的第 \(i + 1) 个\(k.title)"
        case .region(let u, let l, let a, let b):
            return "\(n(u)) 与 \(l.map(n) ?? "x 轴") 之间（x 从 \(MathText.plain(a)) 到 \(MathText.plain(b))）的区域"
        case .circleRadius(let c, let r): return "以 \(n(c)) 为圆心、半径为 \(MathText.plain(r)) 的圆"
        case .footPoint(let p, let a, let b): return "\(n(p)) 到 \(n(a))\(n(b)) 的垂足"
        case .divisionPoint(let a, let b, let k, let i): return "\(n(a))\(n(b)) 的 \(k) 等分点（第 \(i) 个）"
        case .curveDivision(let c, let k, let i, _): return "\(n(c)) 的 \(k) 等分点（第 \(i) 个）"
        case .fillRegion(let c, let seeds, _): return seeds.count > 1 ? "\(c.map(n).joined(separator: "、")) 围成的 \(seeds.count) 块区域" : "\(c.map(n).joined(separator: "、")) 围成的区域"
        case .fillArea(let op, let s): return op == .difference ? "\(s.first.map(shapeName) ?? "") 挖去 \(s.dropFirst().map(shapeName).joined(separator: "、"))" : s.map(shapeName).joined(separator: "、") + " 的公共部分"
        case .regularVertex(let a, let b, let k, _): return "以 \(n(a))\(n(b)) 为边的正\(k)边形的顶点"
        case .circle3(let a, let b, let c): return "过 \(n(a))、\(n(b))、\(n(c)) 的圆"
        case .polygon(let pts): return "多边形 " + pts.map(n).joined()
        case .axes: return "坐标轴"
        case .grid(let g): return g.hasAxes ? "坐标轴（\(g.columns) × \(g.rows) 格）" : "网格（\(g.columns) × \(g.rows) 格）"
        case .image(let s): return s.space == nil ? "图片" : "三维场景"
        case .ink(let s): return s.highlighter ? "荧光笔笔迹" : "笔迹"
        case .button(let s):
            switch s.action {
            case .toggle: return "显示 / 隐藏按钮"
            case .animate: return "动画按钮"
            case .move: return "移动按钮"
            case .series(_, let sim): return sim ? "系列按钮（同时）" : "系列按钮（依次）"
            }
        case .text: return "文本"
        case .function(let e, _, _): return "函数 y = \(MathText.plain(e))"
        case .piecewise(let spec):
            let p = spec.periodInterval
            return p.isEmpty ? "分段函数（\(spec.pieces.count) 段）" : "分段函数（\(spec.pieces.count) 段，周期区间 \(MathText.plain(p))）"
        case .parametric(let x, let y, _, _): return "参数曲线 (\(x), \(y))"
        case .implicit(let e, _): return "隐函数曲线 \(MathText.plain(e))"
        case .polarCurve(let e, _, _): return "极坐标曲线 r = \(MathText.plain(e))"
        case .polarPoint(let o, let r, let a): return "从 \(o.map(n) ?? "原点") 出发、长 \(MathText.plain(r))、方向 \(MathText.plain(a))° 的点"
        case .computedPoint(let x, let y): return "坐标为 (\(x), \(y)) 的点"
        case .harmonicPoint(let a, let b, let c): return "\(n(c)) 关于 \(n(a))、\(n(b)) 的调和点"
        case .harmonicLine(let a, let b, let c): return "\(n(c)) 关于 \(n(a))、\(n(b)) 的调和线"
        case .curvePiece(let c, let f, let t, _, _): return "\(n(c)) 从 \(f.map(n) ?? "端点") 到 \(t.map(n) ?? "端点") 的一段"
        case .pointOnCurve(let c, _): return "\(n(c)) 上的点"
        case .angleMark(let a, let v, let c, _): return "∠\(n(a))\(n(v))\(n(c))"
        case .solid(let spec): return spec.kind.title
        case .solidVertex(let sid, _): return "\(n(sid)) 的顶点"
        case .axisLine(_, let i): return i == 0 ? "x 轴" : "y 轴"
        case .ellipse(let a, let b, _): return "以 \(n(a))、\(n(b)) 为焦点的椭圆"
        case .hyperbola(let a, let b, _): return "以 \(n(a))、\(n(b)) 为焦点的双曲线"
        case .parabola(let f, let d): return "焦点 \(n(f))、准线 \(n(d)) 的抛物线"
        case .conicEquation(let k, _, _, _, _, _): return k.title + "（标准方程）"
        case .arc(let c, let a, let b, let s): return (s ? "扇形 " : "圆弧 ") + "\(n(c))：\(n(a))→\(n(b))"
        case .transformed(let s, let t, _): return "\(n(s)) 的\(t.title)像"
        case .slider(let v, let lo, let hi, _, _, _): return "滑块 \(AxesLayoutFormat.format(v))（\(AxesLayoutFormat.format(lo)) ~ \(AxesLayoutFormat.format(hi))）"
        case .locus(let t, let d, _): return "\(n(t)) 随 \(n(d)) 运动的轨迹"
        case .iteration(let spec):
            let d = MathText.plain(spec.depth)
            return spec.maps.count > 1 ? "迭代（深度 \(d)，\(spec.maps.count) 组对应）" : "迭代（深度 \(d)）"
        case .sequence(let spec):
            let styleTitle = spec.effectiveStyle.title
            switch spec.mode {
            case .explicit:
                return "数列 aₙ = \(MathText.plain(spec.expr))（\(styleTitle)）"
            case .recursive:
                // a_n、a_{n-1} 写成 aₙ、aₙ₋₁
                var e = spec.expr.replacingOccurrences(of: "_{n}", with: "ₙ")
                for (a, b) in [("1", "₁"), ("2", "₂"), ("3", "₃")] { e = e.replacingOccurrences(of: "_{n-\(a)}", with: "ₙ₋\(b)") }
                e = e.replacingOccurrences(of: "_n", with: "ₙ")
                return "递推数列 aₙ₊₁ = \(MathText.plain(e))（\(styleTitle)）"
            }
        case .solidEdgePoint(let s, _, _, _): return "\(n(s)) 棱上的点"
        case .solidSurfacePoint(let s, _, let t):
            if t <= 0 { return "\(n(s)) 下底面圆周上的点" }
            if t >= 1 {
                if case .solid(let spec)? = self[s]?.definition, spec.kind == .cone { return "\(n(s)) 的顶点" }
                return "\(n(s)) 上底面圆周上的点"
            }
            return "\(n(s)) 母线上的点"
        case .section(let a, let b, let c): return "过 \(n(a))、\(n(b))、\(n(c)) 的截面"
        }
    }

    /// 同 describe，式子写成 $…$，给能排公式的地方用（属性栏）
    public func describeMath(_ obj: GeoObject) -> String {
        func m(_ s: String) -> String { MathFieldLatex.fromScript(s) }
        switch obj.definition {
        case .function(let e, _, _): return "函数 $y=\(m(e))$"
        case .parametric(let x, let y, _, _): return "参数曲线 $(\(m(x)),\\,\(m(y)))$"
        case .implicit(let e, _): return "隐函数曲线 $\(m(e))$"
        case .polarCurve(let e, _, _): return "极坐标曲线 $r=\(m(e))$"
        case .computedPoint(let x, let y): return "坐标为 $(\(m(x)),\\,\(m(y)))$ 的点"
        case .circleRadius(let c, let r): return "以 \(self[c]?.name ?? "?") 为圆心、半径为 $\(m(r))$ 的圆"
        case .sequence(let spec):
            let style = spec.effectiveStyle.title
            return spec.mode == .explicit ? "数列 $a_n=\(m(spec.expr))$（\(style)）" : "递推数列 $a_{n+1}=\(m(spec.expr))$（\(style)）"
        case .axisLine(_, let i): return i == 0 ? "$x$ 轴" : "$y$ 轴"
        default: return describe(obj)
        }
    }
}


/// 把表达式里的 LaTeX 写法换成可读的纯文本（用于属性栏里的描述）：\sqrt{7} → √7，\frac{a}{b} → a/b，\pi → π
public enum MathText {
    public static func plain(_ s: String) -> String {
        var t = s
        // 1. 先换符号（π、θ、⌊⌋…），后面去括号时它们才算“单个字符”
        for (a, b) in [("\\left", ""), ("\\right", ""), ("\\cdot", "·"), ("\\times", "×"), ("\\div", "÷"),
                       ("\\pi", "π"), ("\\theta", "θ"), ("\\alpha", "α"), ("\\beta", "β"),
                       ("\\lfloor", "⌊"), ("\\rfloor", "⌋"), ("\\lceil", "⌈"), ("\\rceil", "⌉"), ("\\bmod", " mod ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        // 2. 结构由内向外展开：每条规则只处理不含花括号的最内层，反复执行直到没有变化
        let rules: [(String, String)] = [
            (#"\^\{([^{}]*)\}"#, "^($1)"),
            (#"\\sqrt\[([^{}\[\]]*)\]\{([^{}]*)\}"#, "$1√($2)"),
            (#"\\sqrt\{([^{}]*)\}"#, "√($1)"),
            (#"\\[dt]?frac\{([^{}]*)\}\{([^{}]*)\}"#, "($1)/($2)"),
            (#"\\(?:operatorname|mathrm|text)\{([^{}]*)\}"#, "$1"),
        ]
        for _ in 0..<12 {
            let before = t
            for (pattern, template) in rules {
                guard let r = try? NSRegularExpression(pattern: pattern) else { continue }
                t = r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: template)
            }
            if t == before { break }
        }
        // 3. 单个字符、数字或 x^2 这种简单幂外面的括号去掉：√(7) → √7，(π)/(2) → π/2
        if let r = try? NSRegularExpression(pattern: #"\(([A-Za-z0-9.πθαβ]+)\)"#) {
            t = r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "$1")
        }
        t = t.replacingOccurrences(of: "\\", with: "")
        return t.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
    }
}
