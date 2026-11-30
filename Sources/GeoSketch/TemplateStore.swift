import AppKit
import GeoKernel

/// 用户模板：~/Library/Application Support/GeoSketch/Templates/<id>.json
/// 修改过的内置模板：~/Library/Application Support/GeoSketch/BuiltinOverrides/<id>.json（删除即恢复默认）
@MainActor
final class TemplateStore: ObservableObject {
    static let shared = TemplateStore()

    @Published private(set) var userTemplates: [SketchTemplate] = []
    /// 修改过的内置模板（按内置模板 id）
    @Published private(set) var overrides: [UUID: SketchTemplate] = [:]
    /// 收藏的模板 id（内置模板、自己的模板都可以收藏）
    @Published private(set) var favorites: [UUID] = []
    let directory: URL
    let overridesDirectory: URL
    private let builtinIDs = Set(BuiltinTemplates.all.map(\.id))
    private var thumbnails: [String: NSImage] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("GeoSketch/Templates", isDirectory: true)
        overridesDirectory = base.appendingPathComponent("GeoSketch/BuiltinOverrides", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: overridesDirectory, withIntermediateDirectories: true)
        favorites = (UserDefaults.standard.stringArray(forKey: "favoriteTemplates") ?? []).compactMap(UUID.init)
        reload()
    }

    func reload() {
        func load(_ dir: URL) -> [SketchTemplate] {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return files.filter { $0.pathExtension == "json" }
                .compactMap { try? decoder.decode(SketchTemplate.self, from: Data(contentsOf: $0)) }
        }
        userTemplates = load(directory).filter { !builtinIDs.contains($0.id) }
            .map { t in
                // 旧版本的“我的模板”归到“其他”
                var t = t
                if t.category == "我的模板" || t.category.isEmpty { t.category = "其他" }
                return t
            }
            .sorted { $0.createdAt < $1.createdAt }
        overrides = Dictionary(load(overridesDirectory).filter { builtinIDs.contains($0.id) }.map { ($0.id, $0) },
                               uniquingKeysWith: { a, _ in a })
    }

    /// 内置模板（已应用用户的修改）
    var builtins: [SketchTemplate] {
        BuiltinTemplates.all.map { b in
            guard var o = overrides[b.id] else { return b }
            o.category = b.category
            return o
        }
    }

    func isBuiltin(_ t: SketchTemplate) -> Bool { builtinIDs.contains(t.id) }

    // MARK: 分类与收藏

    /// 所有分类：内置分类在前，自建分类按出现顺序排在后面
    var categories: [String] {
        var out = BuiltinTemplates.categories
        for t in userTemplates where !out.contains(t.category) { out.append(t.category) }
        return out
    }

    /// 某个分类下的模板：内置模板在前，自己的模板在后
    func templates(in category: String) -> [SketchTemplate] {
        builtins.filter { $0.category == category } + userTemplates.filter { $0.category == category }
    }

    var favoriteTemplates: [SketchTemplate] {
        favorites.compactMap { template(id: $0) }
    }

    func isFavorite(_ t: SketchTemplate) -> Bool { favorites.contains(t.id) }

    func toggleFavorite(_ t: SketchTemplate) {
        if let i = favorites.firstIndex(of: t.id) { favorites.remove(at: i) } else { favorites.append(t.id) }
        UserDefaults.standard.set(favorites.map(\.uuidString), forKey: "favoriteTemplates")
    }

    /// 把自己的模板移到另一个分类（内置模板的分类固定）
    func move(_ t: SketchTemplate, to category: String) {
        guard !isBuiltin(t) else { return }
        var n = t
        n.category = category
        try? save(n)
    }
    func isModified(_ t: SketchTemplate) -> Bool { overrides[t.id] != nil }

    func url(for t: SketchTemplate) -> URL {
        (isBuiltin(t) ? overridesDirectory : directory).appendingPathComponent("\(t.id.uuidString).json")
    }

    /// 内置模板恢复默认
    func resetBuiltin(_ t: SketchTemplate) {
        try? FileManager.default.removeItem(at: overridesDirectory.appendingPathComponent("\(t.id.uuidString).json"))
        thumbnails = thumbnails.filter { !$0.key.hasPrefix(t.id.uuidString) }
        reload()
    }

    func save(_ t: SketchTemplate) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(t).write(to: url(for: t), options: .atomic)
        thumbnails = thumbnails.filter { !$0.key.hasPrefix(t.id.uuidString) }
        reload()
    }

    /// 用新内容覆盖模板（保留 id、名字、分类、创建时间）
    func replaceContent(of t: SketchTemplate, objects: [GeoObject], view: ViewState?) throws {
        var n = t
        n.objects = objects
        n.view = view
        try save(n)
    }

    /// 复制一份为“我的模板”（内置模板不能直接修改）
    @discardableResult
    func duplicate(_ t: SketchTemplate) throws -> SketchTemplate {
        let copy = SketchTemplate(name: t.name + "（副本）", category: t.category, objects: t.objects, view: t.view)
        try save(copy)
        return copy
    }

    /// 在新窗口中打开模板进行编辑；窗口顶部会出现“保存到模板”按钮
    func openForEditing(_ t: SketchTemplate) {
        var sketch = t.asSketch
        sketch.templateID = t.id
        sketch.ensureAxisLines()
        let dir = directory.deletingLastPathComponent().appendingPathComponent("TemplateEditing", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = t.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("模板 - \(safe).geosketch")
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(sketch).write(to: url, options: .atomic)
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSAlert(error: error).runModal() }
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func template(id: UUID) -> SketchTemplate? {
        userTemplates.first { $0.id == id } ?? builtins.first { $0.id == id }
    }

    func delete(_ t: SketchTemplate) {
        guard !isBuiltin(t) else { resetBuiltin(t); return }
        try? FileManager.default.removeItem(at: url(for: t))
        if isFavorite(t) { toggleFavorite(t) }
        reload()
    }

    func rename(_ t: SketchTemplate, to name: String) {
        var n = t
        n.name = name
        try? save(n)
    }

    // MARK: 缩略图

    func thumbnail(for t: SketchTemplate) -> NSImage {
        let key = t.id.uuidString + "\(t.objects.count)" + t.name
        if let img = thumbnails[key] { return img }
        let img = Self.render(t.asSketch, size: CGSize(width: 330, height: 220))
        thumbnails[key] = img
        return img
    }

    static func render(_ sketch: Sketch, size: CGSize) -> NSImage {
        let geo = Solver.evaluate(sketch)
        var s = sketch
        if let fit = SketchRenderer.fittingView(for: sketch, geometry: geo, size: size, padding: 34) {
            s.view = fit
        } else {
            s.view = ViewState(center: .zero, scale: 30)
        }
        return NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(.white)
            ctx.fill(rect)
            SketchRenderer(sketch: s, geometry: geo, viewport: Viewport(s.view, size: size)).draw(in: ctx)
            return true
        }
    }
}
