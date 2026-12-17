import Foundation

/// 迭代中的单个点对应：原象点 → 象点
public struct IterationPair: Codable, Equatable, Hashable, Sendable {
    public var source: UUID
    public var target: UUID

    public init(source: UUID, target: UUID) {
        self.source = source
        self.target = target
    }
}

/// 迭代定义：把依赖于原象点的一段构造按一组或多组对应重复若干层
public struct IterationSpec: Codable, Equatable, Sendable {
    /// 一组或多组对应；每组是 [原象点 → 象点] 的有序列表，各组的原象点序列相同
    public var maps: [[IterationPair]]
    /// 迭代深度（数字、滑块名或表达式，向下取整，0 表示不迭代）
    public var depth: String
    /// 是否只显示最后一层（原图照常显示）
    public var onlyLast: Bool
    /// 副本里是否也画点（默认不画：分形里每份都画点会糊成一片）
    public var showPoints: Bool = false

    /// 正式求解的总份数上限
    public static let maxCopies = 8000
    /// 允许的最大深度
    public static let maxDepth = 12
    /// 拖动 / 动画草稿模式下的份数上限（松手后补全）
    public static let draftMaxCopies = 300
    /// TikZ / CeTZ 导出时提示代码较长的份数阈值
    public static let exportWarnCopies = 150

    public init(maps: [[IterationPair]], depth: String = "3", onlyLast: Bool = false, showPoints: Bool = false) {
        self.maps = maps
        self.depth = depth
        self.onlyLast = onlyLast
        self.showPoints = showPoints
    }

    private enum CodingKeys: String, CodingKey { case maps, depth, onlyLast, showPoints }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maps = try c.decode([[IterationPair]].self, forKey: .maps)
        depth = try c.decode(String.self, forKey: .depth)
        onlyLast = try c.decodeIfPresent(Bool.self, forKey: .onlyLast) ?? false
        showPoints = try c.decodeIfPresent(Bool.self, forKey: .showPoints) ?? false
    }

    /// 公共的原象点有序列表（取第一组的 source 序列）
    public var sources: [UUID] {
        maps.first?.map(\.source) ?? []
    }

    /// 全部依赖的点 UUID（原象点与象点，去重保序）
    public var dependencies: [UUID] {
        var seen = Set<UUID>()
        var out: [UUID] = []
        for group in maps {
            for pair in group {
                if seen.insert(pair.source).inserted { out.append(pair.source) }
                if seen.insert(pair.target).inserted { out.append(pair.target) }
            }
        }
        return out
    }

    /// 按映射替换对象 UUID（插入模板、拷贝粘贴时用）
    public func remapped(_ m: [UUID: UUID]) -> IterationSpec {
        IterationSpec(
            maps: maps.map { group in
                group.map { IterationPair(source: m[$0.source] ?? $0.source, target: m[$0.target] ?? $0.target) }
            },
            depth: depth,
            onlyLast: onlyLast
        )
    }

    /// 校验对应表结构是否合法：至少 1 组、非空、原象点不重复且各组原象点相同
    public var isValidStructure: Bool {
        guard let first = maps.first, !first.isEmpty else { return false }
        let baseSources = first.map(\.source)
        guard Set(baseSources).count == baseSources.count else { return false }
        return maps.allSatisfy { group in
            group.count == baseSources.count && zip(group, baseSources).allSatisfy { $0.source == $1 }
        }
    }
}

/// 迭代副本里的单个对象几何（记录原对象 ID，绘制与导出时沿用原对象样式）
public struct IterationItem: Equatable, Sendable {
    public var sourceID: UUID
    public var geometry: Geometry

    public init(sourceID: UUID, geometry: Geometry) {
        self.sourceID = sourceID
        self.geometry = geometry
    }
}

/// 迭代求解得到的一份副本
public struct IterationCopy: Equatable, Sendable {
    /// 所在层数（从 1 开始）
    public var level: Int
    /// 该份副本中需要绘制的各对象几何（按原画板对象顺序）
    public var items: [IterationItem]

    public init(level: Int, items: [IterationItem]) {
        self.level = level
        self.items = items
    }
}

/// 迭代求解结果
public struct IterationGeom: Equatable, Sendable {
    /// 已算出的各层副本（1...actualDepth）
    public var copies: [IterationCopy]
    /// 请求的目标深度（经表达式求值取整，>= 0）
    public var requestedDepth: Int
    /// 实际完整算到的层数
    public var actualDepth: Int
    /// 是否因份数上限或深度上限被截断（不含仅拖动草稿降层）
    public var truncated: Bool
    /// 是否只显示最后一层
    public var onlyLast: Bool

    public init(copies: [IterationCopy], requestedDepth: Int, actualDepth: Int, truncated: Bool, onlyLast: Bool) {
        self.copies = copies
        self.requestedDepth = requestedDepth
        self.actualDepth = actualDepth
        self.truncated = truncated
        self.onlyLast = onlyLast
    }

    /// 实际需要绘制 / 命中 / 导出的副本（onlyLast 时只取最后一层）
    public var visibleCopies: [IterationCopy] {
        guard onlyLast else { return copies }
        guard actualDepth > 0 else { return [] }
        return copies.filter { $0.level == actualDepth }
    }

    /// 截断提示文案（未截断时为 nil）
    public var truncationNotice: String? {
        truncated ? "份数太多，已只算到第 \(actualDepth) 层" : nil
    }
}

extension Sketch {
    /// 迭代被重复的子图：依赖于原象点、不含原象点自身、不依赖本迭代对象，且不含坐标系 / 按钮 / 笔迹 / 文本 / 图片 / 滑块 / 轨迹 / 迭代
    public func iterationSubgraph(for iterID: UUID, sources: [UUID]) -> [GeoObject] {
        let sourceSet = Set(sources)
        guard !sourceSet.isEmpty else { return [] }
        let desc = descendants(of: sourceSet)
        let iterDesc = descendants(of: [iterID]).union([iterID])
        let excludedKinds: Set<ObjectKind> = [.axes, .button, .ink, .text, .image, .slider, .locus, .iteration, .sequence]
        return objects.filter { obj in
            desc.contains(obj.id)
                && !sourceSet.contains(obj.id)
                && !iterDesc.contains(obj.id)
                && !excludedKinds.contains(obj.kind)
        }
    }
}
