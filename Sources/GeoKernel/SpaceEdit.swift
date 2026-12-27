import Foundation

/// 三维场景的增量修改、测量（MCP 用），和平面的 SketchEdit 对应。
/// 同名的对象保留原来的编号：运动设置、二维画板里引用的场景都不断开
public enum SpaceEdit {
    /// 依次：删除 → 改名 → 执行脚本（已有的名字是重新定义，没写的属性保持原样；新名字是新增）。
    /// 任何一步不成立就抛错，scene 不变
    public static func apply(remove: [String] = [], cascade: Bool = false, rename: [(from: String, to: String)] = [], script: String = "",
                             to scene: inout SpaceScene) throws -> SketchEdit.Changes {
        var s = scene, out = SketchEdit.Changes()
        func id(_ name: String) throws -> UUID {
            if let o = s.objects.first(where: { $0.name == plainPrimes(name) }) { return o.id }
            throw EditError("没有叫 \(name) 的对象。现有：" + s.objects.map(\.name).joined(separator: "、"))
        }
        if !remove.isEmpty {
            let ids = Set(try remove.map(id)), all = s
            var gone = ids
            while true {
                let more = all.objects.filter { !gone.contains($0.id) && !$0.parents(in: all, includeLabel: false).isDisjoint(with: gone) }.map(\.id)
                if more.isEmpty { break }
                gone.formUnion(more)
            }
            let others = all.objects.filter { gone.contains($0.id) && !ids.contains($0.id) }.map(\.name)
            if !others.isEmpty, !cascade { throw EditError("\(others.joined(separator: "、")) 依赖要删除的对象；确定一起删就传 cascade=true") }
            out.removed = all.objects.filter { gone.contains($0.id) }.map(\.name)
            s.objects.removeAll { gone.contains($0.id) }
            s.motion.removeAll { $0.target.map(gone.contains) ?? false }
        }
        for r in rename {
            let x = try id(r.from), to = plainPrimes(r.to.trimmingCharacters(in: .whitespaces))
            guard !to.isEmpty else { throw EditError("新名字是空的") }
            if r.from == to { continue }
            guard !s.objects.contains(where: { $0.name == to }) else { throw EditError("名字 \(to) 已经用了") }
            for i in s.objects.indices {
                if s.objects[i].id == x { s.objects[i].name = to }
                s.objects[i].renameReferences([plainPrimes(r.from): to])
            }
            out.renamed.append("\(r.from) → \(to)")
        }
        if !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let before = s
            do { s = try ConstructionScript.apply(script, to: s) } catch let e as ScriptError {
                let all = ConstructionScript.diagnose(script) { _ = try ConstructionScript.apply($0, to: before) }
                throw EditError("脚本有错误，什么都没改：\n" + (all.isEmpty ? e.description : all.joined(separator: "\n")))
            }
            for o in s.objects {
                if let old = before.objects.first(where: { $0.id == o.id }) { if old != o { out.modified.append(o.name) } } else { out.added.append(o.name) }
            }
            if s.view != before.view { out.modified.append("视角") }
            if s.axes != before.axes { out.modified.append("坐标轴") }
        }
        scene = s
        return out
    }

    /// 整份换掉：同名的场景、场景里同名的对象沿用原来的编号，还在的对象动画设置也留着
    public static func replacing(_ old: SpaceBoard, with script: String) throws -> SpaceBoard {
        var new = try ConstructionScript.parseSpace(script)
        for i in new.scenes.indices {
            guard let k = old.scenes.first(where: { $0.name == new.scenes[i].name }) ?? (new.scenes.count == 1 && old.scenes.count == 1 ? old.scenes[0] : nil) else { continue }
            let ids = Dictionary(k.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
            let one = SpaceBoard(scenes: [new.scenes[i]])
            guard var s = try ConstructionScript.parseSpace(ConstructionScript.export(one), ids: ids).scenes.first else { continue }
            s.id = k.id
            s.motion = k.motion.filter { t in t.target.map { x in s.objects.contains { $0.id == x } } ?? true }
            new.scenes[i] = s
        }
        return new
    }

    // MARK: 动画

    /// 运动设置（MCP 和 AI 助手用）：一项一个对象，写法见 set_animation 的说明
    public static func setMotion(_ s: inout SpaceScene, _ list: [[String: Any]]) throws -> String {
        func number(_ v: Any?) -> Double? { v as? Double ?? (v as? Int).map(Double.init) }      // 网页内核没有 NSNumber
        var lines: [String] = []
        for item in list {
            let name = item["name"] as? String ?? "", o = s.objects.first { $0.name == name }
            guard o != nil || name == "视角" else { throw EditError("没有叫 \(name) 的对象（视角转动写“视角”）") }
            if let o, !s.canMove(o) { throw EditError("\(name) 不能动：三维里能放动画的是滑块、线上和棱上的点、空间曲线上的点、展开图，以及“视角”") }
            let i = s.motion.firstIndex { $0.target == o?.id }
            if item["remove"] as? Bool == true { if let i { s.motion.remove(at: i) }; lines.append("\(name)：移出运动控制台"); continue }
            var t = i.map { s.motion[$0] } ?? SpaceTrack(target: o?.id, seconds: o == nil ? 8 : 4, mode: o == nil ? .loop : .bounce)
            if let v = number(item["seconds"]) { guard v >= 0.1, v <= 120 else { throw EditError("seconds 应在 0.1 到 120 之间") }; t.seconds = v }
            else if let v = number(item["speed"]) { guard v > 0, v <= 50 else { throw EditError("speed 应在 0 到 50 之间") }; t.seconds = (o == nil ? 8 : 4) / v }
            if let v = number(item["degrees"]) { t.sweep = v }
            switch item["direction"] as? String {
            case "forward"?: t.mode = .loop; t.sweep = abs(t.sweep)
            case "backward"?: t.mode = .loop; t.sweep = -abs(t.sweep)
            case "bounce"?: t.mode = .bounce
            case nil: break
            default: throw EditError("direction 只能是 bounce、forward、backward")
            }
            if let v = item["once"] as? Bool { if v { t.mode = .once } else if t.mode == .once { t.mode = o == nil ? .loop : .bounce } }
            if let i { s.motion[i] = t } else { s.motion.append(t) }
            lines.append("\(name)：\(t.mode.title)，一趟 \(String(format: "%g", t.seconds)) 秒" + (o == nil ? "，转 \(String(format: "%g", t.sweep))°" : ""))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: 测量

    /// 现在作不出来的对象
    public static func undefined(_ s: SpaceScene) -> [String] {
        let g = SpaceSolver.solve(s)
        return s.objects.filter { o in
            guard ![.text, .slider].contains(o.definition.kind) else { return false }
            if case .undefined? = g[o.id] { return true }
            return g[o.id] == nil
        }.map(\.name)
    }

    public static func measure(_ s: SpaceScene, expressions: [String]) -> String {
        let ctx = EvalContext.of(s, geometry: SpaceSolver.solve(s))
        return expressions.map { src in
            do {
                let e = try ExprParser.parse(src), v = try e.evaluate(ctx)
                return "\(src) = \(v.isFinite ? SketchEdit.number(v, angle: src.contains("angle")) : "没有意义")"
            } catch { return "\(src)：算不出来（\(error)）" }
        }.joined(separator: "\n")
    }

    /// 没指定要量什么时，列出主要的量
    public static func report(_ s: SpaceScene) -> String {
        let g = SpaceSolver.solve(s)
        func n(_ v: Double) -> String { SketchEdit.number(v) }
        var points: [String] = [], lengths: [String] = [], others: [String] = [], missing: [String] = []
        for o in s.objects where !o.hidden {
            switch g[o.id] {
            case .point(let p)?: points.append("\(o.name)(\(n(p.x)), \(n(p.y)), \(n(p.z)))")
            case .line(_, let d, let k)? where k.isFinite: lengths.append("\(o.name) = \(n(d.length))")
            case .polygon(let p)?: others.append("\(o.name) 面积 \(n(spaceAreaVector(p).length))")
            case .solid(let m)?: others.append("\(o.name) 体积 \(n(m.volume))，表面积 \(n(m.surfaceArea))")
            case .angle(let a)?: others.append("\(o.name) = \(SketchEdit.number(a.value, angle: true))°")
            case .curve(let c)?: others.append("\(o.name) 长 \(n(c.length))")
            case .undefined?, nil: if ![.slider, .text].contains(o.definition.kind) { missing.append(o.name) }
            default: break
            }
            if case .slider(let v, let lo, let hi, _, _, _) = o.definition { others.append("滑块 \(o.name) = \(n(v))（\(n(lo)) 到 \(n(hi))）") }
        }
        let out = [("点", points), ("长度", lengths), ("其他", others), ("现在作不出来", missing)].filter { !$0.1.isEmpty }.map { "\($0.0)：\($0.1.joined(separator: "；"))" }
        return out.isEmpty ? "没有可以量的对象" : out.joined(separator: "\n")
    }
}

extension ConstructionScript {
    /// 在三维场景的基础上执行脚本
    static func apply(_ text: String, to scene: SpaceScene) throws -> SpaceScene {
        // 名字不能直接写进脚本的对象（空的、重复的）导出时另起了名字，按次序认
        var base = try statements(export(SpaceBoard(scenes: [scene]))).map { s -> Statement in var t = s; t.line = 0; return t }
        let first = base.count - scene.objects.count
        var ids: [String: UUID] = [:]
        for (i, o) in scene.objects.enumerated() { if let n = base[first + i].name { ids[n] = o.id } }
        var parents: [String: String] = [:]
        for var st in try statements(text) {
            func fail(_ m: String) -> ScriptError { ScriptError(line: st.line, message: m) }
            if st.ctor == "scene" { throw fail("这里只改一个场景的对象，不能写 scene(…)；要换整份用 update_sketch") }
            if ["view", "axes3"].contains(st.ctor) {
                guard let i = base.firstIndex(where: { $0.ctor == st.ctor }) else { base.insert(st, at: 1); continue }
                // 只改写到的几项。预设和角度二选一
                var drop = Set(st.args.compactMap(\.key))
                if !drop.isDisjoint(with: ["preset", "yaw", "pitch"]) { drop.formUnion(drop.contains("preset") ? ["yaw", "pitch"] : ["preset"]) }
                st.args = base[i].args.filter { !drop.contains($0.key ?? "") } + st.args
                base[i] = st
                continue
            }
            guard let n = st.name, let i = base.firstIndex(where: { $0.name == n }) else { base.append(st); continue }
            guard ids[n] != nil else { throw fail("名字 \(n) 重复了") }
            guard parents[n] == nil else { throw fail("\(n) 写了两次") }
            parents[n] = st.ctor
            let given = Set(st.attrs.map { $0.key ?? $0.text })
            st.attrs = base[i].attrs.filter { !given.contains($0.key ?? $0.text) } + st.attrs
            base[i] = st
        }
        guard var s = try parseSpace(base, ids: ids).scenes.first else { return scene }
        s.id = scene.id
        s.motion = scene.motion
        for o in scene.objects {
            guard let new = s.objects.first(where: { $0.id == o.id }), new.definition.kind != o.definition.kind else { continue }
            throw ScriptError(line: 0, message: "\(o.name) 是\(o.definition.kind.chineseName)，不能重新定义成\(new.definition.kind.chineseName)")
        }
        // 自己依赖自己
        var done = Set<UUID>()
        for _ in s.objects.indices {
            let ready = s.objects.filter { !done.contains($0.id) && $0.parents(in: s, includeLabel: false).isSubset(of: done.union([])) }
            if ready.isEmpty { break }
            done.formUnion(ready.map(\.id))
        }
        if let o = s.objects.first(where: { !done.contains($0.id) }) { throw ScriptError(line: 0, message: "\(o.name) 绕了一圈依赖到它自己") }
        return s
    }
}
