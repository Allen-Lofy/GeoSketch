import SwiftUI
import GeoKernel

// 工具的短名字、“全部工具”面板的分类和搜索，右栏哪些折叠项开着。Mac、网页、iPad 共用

extension Tool {
    /// 图标下面写的、面板里列的名字（title 是全称，带用法）
    var shortName: String {
        switch self {
        case .select: return "选择"
        case .vectorAt: return "平移向量"
        case .circle: return "圆"
        case .circleRadius: return "定半径圆"
        case .circle3: return "过三点圆"
        case .arc: return "圆弧"
        case .divide: return "等分点"
        case .perpBisector: return "中垂线"
        case .triangleCenters: return "四心"
        case .harmonic: return "调和点"
        case .ellipse: return "椭圆"
        case .hyperbola: return "双曲线"
        case .parabola: return "抛物线"
        case .function: return "函数"
        case .functionPoints: return "零点极值"
        case .region: return "定积分"
        case .freeTransform: return "变换"
        case .matrix: return "矩阵"
        case .angleMark: return "标角"
        case .fill: return "填充"
        case .trim: return "修剪"
        case .slider: return "滑块"
        case .solid: return "立体"
        case .text: return "文字"
        case .ink: return "手写"
        case .frame: return "坐标轴"
        case .custom: return "自定义"
        default: return title
        }
    }

    /// 搜索时还认这些叫法
    private var aliases: String {
        switch self {
        case .point: return "动点 自由点 定点"
        case .segment: return "连线 连接 边"
        case .fixedSegment: return "固定长度 已知长度"
        case .vector: return "有向线段 箭头"
        case .vectorAt: return "相等向量"
        case .circle: return "圆心"
        case .circleRadius: return "半径 已知半径"
        case .circle3: return "外接圆 三点共圆"
        case .arc: return "扇形 弧 弓形"
        case .polygon: return "三角形 四边形 平行四边形 梯形"
        case .regularPolygon: return "正方形 等边三角形 正三角形 正六边形"
        case .midpoint: return "中线 中位线"
        case .divide: return "三等分 平分线段"
        case .intersection: return "相交"
        case .perpendicular: return "垂足 高 高线 垂直 作垂线"
        case .parallel: return "平行"
        case .perpBisector: return "垂直平分线"
        case .angleBisector: return "平分角"
        case .triangleCenters: return "外接圆 内切圆"
        case .angleWithSize: return "已知角度 固定角度"
        case .compass: return "搬长度 截取"
        case .ellipse, .hyperbola, .parabola: return "圆锥曲线 焦点 准线"
        case .function: return "方程 曲线 输入 参数方程 极坐标 隐函数 分段函数 数列"
        case .functionPoints: return "最值 最大值 最小值 顶点"
        case .region: return "面积 阴影 曲边梯形"
        case .freeTransform: return "放大 缩小 倾斜"
        case .reflect: return "对称轴 翻折 折叠 镜像"
        case .dilate: return "缩放 放缩 相似"
        case .iterate: return "重复 分形"
        case .angleMark: return "直角 度数 角度"
        case .fill: return "阴影 涂色 上色"
        case .trim: return "剪刀 裁剪 截断"
        case .slider: return "参数 变量 动画"
        case .locus: return "动点轨迹"
        case .solid: return "正方体 长方体 圆柱 圆锥 圆台 棱柱 棱锥 球 三维"
        case .section: return "切面"
        case .text: return "公式 标注 说明"
        case .ink: return "画笔 笔 批注 涂鸦"
        case .grid: return "方格 格点"
        case .frame: return "坐标系"
        case .custom: return "插件 宏"
        default: return ""
        }
    }

    /// 菜单栏里的“构造”“变换”：每段之间画一条线。Mac、网页共用
    static let menus: [(title: String, groups: [[Tool]])] = [
        ("构造", [[.midpoint, .divide, .intersection], [.perpendicular, .parallel, .perpBisector, .angleBisector], [.triangleCenters, .harmonic], [.angleWithSize, .compass]]),
        ("变换", [[.freeTransform], [.translate, .rotate, .reflect, .centralSymmetry, .dilate], [.invert, .matrix], [.iterate]]),
    ]
    /// 菜单里的名字：“变换”菜单里不能再有一项叫“变换”
    var menuName: String { self == .freeTransform ? "自由变换" : shortName }

    /// “全部工具”面板的分类；装了插件时最后多一类
    static var catalog: [(name: String, tools: [Tool])] {
        var out: [(name: String, tools: [Tool])] = [
            ("点和线", [.point, .segment, .fixedSegment, .line, .ray, .vector, .vectorAt, .divide]),
            ("圆和多边形", [.circle, .circleRadius, .circle3, .arc, .polygon, .regularPolygon]),
            ("按条件作图", [.midpoint, .intersection, .perpendicular, .parallel, .perpBisector, .angleBisector, .triangleCenters, .angleWithSize, .compass, .harmonic]),
            ("函数和曲线", [.function, .ellipse, .hyperbola, .parabola, .tangent, .functionPoints, .region, .locus, .slider]),
            ("变换", [.freeTransform, .translate, .rotate, .reflect, .centralSymmetry, .dilate, .invert, .matrix, .iterate]),
            ("标注和其他", [.angleMark, .fill, .trim, .text, .ink, .grid, .frame, .solid, .section, .custom]),
        ]
        if !PluginRegistry.tools.isEmpty { out.append(("插件", PluginRegistry.tools)) }
        return out
    }

    /// 按名字、别名搜；空格隔开的几个词都要有。名字对得上的排在前面
    static func search(_ query: String) -> [(name: String, tools: [Tool])] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return catalog }
        func hit(_ text: String) -> Bool { let t = text.lowercased(); return words.allSatisfy(t.contains) }
        let all = catalog.flatMap(\.tools)
        let named = all.filter { hit($0.shortName + " " + $0.title) }
        let found = named + all.filter { !named.contains($0) && hit($0.shortName + " " + $0.title + " " + $0.aliases) }
        return found.isEmpty ? [] : [("找到 \(found.count) 个", found)]
    }
}

extension WorkspaceStore {
    /// 从“全部工具”面板拖进工具栏：放在 after 后面单独一格；没拖到工具上就放回它默认的那一栏
    func place(_ raw: String, after: String? = nil) {
        guard Tool(rawValue: raw) != nil, raw != after, raw != Tool.select.rawValue else { return }
        change { $0.update(currentID) { w in
            guard let after, w.layout.contains(where: { $0.tools.contains(after) }) else {
                if !w.tools.contains(raw) { w.tools.append(raw) }
                return
            }
            w.editSections { secs in
                for i in secs.indices { secs[i].groups = secs[i].groups.map { $0.filter { $0 != raw } }.filter { !$0.isEmpty } }
                for i in secs.indices {
                    guard let g = secs[i].groups.firstIndex(where: { $0.contains(after) }) else { continue }
                    secs[i].groups.insert([raw], at: g + 1)
                    return
                }
            }
        } }
    }

    /// 以现在这套为底另存一套，并换过去
    @discardableResult
    func duplicateCurrent() -> String {
        var id = ""
        let w = current
        change { id = $0.create(name: "我的工作区", tools: w.tools, sections: w.sections ?? w.layout) }
        currentID = id
        return state[id]?.name ?? ""
    }
}

/// 右栏里哪些折叠项开着（关掉再开、换一个对象都记得）
@MainActor
final class SidebarFolds: ObservableObject {
    enum ID: String { case label, measure, relatives, state, style, angles, motion }

    static let shared = SidebarFolds()
    private static let key = "sidebarFolds"
    private let defaults: UserDefaults
    @Published private(set) var open: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        open = Set((defaults.string(forKey: Self.key) ?? "").split(separator: " ").map(String.init))
    }

    func isOpen(_ id: ID) -> Bool { open.contains(id.rawValue) }
    func set(_ id: ID, _ on: Bool) {
        if on { open.insert(id.rawValue) } else { open.remove(id.rawValue) }
        defaults.set(open.sorted().joined(separator: " "), forKey: Self.key)
    }
    func toggle(_ id: ID) { set(id, !isOpen(id)) }
}

@MainActor
extension EditorModel {
    /// 右栏的标题：选中了什么
    var sidebarTitle: String {
        let objs = selectedObjects
        guard let o = objs.first else { return "画板" }
        guard objs.count == 1 else { return "选中了 \(objs.count) 个" }
        if o.kind == .polygon, let p = PolygonEdit(sketch, o.id, geometry) { return p.title }
        return o.kind == .axes || o.kind == .text ? o.kind.menuName : "\(o.kind.menuName) \(o.name)"
    }

    /// “标注”这一行收起来时右边写的
    var labelSummary: String {
        let shown = selectedObjects.filter { $0.label.visible }
        return shown.isEmpty ? "不显示" : AxesLayoutFormat.format(shown[0].label.fontSize, decimals: 1) + " 号"
    }

    /// “隐藏、锁定”这一行收起来时右边写的：平时空着，有特别的才写
    var stateSummary: String {
        let objs = selectedObjects
        var s: [String] = []
        if objs.contains(where: \.hidden) { s.append("已隐藏") }
        if objs.contains(where: { $0.showWhen != nil }) { s.append("有条件") }
        if objs.contains(where: \.locked) { s.append("已锁定") }
        return s.joined(separator: "、")
    }
}
