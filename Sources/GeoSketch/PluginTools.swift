import Foundation
import GeoKernel

@MainActor
extension EditorModel {
    var plugins: PluginStore { .shared }

    /// 现在用着的自定义工具：工具栏上选的那个，或“自定义工具”里上次用的
    var customTool: Plugin.Tool? {
        if case .plugin(let id) = tool { return PluginRegistry.entry(id)?.tool }
        return plugins.current
    }
    private static let noTool = "还没有自定义工具：选中作好的图形，右键“把所选做成自定义工具”，或在右侧导入插件"

    /// 自定义工具的一次单击：依次选好已知对象，选齐就作出来
    func customToolClick(at p: CGPoint, point: (CGPoint) -> UUID) {
        guard let t = customTool else { status.message = Self.noTool; return }
        let all: [GeoObject], known: [GeoObject]
        do { (all, known) = try plugins.objects(t) } catch { status.message = (error as? LocalizedError)?.errorDescription ?? "这个工具用不了"; return }
        if pending.count >= known.count { pending = [] }
        if pending.isEmpty { toolParts = [:] }
        let want = known[pending.count]
        let id: UUID
        var bound = boundParts(known)
        if let line = Plugin.Tool.guide(want, in: all) {
            let hit = hitTest(p, kinds: [.point])
            if let hit, pending.contains(hit) { return }
            guard let q = guidedPoint(line, all, &bound, at: snap(viewport.toWorld(p)).point, hit: hit, in: &document.sketch) else { return }
            toolParts = bound
            id = q
        } else if want.kind == .point { id = point(p) } else {
            // 圆弧、曲线这些能互相代替的不分得太细
            guard let hit = hitTest(p, kinds: [want.kind]) else { status.message = "这一步要选\(Self.kindName(want.kind))（对应 \(want.name)）"; return }
            id = hit
        }
        if pending.contains(id) { return }
        pending.append(id)
        guard pending.count == known.count else { return }
        bound[want.id] = id
        let made = finishTool(all, known, &bound, in: &document.sketch) + toolParts.values.filter { !pending.contains($0) }
        toolParts = [:]
        finishSession(t.name, created: nil)
        selection = Set(made.filter { sketch[$0]?.hidden == false })
        if made.contains(where: { if case .undefined? = geometry[$0] { return true }; return false }) { status.message = "有的图形在这个位置作不出来（比如三点共线，或参数里的名字画板上没有）" }
    }

    /// 选好的已知对象，和已经放进画板的部分
    private func boundParts(_ known: [GeoObject]) -> [UUID: UUID] {
        toolParts.filter { sketch.contains($0.value) }.merging(zip(known.map(\.id), pending)) { _, b in b }
    }

    /// 把工具的一部分放进画板。自动建的辅助对象画板上有同样的就直接用，不越积越多
    private func put(_ part: [GeoObject], of all: [GeoObject], _ bound: inout [UUID: UUID], in s: inout Sketch) -> [UUID] {
        for o in part where bound[o.id] == nil && SmartSnap.isHelper(o) && o.parents.allSatisfy({ bound[$0] != nil }) {
            let d = o.definition.remapped(bound)
            if let old = s.objects.first(where: { $0.definition == d && SmartSnap.isHelper($0) }) { bound[o.id] = old.id }
        }
        let ids = Set(part.map(\.id))
        let r = s.insertMapped(all.filter { ids.contains($0.id) || bound[$0.id] != nil }, bound: bound)
        bound = r.map
        return r.ids
    }

    /// 沿吸附方向取的点：先把那条隐藏的线放好，再取线上离 w 最近的点。hit：鼠标指着的点，正好在线上就用它
    private func guidedPoint(_ line: UUID, _ all: [GeoObject], _ bound: inout [UUID: UUID], at w: Vec2, hit: UUID?, in s: inout Sketch) -> UUID? {
        let need = Sketch(objects: all).extract([line])
        _ = put(need, of: all, &bound, in: &s)
        let g = Solver.evaluate(s)
        guard let id = bound[line], case .line(let l)? = g[id] else { return nil }
        if let hit, let q = g[hit]?.asPoint, l.distance(to: q) < 1e-9 * max(1, q.length) { return hit }
        return s.add(.pointOnLine(line: id, t: l.clamp(l.parameter(of: w))))
    }

    private func finishTool(_ all: [GeoObject], _ known: [GeoObject], _ bound: inout [UUID: UUID], in s: inout Sketch) -> [UUID] {
        // 工具里的文字、滑块、按钮：相对第一个已知点摆放
        let sample = Solver.evaluate(Sketch(objects: all)), now = Solver.evaluate(s)
        let pairs = known.compactMap { k -> (from: Vec2, to: Vec2)? in
            func anchor(_ g: Geometry?) -> Vec2? { g?.asPoint ?? g?.asCircle?.center }
            guard let a = anchor(sample[k.id]), let id = bound[k.id], let b = anchor(now[id]) else { return nil }
            return (a, b)
        }
        let shift = pairs.first.map { $0.to - $0.from } ?? .zero
        // 辅助点跟着已知点一起平移、旋转、缩放：头两个已知点在示例里和画板上的位置定出怎么变
        var turn = Vec2(1, 0)
        if let a = pairs.first, let b = pairs.dropFirst().first(where: { ($0.from - a.from).length > 1e-9 && ($0.to - a.to).length > 1e-9 }) {
            let u = b.from - a.from, v = b.to - a.to, d = u.dot(u)
            turn = Vec2(u.dot(v) / d, (u.x * v.y - u.y * v.x) / d)
        }
        let placed = all.map { o in
            var o = o
            if Plugin.Tool.placedKinds.contains(o.kind) { o.definition = o.definition.translated(by: shift) }
            guard bound[o.id] == nil, !Plugin.Tool.isFixed(o) else { return o }
            if case .freePoint(let x, let y) = o.definition, let a = pairs.first {
                let q = Vec2(x, y) - a.from
                o.definition = .freePoint(x: a.to.x + turn.x * q.x - turn.y * q.y, y: a.to.y + turn.x * q.y + turn.y * q.x)
            } else if case .pointOnLine(let l, let t) = o.definition, Plugin.Tool.guide(o, in: all) != nil {
                o.definition = .pointOnLine(line: l, t: t * turn.length)   // 沿吸附方向取的：方向不变，远近跟着缩放
            }
            return o
        }
        return put(placed, of: placed, &bound, in: &s)
    }

    /// 只差最后一个点时，按鼠标位置先作出来看看（不改画板）
    var customToolPreview: (sketch: Sketch, geometry: [UUID: Geometry], made: Set<UUID>)? {
        guard tool.isCustom, case .none = drag, let m = mouseScreen, let t = customTool, let (all, known) = try? plugins.objects(t),
              pending.count == known.count - 1, let want = known.last, want.kind == .point else { return nil }
        let hit = hitTest(m, kinds: [.point])
        if let hit, pending.contains(hit) { return nil }
        var bound = boundParts(known)
        // 只带上用得到的对象，画板再大也不慢
        var s = Sketch(objects: sketch.extract(Set(bound.values).union(hit.map { [$0] } ?? []).union(sketch.objects.filter { $0.kind == .slider }.map(\.id))))
        let before = Set(s.objects.map(\.id)), w = snap(viewport.toWorld(m)).point
        if let line = Plugin.Tool.guide(want, in: all) {
            guard let q = guidedPoint(line, all, &bound, at: w, hit: hit, in: &s) else { return nil }
            bound[want.id] = q
        } else {
            let q = smart?.point ?? w
            bound[want.id] = hit ?? s.add(.freePoint(x: q.x, y: q.y))
        }
        _ = finishTool(all, known, &bound, in: &s)
        return (s, Solver.solve(s).geometry, Set(s.objects.map(\.id)).subtracting(before))
    }

    var customToolHint: String {
        guard let t = customTool else { return Self.noTool }
        guard let known = try? plugins.objects(t).inputs else { return "“\(t.name)”的参数用不了，在右侧改一下" }
        let o = known[min(pending.count, known.count - 1)]
        return "\(t.name)：选\(Self.kindName(o.kind)) \(o.name)（\(pending.count)/\(known.count)）"
    }

    static func kindName(_ k: ObjectKind) -> String {
        switch k {
        case .point: return "点"
        case .line: return "线"
        case .circle: return "圆"
        case .polygon: return "多边形"
        case .arc: return "圆弧"
        case .conic: return "圆锥曲线"
        default: return "曲线"
        }
    }

    /// 所选图形能不能做成工具：它们要由自由点作出来
    var canMakeTool: Bool {
        let picked = toolObjects()
        return picked.contains { !$0.definition.isFree && !SmartSnap.isHelper($0) } && picked.allSatisfy { !$0.definition.isFree || $0.kind == .point || Plugin.Tool.placedKinds.contains($0.kind) }
            && !Plugin.Tool.pickable(picked).isEmpty
    }

    /// 所选图形和它们依赖的对象。吸附水平、竖直时借用的坐标轴换成隐藏的基准线，工具里不带坐标系
    private func toolObjects() -> [GeoObject] {
        var s = sketch
        let count = s.objects.count
        for i in 0..<count {
            guard SmartSnap.isHelper(s.objects[i]), case .parallel(let l, let p) = s.objects[i].definition, case .axisLine(_, let axis)? = s[l]?.definition else { continue }
            let base = SmartSnap.fixedBaseline(axis, in: &s)
            s.objects[i].definition = .parallel(line: base, point: p)
        }
        // 后加的基准线放到最前面：脚本里要先写被依赖的
        let added = Array(s.objects[count...])
        s.objects = added + s.objects[..<count]
        return s.extract(selection)
    }

    /// 把所选图形连同它们依赖的对象存成工具：自由点和沿吸附方向取的点是已知，按画的先后依次单击；式子里用到的滑块变成参数
    func makeToolFromSelection() {
        guard canMakeTool else { return }
        var objs = toolObjects()
        let inputs = Plugin.Tool.pickable(objs).map(\.name)
        let kept = Set(objs.map(\.name))
        var params: [Plugin.Param] = [], used = Set<String>()
        for o in objs { used.formUnion(sketch.sliderNames(usedBy: o)) }
        for s in sketch.objects where s.kind == .slider && used.contains(s.name) && !kept.contains(s.name) {
            guard case .slider(let v, let lo, let hi, _, _, _) = s.definition else { continue }
            let n = Plugin.Param(name: "p\(params.count + 1)", title: s.name, value: AxesLayoutFormat.format(v, decimals: 6), min: lo, max: hi)
            params.append(n)
            for i in objs.indices { objs[i].replaceVariable(s.name, with: "(@\(n.name))", known: Set(sketch.objects.map(\.name))) }
        }
        let n = plugins.mine.tools.count + 1
        let t = Plugin.Tool(name: "我的工具 \(n)", inputs: inputs, script: ConstructionScript.export(objs), params: params.isEmpty ? nil : params)
        do { _ = try t.objects() } catch { status.message = (error as? LocalizedError)?.errorDescription ?? "这些图形做不成工具"; return }
        plugins.changeMine { $0.append(t) }
        plugins.currentID = t.id
        WorkspaceStore.shared.show([t.id])
        selection = []
        tool = .plugin(t.id)
        status.message = "做好了，按钮在工具栏的“我的工具”里：依次单击 \(inputs.joined(separator: "、")) 就会作出同样的图" + (params.isEmpty ? "" : "，\(params.map(\.shownTitle).joined(separator: "、")) 在右侧改") + (inputs.count > 1 ? "。不想点的点在右侧关掉，会自动摆好" : "") + "。名字也在右侧改"
    }

    /// 停用、移除之后，正用着的工具没了就回到“自定义工具”
    private func leaveMissingTool() { if case .plugin(let id) = tool, PluginRegistry.entry(id) == nil { tool = .custom } }
    func removePlugin(_ id: String) {
        let gone = plugins.plugins.first { $0.id == id }?.tools.map(\.id) ?? []
        plugins.remove(id)
        WorkspaceStore.shared.forget(gone)
        leaveMissingTool()
    }
    func removeMyTool(_ id: String) {
        plugins.changeMine { $0.removeAll { $0.id == id } }
        WorkspaceStore.shared.forget([id])
        leaveMissingTool()
    }
    func setPluginEnabled(_ id: String, _ on: Bool) { plugins.setEnabled(id, on); leaveMissingTool() }

    /// 把自己做的工具打包成插件文件，可以带上模板、样式和宏、当前工作区
    func exportedPlugin(name: String, templates: Bool, styles: Bool = false, workspace: Bool = false) throws -> Data {
        var p = plugins.mine
        p.id = UUID().uuidString
        p.name = name
        if templates { p.templates = TemplateStore.shared.userTemplates }
        var preset = styles ? PluginPreset.current(SettingsStore.shared.value) : Plugin.Preset()
        if workspace {
            let w = WorkspaceStore.shared.current, own = Set(p.tools.map { Tool.plugin($0.id).rawValue })
            // 别人的插件里的工具不带
            preset.workspace = .init(name: w.name, sections: w.layout.map { s in
                ToolSection(id: s.id, name: s.name, groups: s.groups.map { $0.filter { !$0.hasPrefix(Tool.pluginPrefix) || own.contains($0) } }.filter { !$0.isEmpty })
            }.filter { !$0.groups.isEmpty })
        }
        if !preset.isEmpty { p.preset = preset }
        guard !p.tools.isEmpty || !p.programs.isEmpty || p.templates?.isEmpty == false || p.preset != nil else { throw Plugin.Failure("还没有可以导出的内容") }
        return try p.file()
    }
}
