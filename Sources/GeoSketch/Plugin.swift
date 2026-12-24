import Foundation
import Combine
import GeoKernel

/// 插件：一个 JSON 文件，里面是自定义工具和模板。只有数据，没有程序，装了不会执行任何代码
struct Plugin: Codable, Equatable, Identifiable {
    /// 自定义工具：一段构造脚本，其中几个对象当作“已知”，用的时候在画布上依次选
    struct Tool: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var name: String
        var help: String?
        /// 已知对象的名字，按单击的顺序
        var inputs: [String]
        /// 构造脚本（和“用脚本作图”的写法一样）；已知对象在这里的位置只当示例
        var script: String

        init(name: String, help: String? = nil, inputs: [String], script: String) {
            self.name = name; self.help = help; self.inputs = inputs; self.script = script
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
            name = try c.decode(String.self, forKey: .name)
            help = try c.decodeIfPresent(String.self, forKey: .help)
            inputs = try c.decode([String].self, forKey: .inputs)
            script = try c.decode(String.self, forKey: .script)
        }

        /// 解析好的对象，和依次对应的已知对象
        func objects() throws -> (all: [GeoObject], inputs: [GeoObject]) {
            let all = try ConstructionScript.parse(script)
            guard !inputs.isEmpty else { throw Failure("工具“\(name)”没有写 inputs（已知对象）") }
            let known = try inputs.map { n -> GeoObject in
                guard let o = all.first(where: { $0.name == n }) else { throw Failure("工具“\(name)”的脚本里没有已知对象 \(n)") }
                guard Self.inputKinds.contains(o.kind) else { throw Failure("工具“\(name)”的已知对象 \(n) 要是点、线、圆或曲线") }
                return o
            }
            guard Set(inputs).count == inputs.count else { throw Failure("工具“\(name)”的已知对象有重复") }
            let made = all.filter { o in !known.contains { $0.id == o.id } }
            guard !made.isEmpty else { throw Failure("工具“\(name)”没有作出任何图形") }
            if let free = made.first(where: { $0.definition.isFree && $0.kind != .text }) { throw Failure("工具“\(name)”里的 \(free.name) 不是由已知对象作出来的，把它也写进 inputs") }
            return (all, known)
        }
        static let inputKinds: Set<ObjectKind> = [.point, .line, .circle, .polygon, .conic, .arc, .function]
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

    struct Failure: LocalizedError {
        let text: String
        init(_ t: String) { text = t }
        var errorDescription: String? { text }
    }

    init(name: String) { self.name = name }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(Int.self, forKey: .format) ?? 1
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decode(String.self, forKey: .name)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        help = try c.decodeIfPresent(String.self, forKey: .help)
        tools = try c.decodeIfPresent([Tool].self, forKey: .tools) ?? []
        templates = try c.decodeIfPresent([SketchTemplate].self, forKey: .templates)
    }

    static let fileExtension = "gsplugin"
    static let sizeLimit = 2_000_000

    /// 读一个插件文件，并检查每个工具都能用
    static func read(_ data: Data) throws -> Plugin {
        guard data.count <= sizeLimit else { throw Failure("插件文件太大（超过 2 MB）") }
        let p: Plugin
        do { p = try JSONDecoder().decode(Plugin.self, from: data) } catch { throw Failure("这不是 GeoSketch 插件（.gsplugin）") }
        guard p.format <= 1 else { throw Failure("这个插件要用更新的 GeoSketch 打开") }
        guard !p.tools.isEmpty || p.templates?.isEmpty == false else { throw Failure("插件里没有工具，也没有模板") }
        for t in p.tools {
            do { _ = try t.objects() } catch let e as Failure { throw e } catch { throw Failure("工具“\(t.name)”的脚本有错：\((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        }
        return p
    }
    func file() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }
}

/// 装上的插件和自己做的工具
@MainActor
final class PluginStore: ObservableObject {
    static let shared = PluginStore()
    static let key = "plugins"
    /// 自己做的工具放在这一个里面，总是第一个
    static let mineID = "mine"

    @Published private(set) var plugins: [Plugin]
    /// 上次用的自定义工具
    @Published var currentID: String { didSet { defaults.set(currentID, forKey: "customTool") } }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        plugins = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Plugin].self, from: $0) } ?? []
        currentID = defaults.string(forKey: "customTool") ?? ""
    }

    var mine: Plugin { plugins.first { $0.id == Self.mineID } ?? { var p = Plugin(name: "我的工具"); p.id = Self.mineID; return p }() }
    var installed: [Plugin] { plugins.filter { $0.id != Self.mineID } }
    var tools: [Plugin.Tool] { mine.tools + installed.flatMap(\.tools) }
    var current: Plugin.Tool? { tools.first { $0.id == currentID } ?? tools.first }
    func isMine(_ t: Plugin.Tool) -> Bool { mine.tools.contains { $0.id == t.id } }

    private func save(_ list: [Plugin]) {
        plugins = list
        if let d = try? JSONEncoder().encode(list) { defaults.set(d, forKey: Self.key) }
    }
    func changeMine(_ body: (inout [Plugin.Tool]) -> Void) {
        var m = mine
        body(&m.tools)
        save((m.tools.isEmpty ? [] : [m]) + installed)
    }

    /// 装插件；同一个（id 相同）换成新的。模板交给调用的地方放进模板库
    func install(_ p: Plugin) {
        var p = p
        p.templates = nil
        if p.id == Self.mineID { p.id = UUID().uuidString }
        // 自己导出的工具又装回来：换新编号，免得和“我的工具”混在一起
        let own = Set(mine.tools.map(\.id))
        for i in p.tools.indices where own.contains(p.tools[i].id) { p.tools[i].id = UUID().uuidString }
        guard !p.tools.isEmpty else { return }
        let old = plugins
        save(old.contains { $0.id == p.id } ? old.map { $0.id == p.id ? p : $0 } : old + [p])
        currentID = p.tools[0].id
    }
    func remove(_ id: String) { save(plugins.filter { $0.id != id }) }
}

@MainActor
extension EditorModel {
    var plugins: PluginStore { .shared }

    /// 自定义工具的一次单击：依次选好已知对象，选齐就作出来
    func customToolClick(at p: CGPoint, point: (CGPoint) -> UUID) {
        guard let t = plugins.current, let (all, known) = try? t.objects() else {
            status.message = "还没有自定义工具：选中作好的图形，右键“把所选做成自定义工具”，或在右侧导入插件"
            return
        }
        if pending.count >= known.count { pending = [] }
        let want = known[pending.count]
        let id: UUID
        if want.kind == .point { id = point(p) } else {
            // 圆弧、曲线这些能互相代替的不分得太细
            guard let hit = hitTest(p, kinds: [want.kind]) else { status.message = "这一步要选\(Self.kindName(want.kind))（对应 \(want.name)）"; return }
            id = hit
        }
        if pending.contains(id) { return }
        pending.append(id)
        guard pending.count == known.count else { return }
        let bound = Dictionary(uniqueKeysWithValues: zip(known.map(\.id), pending))
        // 工具里的文字：相对第一个已知点摆放
        var shift = Vec2.zero
        if let a = Solver.evaluate(Sketch(objects: all))[known[0].id]?.asPoint, let b = geometry[pending[0]]?.asPoint { shift = b - a }
        let made = document.sketch.insert(all.map { o in var o = o; if o.kind == .text { o.definition = o.definition.translated(by: shift) }; return o }, bound: bound)
        finishSession(t.name, created: nil)
        selection = Set(made.filter { sketch[$0]?.hidden == false })
        if made.contains(where: { if case .undefined? = geometry[$0] { return true }; return false }) { status.message = "有的图形在这个位置作不出来（比如三点共线）" }
    }

    var customToolHint: String {
        guard let t = plugins.current, let (_, known) = try? t.objects() else { return "还没有自定义工具：选中作好的图形，右键“把所选做成自定义工具”，或在右侧导入插件" }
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
        let picked = sketch.extract(selection)
        return !picked.isEmpty && picked.contains { !$0.definition.isFree } && picked.allSatisfy { !$0.definition.isFree || $0.kind == .point || $0.kind == .text }
            && picked.contains { $0.kind == .point && $0.definition.isFree }
    }

    /// 把所选图形连同它们依赖的对象存成工具：自由点是已知，按画的先后依次单击
    func makeToolFromSelection() {
        guard canMakeTool else { return }
        let objs = sketch.extract(selection)
        let inputs = objs.filter { $0.kind == .point && $0.definition.isFree }.map(\.name)
        let n = plugins.mine.tools.count + 1
        let t = Plugin.Tool(name: "我的工具 \(n)", inputs: inputs, script: ConstructionScript.export(objs))
        do { _ = try t.objects() } catch { status.message = (error as? LocalizedError)?.errorDescription ?? "这些图形做不成工具"; return }
        plugins.changeMine { $0.append(t) }
        plugins.currentID = t.id
        selection = []
        tool = .custom
        status.message = "做好了：依次单击 \(inputs.joined(separator: "、")) 就会作出同样的图。名字在右侧改"
    }

    /// 装插件文件；返回给用户看的结果
    func installPlugin(_ data: Data) throws -> String {
        let p = try Plugin.read(data)
        let list = p.templates ?? []
        for var t in list { t.id = UUID(); t.category = p.name; try TemplateStore.shared.save(t) }
        plugins.install(p)
        if !p.tools.isEmpty { tool = .custom }
        return "已装上“\(p.name)”" + (p.tools.isEmpty ? "" : "，\(p.tools.count) 个工具") + (list.isEmpty ? "" : "，\(list.count) 个模板放进了模板库")
    }

    /// 把自己做的工具（和自己的模板）打包成插件文件
    func exportedPlugin(name: String, templates: Bool) throws -> Data {
        var p = plugins.mine
        p.id = UUID().uuidString
        p.name = name
        if templates { p.templates = TemplateStore.shared.userTemplates }
        return try p.file()
    }
}
