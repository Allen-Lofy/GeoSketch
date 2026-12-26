import Foundation
import Combine
import GeoKernel

/// 插件：一个 JSON 文件，里面是自定义工具、模板、预设，还可以带程序（见 PluginCommand.swift）
struct Plugin: Codable, Equatable, Identifiable {
    /// 自定义工具：一段构造脚本，其中几个对象当作“已知”，用的时候在画布上依次选
    struct Tool: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var name: String
        var help: String?
        /// 已知对象的名字，按单击的顺序
        var inputs: [String]
        /// 辅助点：自由点，但不用单击，按示例里的相对位置自动摆好
        var placed: [String]?
        /// 构造脚本（和“用脚本作图”的写法一样）；已知对象在这里的位置只当示例。参数写成 @名字
        var script: String
        /// 用之前可以在属性栏里改的参数
        var params: [Param]?
        /// 图标：24×24 格子里的 SVG 路径（只描边）；不写就用作出来的图形画一个
        var icon: String?
        /// 默认快捷键，例如 k、shift+cmd+k。被占用时不生效，用户可以在设置里改
        var shortcut: String?

        init(name: String, help: String? = nil, inputs: [String], script: String, params: [Param]? = nil) {
            self.name = name; self.help = help; self.inputs = inputs; self.script = script; self.params = params
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""   // 没写的由 Plugin 按名字补上
            name = try c.decode(String.self, forKey: .name)
            help = try c.decodeIfPresent(String.self, forKey: .help)
            inputs = try c.decode([String].self, forKey: .inputs)
            placed = try c.decodeIfPresent([String].self, forKey: .placed)
            script = try c.decode(String.self, forKey: .script)
            params = try c.decodeIfPresent([Param].self, forKey: .params)
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            shortcut = try c.decodeIfPresent(String.self, forKey: .shortcut)
        }

        /// 填好参数的脚本
        func filled(_ values: [String: String] = [:]) throws -> String {
            guard let params, !params.isEmpty else { return script }
            var put: [(name: String, text: String)] = []
            for p in params {
                let v = values[p.name] ?? p.value
                if let why = p.problem(v) { throw Failure("“\(p.shownTitle)”\(why)") }
                put.append((p.name, p.replacement(v)))
            }
            put.sort { $0.name.count > $1.name.count }   // @ab 不能当成 @a
            var out = "", rest = Substring(script)
            while let at = rest.firstIndex(of: "@") {
                out += rest[..<at]
                let tail = rest[rest.index(after: at)...]
                if let p = put.first(where: { tail.hasPrefix($0.name) }) { out += p.text; rest = tail.dropFirst(p.name.count) }
                else { out.append("@"); rest = tail }
            }
            return out + rest
        }

        /// 解析好的对象，和依次对应的已知对象
        func objects(_ values: [String: String] = [:]) throws -> (all: [GeoObject], inputs: [GeoObject]) {
            let all: [GeoObject]
            do { all = try ConstructionScript.parse(try filled(values)) } catch let e as Failure { throw e } catch {
                throw Failure("工具“\(name)”的脚本有错：\((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
            guard !inputs.isEmpty else { throw Failure("工具“\(name)”没有写 inputs（已知对象）") }
            let aux = Set(placed ?? [])
            // 0.5.0 存的工具把吸附时自动建的隐藏点也当成了已知对象：改成按画的先后选能选的点
            let inputs = inputs.contains { n in all.contains { $0.name == n && Self.isFixed($0) } } ? Self.pickable(all).map(\.name).filter { !aux.contains($0) } : self.inputs
            guard !inputs.isEmpty else { throw Failure("工具“\(name)”没有可以选的点") }
            let known = try inputs.map { n -> GeoObject in
                guard let o = all.first(where: { $0.name == n }) else { throw Failure("工具“\(name)”的脚本里没有已知对象 \(n)") }
                guard Self.inputKinds.contains(o.kind) else { throw Failure("工具“\(name)”的已知对象 \(n) 要是点、线、圆或曲线") }
                return o
            }
            guard Set(inputs).count == inputs.count else { throw Failure("工具“\(name)”的已知对象有重复") }
            let made = all.filter { o in !known.contains { $0.id == o.id } }
            guard !made.isEmpty else { throw Failure("工具“\(name)”没有作出任何图形") }
            if let free = made.first(where: { $0.definition.isFree && !Self.placedKinds.contains($0.kind) && !Self.isFixed($0) && !($0.kind == .point && aux.contains($0.name)) }) {
                throw Failure("工具“\(name)”里的 \(free.name) 不是由已知对象作出来的，把它也写进 inputs")
            }
            return (all, known)
        }
        /// 可以选作“要单击的点”的，和现在要单击的（自己做的工具在右侧勾选）
        func choices() -> [(name: String, on: Bool)] {
            guard let (all, known) = try? objects() else { return [] }
            return Self.pickable(all).map { o in (o.name, known.contains { $0.id == o.id }) }
        }
        /// 要不要单击这个点。至少留一个
        mutating func setInput(_ name: String, _ on: Bool) {
            let list = choices()
            guard list.contains(where: { $0.name == name }) else { return }
            let points = list.filter { $0.name == name ? on : $0.on }.map(\.name)
            // 点以外的已知对象（线、圆）不动，点按画的先后排
            let others = inputs.filter { n in !list.contains { $0.name == n } && (try? objects().inputs.contains { $0.name == n }) == true }
            guard !points.isEmpty || !others.isEmpty else { return }
            let rest = list.map(\.name).filter { !points.contains($0) }
            inputs = others + points
            placed = rest.isEmpty ? nil : rest
        }
        /// 吸附水平、竖直时自动建的隐藏基准点：位置固定，不用选
        static func isFixed(_ o: GeoObject) -> Bool { o.kind == .point && o.definition.isFree && SmartSnap.isHelper(o) }
        /// 沿吸附的方向（水平、竖直、平行、垂直）取的点：在哪个方向是定的，单击决定多远。返回它所在的隐藏线
        static func guide(_ o: GeoObject, in all: [GeoObject]) -> UUID? {
            guard !o.hidden, case .pointOnLine(let l, _) = o.definition, let line = all.first(where: { $0.id == l }), SmartSnap.isHelper(line) else { return nil }
            return l
        }
        /// 做工具时可以单击的点，按画的先后
        static func pickable(_ all: [GeoObject]) -> [GeoObject] {
            all.filter { $0.kind == .point && ($0.definition.isFree && !isFixed($0) || guide($0, in: all) != nil) }
        }
        static let placedHelp = "没选的是辅助点：用工具时不用点，按做工具时的相对位置自动摆好，之后还能拖。"
        static let inputKinds: Set<ObjectKind> = [.point, .line, .circle, .polygon, .conic, .arc, .function]
        /// 不用由已知对象作出来的：相对第一个已知点摆放
        static let placedKinds: Set<ObjectKind> = [.text, .slider, .button, .grid]
    }

    /// 工具的一个参数。脚本里的 @名字 换成它的值
    struct Param: Codable, Equatable, Identifiable {
        /// number：数或式子；integer：整数；choice：几个里选一个；text：文字（写在引号里用）
        enum Kind: String, Codable { case number, integer, choice, text }
        struct Option: Codable, Equatable { var title: String, value: String }
        var name: String
        var title: String?
        var kind = Kind.number
        /// 默认值
        var value: String
        var min: Double?
        var max: Double?
        var options: [Option]?
        var id: String { name }
        var shownTitle: String { title ?? name }

        init(name: String, title: String? = nil, kind: Kind = .number, value: String, min: Double? = nil, max: Double? = nil, options: [Option]? = nil) {
            self.name = name; self.title = title; self.kind = kind; self.value = value; self.min = min; self.max = max; self.options = options
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            options = try c.decodeIfPresent([Option].self, forKey: .options)
            kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? (options == nil ? .number : .choice)
            // 手写时默认值写成数字也行
            if let v = try? c.decode(String.self, forKey: .value) { value = v }
            else if let v = try? c.decode(Double.self, forKey: .value) { value = AxesLayoutFormat.format(v, decimals: 10) }
            else { value = options?.first?.value ?? (kind == .text ? "" : "1") }
            min = try c.decodeIfPresent(Double.self, forKey: .min)
            max = try c.decodeIfPresent(Double.self, forKey: .max)
        }

        /// 这个值能不能用；不能用时说明原因
        func problem(_ v: String) -> String? {
            switch kind {
            case .text: return v.count > 500 ? "太长了" : nil
            case .choice: return options?.contains { $0.value == v } == true ? nil : "没有这一项"
            case .number, .integer:
                guard !v.contains(where: { $0.isNewline || $0 == "\"" }), let e = try? ExprParser.parse(v) else { return "要填数或式子" }
                guard let n = try? e.evaluate(EvalContext()), n.isFinite else { return kind == .integer ? "要填整数" : nil }   // 滑块名这类，用的时候才知道
                if kind == .integer, n != n.rounded() || abs(n) > 1_000_000 { return "要填整数" }
                if let min, n < min { return "不能小于 \(AxesLayoutFormat.format(min, decimals: 6))" }
                if let max, n > max { return "不能大于 \(AxesLayoutFormat.format(max, decimals: 6))" }
                return nil
            }
        }
        /// 放进脚本里的样子
        func replacement(_ v: String) -> String {
            switch kind {
            case .choice: return v
            case .text: return String(ConstructionScript.quote(v.replacingOccurrences(of: "\n", with: " ")).dropFirst().dropLast())
            case .integer: return (try? ExprParser.parse(v).evaluate(EvalContext())).map { "\(Int(limited: $0))" } ?? v
            case .number: return Double(v).map { $0 >= 0 } == true ? v : "(\(v))"
            }
        }
        var valid: Bool { !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } }
    }

    /// 装插件时顺便改的设置。装之前列给用户看，可以不要
    struct Preset: Codable, Equatable {
        struct Layout: Codable, Equatable { var name: String, sections: [ToolSection] }
        /// 新建图形的样式等，名字见 PluginPreset.keys
        var settings: [String: JSONValue]?
        /// 加进自定义宏、TikZ 导言区（已经有的行不重复加）
        var macros: String?
        var preamble: String?
        /// 自带工具的快捷键：tool:segment → s
        var shortcuts: [String: String]?
        /// 新建一个工作区。插件自己的工具写成 plugin:编号
        var workspace: Layout?
        var isEmpty: Bool { (settings ?? [:]).isEmpty && (macros ?? "").isEmpty && (preamble ?? "").isEmpty && (shortcuts ?? [:]).isEmpty && workspace == nil }
    }

    var format = 1
    var id = UUID().uuidString
    var name: String
    var author: String?
    var version: String?
    var help: String?
    var tools: [Tool] = []
    /// 装的时候放进模板库，分类是插件的名字
    var templates: [SketchTemplate]?
    var preset: Preset?
    /// 程序：作图、导出、导入的命令
    var commands: [Command]?

    struct Failure: LocalizedError {
        let text: String
        init(_ t: String) { text = t }
        var errorDescription: String? { text }
    }

    init(name: String) { self.name = name }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(Int.self, forKey: .format) ?? 1
        name = try c.decode(String.self, forKey: .name)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        // 没写编号的按作者和名字定一个：同一个文件装两次还是同一个插件
        id = Self.safeID(try c.decodeIfPresent(String.self, forKey: .id) ?? [author, name].compactMap { $0 }.joined(separator: "."))
        version = try c.decodeIfPresent(String.self, forKey: .version)
        help = try c.decodeIfPresent(String.self, forKey: .help)
        tools = try c.decodeIfPresent([Tool].self, forKey: .tools) ?? []
        templates = try c.decodeIfPresent([SketchTemplate].self, forKey: .templates)
        preset = try c.decodeIfPresent(Preset.self, forKey: .preset)
        commands = try c.decodeIfPresent([Command].self, forKey: .commands)
        var used = Set<String>()
        for i in tools.indices {
            let want = Self.safeID(tools[i].id.isEmpty ? id + "." + tools[i].name : tools[i].id)
            var n = want, k = 2
            while !used.insert(n).inserted { n = "\(want)-\(k)"; k += 1 }
            tools[i].id = n
        }
        for i in programs.indices {
            let want = Self.safeID(programs[i].id.isEmpty ? id + "." + programs[i].name : programs[i].id)
            var n = want, k = 2
            while !used.insert(n).inserted { n = "\(want)-\(k)"; k += 1 }
            commands?[i].id = n
        }
    }
    /// 编号会出现在工具栏的排列里：只留字母、数字和几个符号
    static func safeID(_ s: String) -> String { String(s.map { $0.isLetter || $0.isNumber || "-_.".contains($0) ? $0 : "-" }.prefix(120)) }

    static let fileExtension = "gsplugin"
    static let sizeLimit = 2_000_000
    /// 这个版本认识的文件格式。2：参数、图标、快捷键、预设；3：辅助点；4：程序（2026-12）
    static let currentFormat = 4

    /// 读一个插件文件，并检查每个工具都能用
    static func read(_ data: Data) throws -> Plugin {
        guard data.count <= sizeLimit else { throw Failure("插件文件太大（超过 2 MB）") }
        struct Head: Codable { var format: Int? }
        if let f = (try? JSONDecoder().decode(Head.self, from: data))?.format, f > currentFormat { throw Failure("这个插件要用更新的 GeoSketch 打开") }
        let p: Plugin
        do { p = try JSONDecoder().decode(Plugin.self, from: data) } catch {
            guard let text = String(data: data, encoding: .utf8), let js = script(text) else { throw Failure("这不是 GeoSketch 插件（.gsplugin 或开头写着 // @name 的 .js）") }
            p = js
        }
        guard !p.tools.isEmpty || !p.programs.isEmpty || p.templates?.isEmpty == false || p.preset?.isEmpty == false else { throw Failure("插件里没有工具、程序、模板，也没有预设") }
        for c in p.programs { if let why = c.problem { throw Failure("程序“\(c.name)”\(why)") } }
        for t in p.tools {
            for q in t.params ?? [] where !q.valid { throw Failure("工具“\(t.name)”的参数名 \(q.name) 只能用字母、数字和下划线") }
            guard Set((t.params ?? []).map(\.name)).count == (t.params ?? []).count else { throw Failure("工具“\(t.name)”有重名的参数") }
            _ = try t.objects()
            // 每个选项都要能用
            for q in t.params ?? [] where q.kind == .choice { for o in q.options ?? [] { _ = try t.objects([q.name: o.value]) } }
            if let i = t.icon, SVGPath.parse(i) == nil { throw Failure("工具“\(t.name)”的图标不是能用的 SVG 路径（只认 M L H V C S Q T Z）") }
        }
        return p
    }
    func file() throws -> Data {
        var p = self
        p.format = !programs.isEmpty ? 4 : tools.contains { $0.placed?.isEmpty == false } ? 3 : tools.contains { $0.params?.isEmpty == false || $0.icon != nil || $0.shortcut != nil } || preset?.isEmpty == false ? 2 : 1
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(p)
    }
}
