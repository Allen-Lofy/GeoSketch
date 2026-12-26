import Foundation
import GeoKernel

/// 插件里的程序：一段 JavaScript。开头几行注释写名字和参数，后面一个 run(geo)：
///
///     // @name 拟合直线
///     // @help 选中几个点，作出最小二乘直线
///     // @param show 是|否 标出斜率
///     function run(geo) { … return "l = line(A, B)" }
///
/// 程序在隔离的 Worker 里运行（见 PluginRuntime），只交回构造脚本或文件内容，由画板检查后写进去。
/// 写法见 docs/插件说明.md
extension Plugin {
    struct Command: Codable, Equatable, Identifiable {
        enum Kind: Equatable {
            /// 作图：交回构造脚本
            case draw
            /// 导出：交回文件内容，存成这种扩展名
            case save(String)
            /// 导入：读一个这些扩展名的文件，交回构造脚本
            case open([String])
        }
        var id: String
        let code: String
        /// 下面都从 code 开头的注释里读
        private(set) var name = "", help = "", author: String?, version: String?
        private(set) var kind = Kind.draw
        private(set) var params: [Param] = []
        /// 写错了的地方；nil 就是能用
        private(set) var problem: String?

        init(id: String = UUID().uuidString, code: String) {
            self.id = id
            self.code = code
            for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                guard t.hasPrefix("//") else { break }
                let body = t.dropFirst(2).drop { $0 == " " || $0 == "\t" }
                guard body.first == "@" else { continue }
                let words = Self.words(String(body.dropFirst())), rest = words.dropFirst().map(\.text).joined(separator: " ")
                switch words.first?.text {
                case "name"?: name = rest
                case "help"?: help = rest
                case "author"?: author = rest.isEmpty ? nil : rest
                case "version"?: version = rest.isEmpty ? nil : rest
                case "kind"?: readKind(words.dropFirst().map(\.text))
                case "param"?: readParam(Array(words.dropFirst()))
                case let w?: problem = problem ?? "不认识 @\(w)"
                case nil: break
                }
            }
            if name.isEmpty { problem = "开头要有一行 // @name 名字" }
            else if name.count > 40 { problem = "名字太长了（最多 40 个字）" }
            else if !code.contains("run") { problem = problem ?? "要有一个 function run(geo) { … }" }
            else if Set(params.map(\.name)).count != params.count { problem = problem ?? "有重名的参数" }
        }

        private enum CodingKeys: String, CodingKey { case id, code }
        init(from d: Decoder) throws {
            // 手写时直接写成一段文字也行，编号由 Plugin 按名字补上
            if let text = try? d.singleValueContainer().decode(String.self) { self.init(id: "", code: text); return }
            let c = try d.container(keyedBy: CodingKeys.self)
            self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? "", code: try c.decode(String.self, forKey: .code))
        }

        /// 菜单里的名字：还要再选文件、填参数的带省略号
        var title: String { params.isEmpty && kind == .draw ? name : name + "…" }
        var isExport: Bool { if case .save = kind { return true }; return false }
        var about: String {
            switch kind {
            case .draw: return help
            case .save(let e): return "导出 .\(e)" + (help.isEmpty ? "" : "。" + help)
            case .open(let e): return "导入 " + e.map { "." + $0 }.joined(separator: "、") + (help.isEmpty ? "" : "。" + help)
            }
        }

        private mutating func readKind(_ w: [String]) {
            let ext = w.dropFirst().map { $0.drop { $0 == "." }.lowercased() }
            guard ext.allSatisfy({ !$0.isEmpty && $0.count <= 12 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }) else { problem = "@kind 的扩展名只能用字母和数字"; return }
            switch (w.first, ext.count) {
            case ("draw"?, 0): kind = .draw
            case ("export"?, 1): kind = .save(ext[0])
            case ("import"?, 1...): kind = .open(ext)
            default: problem = "@kind 要写成 draw、export 扩展名 或 import 扩展名"
            }
        }

        /// @param 名字[:int|:text] 默认值 [最小..最大] 显示的名字。默认值写成 甲|乙 就是几个里选一个
        private mutating func readParam(_ w: [(text: String, quoted: Bool)]) {
            guard w.count >= 2 else { problem = "@param 要写成：@param 名字 默认值 显示的名字"; return }
            let head = w[0].text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            var p = Param(name: head[0], value: w[1].text), rest = w.dropFirst(2)
            switch head.count > 1 ? head[1] : "" {
            case "" where w[1].quoted, "text": p.kind = .text
            case "" where w[1].text.contains("|"):
                p.kind = .choice
                p.options = w[1].text.split(separator: "|").map { .init(title: String($0), value: String($0)) }
                p.value = p.options?.first?.value ?? ""
            case "int": p.kind = .integer
            case "": break
            default: problem = "参数 \(p.name) 的种类只有 int 和 text"; return
            }
            if p.kind == .number || p.kind == .integer, let r = rest.first?.text.components(separatedBy: ".."), r.count == 2, r[0].isEmpty || Double(r[0]) != nil, r[1].isEmpty || Double(r[1]) != nil {
                (p.min, p.max) = (Double(r[0]), Double(r[1]))
                rest = rest.dropFirst()
            }
            let title = rest.map(\.text).joined(separator: " ")
            if !title.isEmpty { p.title = title }
            if !p.valid { problem = "参数名 \(p.name) 只能用字母、数字和下划线" }
            else if let why = p.problem(p.value) { problem = "参数 \(p.name) 的默认值\(why)" }
            params.append(p)
        }

        /// 按空格分开，引号里的算一个
        private static func words(_ s: String) -> [(text: String, quoted: Bool)] {
            var out: [(String, Bool)] = [], now = "", quoted = false, open = false
            for c in s {
                if c == "\"" { open.toggle(); quoted = true }
                else if !open, c == " " || c == "\t" { if !now.isEmpty || quoted { out.append((now, quoted)) }; now = ""; quoted = false }
                else { now.append(c) }
            }
            if !now.isEmpty || quoted { out.append((now, quoted)) }
            return out
        }
    }

    var programs: [Command] { commands ?? [] }

    /// 单独一个 .js 文件也是插件
    static func script(_ text: String) -> Plugin? {
        guard text.contains("@name") else { return nil }
        let c = Command(id: "", code: text)
        var p = Plugin(name: c.name)
        p.id = safeID([c.author, c.name].compactMap { $0 }.joined(separator: "."))
        p.author = c.author; p.version = c.version
        p.commands = [Command(id: p.id, code: text)]
        return p
    }
}

// MARK: - 交给程序的内容

/// 程序里的 geo。字段只增不改，改了要写进 docs/插件说明.md
struct PluginInput: Codable {
    struct Item: Codable {
        var name: String, kind: String, visible: Bool, selected: Bool, free: Bool
        /// 构造脚本里的那一行
        var script = ""
        var color: String, width: Double, dash: String
        var label: String?
        // 下面按种类有或没有
        var x: Double?, y: Double?
        /// 线：segment、line、ray、vector。圆锥曲线：ellipse 等
        var type: String?
        /// 线经过的两点、多边形的顶点、曲线上的点
        var points: [[Double]]?
        var length: Double?, radius: Double?, start: Double?, sweep: Double?
        var a: Double?, b: Double?, angle: Double?
        var value: Double?, min: Double?, max: Double?, step: Double?
        var expression: String?, text: String?
    }
    struct View: Codable { var xmin, xmax, ymin, ymax: Double }
    struct File: Codable { var name: String, base64: String }
    var version = 1
    /// 选中的对象按选的先后，其余按画的先后
    var objects: [Item]
    var selection: [String]
    var script: String
    var view: View
    var numbers: [String: Double]
    var texts: [String: String]
    var svg: String?
    var file: File?
}

extension PluginInput.Item {
    init(_ o: GeoObject, _ g: Geometry?, selected: Bool, view: Viewport) {
        self.init(name: o.name, kind: o.kind.rawValue, visible: !o.hidden, selected: selected, free: o.definition.isFree,
                  color: "#" + o.style.color.hex, width: o.style.lineWidth, dash: o.style.dash.rawValue, label: o.label.text)
        func put(_ p: Vec2) { x = p.x; y = p.y }
        switch o.definition {
        case .function(let e, _, _): expression = e
        case .text: text = o.label.text
        default: break
        }
        switch g {
        case .point(let p)?, .text(let p)?: put(p)
        case .line(let l)?:
            type = l.kind.rawValue; points = [l.p, l.q].map { [$0.x, $0.y] }
            if l.kind.isFinite { length = l.direction.length }
        case .circle(let c, let r)?: put(c); radius = r
        case .arc(let a)?: put(a.center); radius = a.radius; start = a.start; sweep = a.sweep
        case .conic(let c)?: put(c.center); type = "\(c.kind)"; a = c.a; b = c.b; angle = atan2(c.axis.y, c.axis.x)
        case .polygon(let v)?: points = v.map { [$0.x, $0.y] }
        case .slider(let s)?: value = s.value; min = s.min; max = s.max; step = s.step
        case .polyline(let l)?: points = l.flatMap { $0 }.map { [$0.x, $0.y] }
        case .ink(let l)?: points = l.map { [$0.x, $0.y] }
        case .function(let f)? where selected:
            // 选中的曲线带上看得见的一段，均匀取 401 个点
            let r = view.bounds, lo = view.toWorld(CGPoint(x: r.minX, y: r.minY)), hi = view.toWorld(CGPoint(x: r.maxX, y: r.maxY))
            guard let t = f.visibleRange(Vec2(Swift.min(lo.x, hi.x), Swift.min(lo.y, hi.y)), Vec2(Swift.max(lo.x, hi.x), Swift.max(lo.y, hi.y))) else { break }
            points = (0...400).compactMap { f.point(at: t.lowerBound + (t.upperBound - t.lowerBound) * Double($0) / 400) }.filter { $0.x.isFinite && $0.y.isFinite }.map { [$0.x, $0.y] }
        default: break
        }
    }
}

// MARK: - 运行

/// 正在跑的那一段程序。真正运行、选文件、存文件由各平台接上（platformRun、pick、save）
@MainActor
enum PluginHost {
    struct Job: Codable { var id: Int, source: String, input: String, limit: Int }
    /// 程序交回来的
    struct Reply: Codable {
        var script: String?, text: String?, base64: String?, message: String?
        var error: String?, line: Int?
    }
    /// 毫秒
    static var limit = 5000
    static let sizeLimit = 20_000_000
    private static var count = 0
    private static var waiting: (id: Int, lines: Int, done: (Reply) -> Void)?
    static var isBusy: Bool { waiting != nil }

    static func start(_ code: String, _ input: PluginInput, done: @escaping (Reply) -> Void) {
        guard let data = try? JSONEncoder().encode(input) else { done(Reply(error: "画板里有写不出来的数")); return }
        count += 1
        waiting = (count, code.split(separator: "\n", omittingEmptySubsequences: false).count, done)
        platformRun(Job(id: count, source: PluginRuntime.source(code), input: String(decoding: data, as: UTF8.self), limit: limit))
    }
    static func finish(_ id: Int, _ json: String) {
        guard let w = waiting, w.id == id else { return }
        waiting = nil
        guard json.utf8.count <= sizeLimit else { w.done(Reply(error: "交回的内容太多了")); return }
        var r = (try? JSONDecoder().decode(Reply.self, from: Data(json.utf8))) ?? Reply(error: "交回的内容读不懂")
        // 少写了括号时，错误报在我们接在后面的那一段里
        if let l = r.line, l > w.lines { r.line = nil }
        w.done(r)
    }
}

@MainActor
extension EditorModel {
    /// 用插件里的一段程序：要读文件的先选文件，有参数的先问参数
    func runPlugin(_ c: Plugin.Command, file: PluginInput.File? = nil, asked: Bool = false) {
        if let p = c.problem { return pluginFailed(c, p) }
        if case .open(let types) = c.kind, file == nil {
            PluginHost.pick(types) { [weak self] name, data in self?.runPlugin(c, file: .init(name: name, base64: data.base64EncodedString())) }
            return
        }
        if !c.params.isEmpty, !asked { activeSheet = .plugin(c, file); return }
        guard !PluginHost.isBusy else { status.message = "上一个程序还没算完"; return }
        let input: PluginInput
        do { input = try pluginInput(c, file) } catch { return pluginFailed(c, (error as? Plugin.Failure)?.text ?? "没有运行成") }
        plugins.problems[c.id] = nil
        status.message = "正在运行“\(c.name)”…"
        PluginHost.start(c.code, input) { [weak self] r in self?.finishPlugin(c, r) }
    }

    func pluginInput(_ c: Plugin.Command, _ file: PluginInput.File? = nil) throws -> PluginInput {
        var numbers: [String: Double] = [:], texts: [String: String] = [:]
        for p in c.params {
            let v = plugins.value(c.id, p)
            guard p.kind == .number || p.kind == .integer else { texts[p.name] = v; continue }
            guard let n = try? ExprParser.parse(v).evaluate(evalContext), n.isFinite else { throw Plugin.Failure("“\(p.shownTitle)”现在算不出来") }
            numbers[p.name] = n
        }
        let picked = orderedSelectedObjects, objs = picked + sketch.objects.filter { o in !SmartSnap.isHelper(o) && !picked.contains { $0.id == o.id } }
        // 每个对象正好一行
        let lines = Dictionary(zip(sketch.objects.map(\.id), ConstructionScript.export(sketch.objects).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)), uniquingKeysWith: { a, _ in a })
        let r = viewport.bounds, p = viewport.toWorld(CGPoint(x: r.minX, y: r.minY)), q = viewport.toWorld(CGPoint(x: r.maxX, y: r.maxY))
        var svg: String?
        if case .save = c.kind {
            guard let d = Exporter.svgData(self) else { throw Plugin.Failure("画板是空的，没有可导出的内容") }
            svg = String(decoding: d, as: UTF8.self)
            // 里面的图形数据用不上，又很长
            if let t = svg, let a = t.range(of: "<metadata"), let b = t.range(of: "</metadata>") { svg?.removeSubrange(a.lowerBound..<b.upperBound) }
        }
        return PluginInput(objects: objs.map { o in
            var i = PluginInput.Item(o, geometry[o.id], selected: selection.contains(o.id), view: viewport)
            i.script = lines[o.id] ?? ""
            return i
        }, selection: picked.map(\.name), script: ConstructionScript.export(sketch.objects), view: .init(xmin: min(p.x, q.x), xmax: max(p.x, q.x), ymin: min(p.y, q.y), ymax: max(p.y, q.y)),
                           numbers: numbers, texts: texts, svg: svg, file: file)
    }

    private func pluginFailed(_ c: Plugin.Command, _ why: String) {
        plugins.problems[c.id] = why
        status.message = "“\(c.name)”没有运行成：" + why
    }

    func finishPlugin(_ c: Plugin.Command, _ r: PluginHost.Reply) {
        if let e = r.error { return pluginFailed(c, (r.line.map { "第 \($0) 行：" } ?? "") + e) }
        do {
            switch c.kind {
            case .save(let ext):
                guard let data = r.base64.flatMap({ Data(base64Encoded: $0) }) ?? (r.text ?? r.script).map({ Data($0.utf8) }) else { throw Plugin.Failure("没有交回文件内容") }
                if PluginHost.save("图形." + ext, data) { status.message = r.message ?? "已导出" } else { status.message = "没有导出" }
            case .draw, .open:
                guard let t = r.script ?? r.text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { status.message = r.message ?? "“\(c.name)”没有要画的"; return }
                let made = c.kind == .draw ? try applyScript(t, action: c.name) : try insertScript(t, action: c.name)
                status.message = r.message ?? (made.broken.isEmpty ? (made.new.isEmpty ? "“\(c.name)”已改好" : "“\(c.name)”作出了 \(made.new.count) 个对象") : "已执行，但这些对象此刻作不出来：" + made.broken.joined(separator: "；"))
            }
        } catch let e as ScriptError { pluginFailed(c, "交回的构造脚本" + e.description) } catch { pluginFailed(c, (error as? LocalizedError)?.errorDescription ?? "\(error)") }
    }

    /// 在画板上执行构造脚本，一步撤销。可以引用、重新定义已有的对象。返回新建的对象，和此刻作不出来的
    func applyScript(_ t: String, action: String) throws -> (new: [GeoObject], broken: [String]) {
        let before = Set(sketch.objects.map(\.id))
        var s = Sketch(objects: try ConstructionScript.apply(t, to: sketch.objects))
        s.ensureAxisLines()
        let objs = s.objects
        performKeepingLabels(action) { $0.objects = objs }
        let new = objs.filter { !before.contains($0.id) }
        if !new.isEmpty { selection = Set(new.map(\.id)) }
        return (new, ConstructionScript.problems(objs).filter { p in new.contains { p.hasPrefix($0.name + "（") } })
    }

    /// 放进一份脚本作的图，不碰已有的对象：重名的自动改名
    private func insertScript(_ t: String, action: String) throws -> (new: [GeoObject], broken: [String]) {
        let objs = try ConstructionScript.parse(t)
        var ids: [UUID] = []
        performKeepingLabels(action) { ids = $0.insert(objs) }
        selection = Set(ids.filter { sketch[$0].map { !$0.hidden && $0.kind != .axes } ?? false })
        zoomToFitIfOffscreen()
        return (ids.compactMap { sketch[$0] }, ConstructionScript.problems(objs))
    }

    /// 装着的程序做成菜单
    func pluginMenu() -> [MenuEntry] {
        plugins.commands.map { c in .item(c.title) { [weak self] in self?.runPlugin(c) } }
    }

    func removeMyCommand(_ id: String) { plugins.changeMyCommands { $0.removeAll { $0.id == id } } }
    /// 存自己写的程序。写错时返回原因，不存
    func saveMyCommand(_ id: String?, code: String) -> (command: Plugin.Command?, problem: String?) {
        let c = Plugin.Command(id: id ?? UUID().uuidString, code: code)
        if let p = c.problem { return (nil, p) }
        plugins.changeMyCommands { l in if let i = l.firstIndex(where: { $0.id == c.id }) { l[i] = c } else { l.append(c) } }
        plugins.problems[c.id] = nil
        return (c, nil)
    }
}
