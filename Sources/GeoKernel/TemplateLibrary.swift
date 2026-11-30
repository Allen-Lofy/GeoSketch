import Foundation

/// 模板文件的读写。App 和 MCP 服务共用，保证两边看到的是同一套文件：
///
///     ~/Library/Application Support/GeoSketch/
///         Templates/<id>.json          自己的模板
///         BuiltinOverrides/<id>.json   修改过的内置模板（删除即恢复默认）
///         Trash/<id>.json              删除的模板（可以恢复）
///         favorites.json               收藏的模板 id
///
/// 设置环境变量 GEOSKETCH_HOME 可以换一个根目录（测试用）。
public struct TemplateLibrary: Sendable {
    public let base: URL

    public init(base: URL? = nil) {
        if let base {
            self.base = base
        } else if let home = ProcessInfo.processInfo.environment["GEOSKETCH_HOME"], !home.isEmpty {
            self.base = URL(fileURLWithPath: home, isDirectory: true)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.base = support.appendingPathComponent("GeoSketch", isDirectory: true)
        }
        for d in [userDirectory, overridesDirectory, trashDirectory] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    public var userDirectory: URL { base.appendingPathComponent("Templates", isDirectory: true) }
    public var overridesDirectory: URL { base.appendingPathComponent("BuiltinOverrides", isDirectory: true) }
    public var trashDirectory: URL { base.appendingPathComponent("Trash", isDirectory: true) }
    public var favoritesFile: URL { base.appendingPathComponent("favorites.json") }

    public static let builtinIDs = Set(BuiltinTemplates.all.map(\.id))
    public func isBuiltin(_ id: UUID) -> Bool { Self.builtinIDs.contains(id) }

    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func load(_ dir: URL) -> [SketchTemplate] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? Self.decoder.decode(SketchTemplate.self, from: Data(contentsOf: $0)) }
    }

    /// 自己的模板（按创建时间排序；旧版本的“我的模板”归到“其他”）
    public func userTemplates() -> [SketchTemplate] {
        load(userDirectory).filter { !isBuiltin($0.id) }
            .map { t in
                var t = t
                if t.category == "我的模板" || t.category.isEmpty { t.category = "其他" }
                return t
            }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func overrides() -> [UUID: SketchTemplate] {
        Dictionary(load(overridesDirectory).filter { isBuiltin($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// 内置模板（已应用用户的修改；分类固定）
    public func builtins(overrides: [UUID: SketchTemplate]? = nil) -> [SketchTemplate] {
        let o = overrides ?? self.overrides()
        return BuiltinTemplates.all.map { b in
            guard var t = o[b.id] else { return b }
            t.category = b.category
            return t
        }
    }

    /// 全部模板：内置在前
    public func all() -> [SketchTemplate] { builtins() + userTemplates() }

    /// 分类：内置分类在前，自建分类按出现顺序
    public func categories() -> [String] {
        var out = BuiltinTemplates.categories
        for t in userTemplates() where !out.contains(t.category) { out.append(t.category) }
        return out
    }

    public func url(for t: SketchTemplate) -> URL {
        (isBuiltin(t.id) ? overridesDirectory : userDirectory).appendingPathComponent("\(t.id.uuidString).json")
    }

    public func isModified(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: overridesDirectory.appendingPathComponent("\(id.uuidString).json").path)
    }

    public func save(_ t: SketchTemplate) throws {
        try Self.encoder.encode(t).write(to: url(for: t), options: .atomic)
    }

    /// 删除：自己的模板移到废纸篓（可恢复），内置模板恢复默认。返回废纸篓中的位置。
    @discardableResult
    public func delete(_ t: SketchTemplate) throws -> URL? {
        let src = url(for: t)
        if isBuiltin(t.id) {
            if FileManager.default.fileExists(atPath: src.path) { try FileManager.default.removeItem(at: src) }
            return nil
        }
        let dst = trashDirectory.appendingPathComponent("\(t.id.uuidString).json")
        if FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.removeItem(at: dst) }
        try FileManager.default.moveItem(at: src, to: dst)
        var favs = favorites() ?? []
        if let i = favs.firstIndex(of: t.id) {
            favs.remove(at: i)
            try? saveFavorites(favs)
        }
        return dst
    }

    public func trashed() -> [SketchTemplate] {
        load(trashDirectory).sorted { $0.createdAt < $1.createdAt }
    }

    public func restore(_ id: UUID) throws -> SketchTemplate {
        let src = trashDirectory.appendingPathComponent("\(id.uuidString).json")
        let t = try Self.decoder.decode(SketchTemplate.self, from: Data(contentsOf: src))
        try save(t)
        try FileManager.default.removeItem(at: src)
        return t
    }

    /// 收藏列表；文件不存在时返回 nil（App 会从旧的偏好设置迁移）
    public func favorites() -> [UUID]? {
        guard let data = try? Data(contentsOf: favoritesFile),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        return ids.compactMap(UUID.init)
    }

    public func saveFavorites(_ ids: [UUID]) throws {
        try Self.encoder.encode(ids.map(\.uuidString)).write(to: favoritesFile, options: .atomic)
    }
}
