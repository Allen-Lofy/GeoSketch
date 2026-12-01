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
        try? library.delete(t)
        thumbnails = thumbnails.filter { !$0.key.hasPrefix(t.id.uuidString) }
        reload()
    }

    func save(_ t: SketchTemplate) throws {
        try library.save(t)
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
        // 移到废纸篓（GeoSketch/Trash），可以通过 MCP 的 restore_template 恢复
        try? library.delete(t)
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

    /// 缩略图：先按画布的比例（文字是正常字号）摆好整张图，再把整个画面连同文字等比缩进缩略图，
    /// 文字和图形的比例接近画布上的样子，不会出现“图缩小了、字还是原来那么大”而挤成一团、被截断。
    static func render(_ sketch: Sketch, size: CGSize) -> NSImage {
        let geo = Solver.evaluate(sketch)
        let pad: CGFloat = 16
        var s = sketch
        let fit = SketchRenderer.fittingView(for: sketch, geometry: geo, size: size, padding: 34)
        let center = fit?.center ?? .zero

        // 内容范围只算有限的对象 + 所有文字和标注（无限长的直线、坐标轴、函数图像会延伸到画布边缘，不算）
        var finite = s
        finite.objects = s.objects.filter { obj in
            switch geo[obj.id] {
            case .axes?, .function?: return false
            case .line(let l)?: return l.kind.isFinite
            default: return true
            }
        }
        /// 按画布比例摆好时，内容（含文字）的范围和缩进缩略图需要的倍数
        func layout(_ sk: Sketch) -> (Viewport, CGFloat)? {
            let big = Viewport(ViewState(center: center, scale: 50), size: CGSize(width: size.width * 8, height: size.height * 8))
            var fin = sk
            fin.objects = sk.objects.filter { o in finite.objects.contains { $0.id == o.id } }
            guard let b = SketchRenderer(sketch: fin, geometry: geo, viewport: big).contentBounds(),
                  b.width > 1, b.height > 1, !b.isInfinite else { return nil }
            // 最多放大到 1.25 倍，小图里的字不会被放得太大
            let k = min((size.width - 2 * pad) / b.width, (size.height - 2 * pad) / b.height, 1.25)
            let mid = big.toWorld(CGPoint(x: b.midX, y: b.midY))
            return (Viewport(ViewState(center: mid, scale: 50), size: CGSize(width: size.width / k, height: size.height / k)), k)
        }
        /// 点、线等对象的名字（A、B、C 这种短标签）放大 f 倍，离点的距离也一起放大
        func enlargeNames(_ f: Double) -> Sketch {
            var t = sketch
            for i in t.objects.indices where t.objects[i].kind != .text {
                t.objects[i].label.fontSize *= f
                t.objects[i].label.offset = t.objects[i].label.offset * f
            }
            return t
        }

        var vp: Viewport
        var k: CGFloat = 1
        // 整张图（含长段文字）按画布比例等比缩进缩略图；
        // 缩得太狠时，点和线的名字按不低于 0.8 倍显示，免得小到看不清（迭代几次，把放大后的标签也算进范围）
        if var l = layout(s) {
            var f = 1.0                                   // 短标签的放大倍数
            for _ in 0..<3 where Double(l.1) * f < 0.79 {
                f = 0.8 / Double(l.1)                     // 让 f × 缩小倍数 ≈ 0.8
                s = enlargeNames(f)
                guard let l2 = layout(s) else { break }
                l = l2
            }
            vp = l.0; k = l.1
        } else {
            // 只有坐标轴之类：按原来的方式适配
            s.view = fit ?? ViewState(center: .zero, scale: 30)
            vp = Viewport(s.view, size: size)
        }
        s.view = ViewState(center: vp.center, scale: vp.scale)
        let viewport = vp
        let scaleDown = k
        return NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(.white)
            ctx.fill(rect)
            ctx.scaleBy(x: scaleDown, y: scaleDown)
            SketchRenderer(sketch: s, geometry: geo, viewport: viewport).draw(in: ctx)
            return true
        }
    }
}
