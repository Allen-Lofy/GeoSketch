import AppKit
import GeoKernel

/// 模板库（文件读写见 GeoKernel.TemplateLibrary，与 MCP 服务共用）。
/// 监视模板文件夹：外部（例如 MCP）增删改模板后自动刷新。
@MainActor
final class TemplateStore: ObservableObject {
    static let shared = TemplateStore()

    @Published private(set) var userTemplates: [SketchTemplate] = []
    /// 修改过的内置模板（按内置模板 id）
    @Published private(set) var overrides: [UUID: SketchTemplate] = [:]
    /// 收藏的模板 id（内置模板、自己的模板都可以收藏）
    @Published private(set) var favorites: [UUID] = []
    let library = TemplateLibrary()
    var directory: URL { library.userDirectory }
    var overridesDirectory: URL { library.overridesDirectory }
    private let builtinIDs = TemplateLibrary.builtinIDs
    private var thumbnails: [String: NSImage] = [:]
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var pendingReload: DispatchWorkItem?

    init() {
        if let f = library.favorites() {
            favorites = f
        } else {
            // 旧版本把收藏存在偏好设置里：迁移到 favorites.json（MCP 也能读写）
            favorites = (UserDefaults.standard.stringArray(forKey: "favoriteTemplates") ?? []).compactMap(UUID.init)
            try? library.saveFavorites(favorites)
        }
        reload()
        watch()
    }

    func reload() {
        let users = library.userTemplates()
        let ovs = library.overrides()
        if users != userTemplates { userTemplates = users }
        if ovs != overrides { overrides = ovs }
        if let f = library.favorites(), f != favorites { favorites = f }
    }

    /// 监视模板文件夹和收藏文件：文件变化后（稍等片刻合并多次写入）重新加载
    private func watch() {
        for dir in [library.userDirectory, library.overridesDirectory, library.base] {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            src.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleReload() }
            }
            src.setCancelHandler { close(fd) }
            src.resume()
            watchers.append(src)
        }
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.thumbnails.removeAll()
                self?.reload()
            }
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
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

    /// 所有分类。space：三维画板里的次序
    func categories(space: Bool) -> [String] { BuiltinTemplates.categories(with: userTemplates, space: space) }

    /// 某个分类下的模板：内置模板在前，自己的模板在后。space：只要三维的
    func templates(in category: String, space: Bool) -> [SketchTemplate] {
        (builtins + userTemplates).filter { $0.category == category && (!space || $0.isSpace) }
    }

    var favoriteTemplates: [SketchTemplate] {
        favorites.compactMap { template(id: $0) }
    }

    func isFavorite(_ t: SketchTemplate) -> Bool { favorites.contains(t.id) }

    func toggleFavorite(_ t: SketchTemplate) {
        if let i = favorites.firstIndex(of: t.id) { favorites.remove(at: i) } else { favorites.append(t.id) }
        try? library.saveFavorites(favorites)
    }

    /// 把自己的模板移到另一个分类（内置模板的分类固定）
    func move(_ t: SketchTemplate, to category: String) {
        guard !isBuiltin(t) else { return }
        var n = t
        n.category = category
        try? save(n)
    }
    func isModified(_ t: SketchTemplate) -> Bool { overrides[t.id] != nil }

    func url(for t: SketchTemplate) -> URL { library.url(for: t) }

    /// 内置模板恢复默认
    func resetBuiltin(_ t: SketchTemplate) {
        _ = try? library.delete(t)
        thumbnails = thumbnails.filter { !$0.key.hasPrefix(t.id.uuidString) }
        reload()
    }

    func save(_ t: SketchTemplate) throws {
        try library.save(t)
        thumbnails = thumbnails.filter { !$0.key.hasPrefix(t.id.uuidString) }
        reload()
    }

    /// 用新内容覆盖模板（保留 id、名字、分类、创建时间）
    func replaceContent(of t: SketchTemplate, with fresh: SketchTemplate) throws {
        var n = t
        (n.objects, n.view, n.space) = (fresh.objects, fresh.view, fresh.space)
        try save(n)
    }

    /// 复制一份为“我的模板”（内置模板不能直接修改）
    @discardableResult
    func duplicate(_ t: SketchTemplate) throws -> SketchTemplate {
        let copy = SketchTemplate(name: t.name + "（副本）", category: t.category, objects: t.objects, view: t.view, space: t.space)
        try save(copy)
        return copy
    }

    /// 在新窗口中打开模板进行编辑；窗口顶部会出现“保存到模板”按钮
    func openForEditing(_ t: SketchTemplate) {
        var sketch = t.asSketch
        sketch.templateID = t.id
        if !t.isSpace { sketch.ensureAxisLines() }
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
        // 移到废纸篓（GeoSketch/Trash），可以通过 MCP 的 restore_template 恢复
        _ = try? library.delete(t)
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
        let key = t.id.uuidString + "\(t.count)" + t.name
        if let img = thumbnails[key] { return img }
        let img = Self.render(t, size: CGSize(width: 330, height: 220))
        thumbnails[key] = img
        return img
    }

    /// shrink：三维图里字的大小，越小字越大；缩略图显示时还要缩到三分之一
    static func render(_ t: SketchTemplate, size: CGSize, shrink: Double = 0.68) -> NSImage {
        guard let scene = t.space else { return render(t.asSketch, size: size) }
        #if os(macOS)
        return SpacePreset.image(size) { SpacePreset.draw(scene, in: $0, size: $1, shrink: shrink) }   // 直接画成位图：遮挡要算，不能每次显示都重画
        #else
        return NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(.white)
            ctx.fill(rect)
            SpacePreset.draw(scene, in: ctx, size: size, shrink: shrink)
            return true
        }
        #endif
    }

    static func render(_ sketch: Sketch, size: CGSize) -> NSImage {
        let l = TemplateThumbnail.layout(sketch, size: size)
        return NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(.white)
            ctx.fill(rect)
            ctx.scaleBy(x: l.scale, y: l.scale)
            SketchRenderer(sketch: l.sketch, geometry: l.geometry, viewport: l.viewport).draw(in: ctx)
            return true
        }
    }
}
