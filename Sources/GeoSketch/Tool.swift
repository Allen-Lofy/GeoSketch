import GeoKernel

/// 工具栏上的工具。plugin 是插件里（或自己做的）自定义工具，后面跟它的编号
enum Tool: Hashable, CaseIterable, Identifiable {
    case select, point, segment, fixedSegment, line, ray, vector, circle, circleRadius, circle3, arc, polygon, regularPolygon
    case vectorAt
    case midpoint, divide, intersection, perpendicular, parallel, perpBisector, angleBisector
    case triangleCenters, angleWithSize, compass, harmonic
    case ellipse, hyperbola, parabola, function, tangent, functionPoints, region
    case freeTransform, translate, rotate, reflect, centralSymmetry, dilate, invert, matrix, iterate
    case angleMark, fill, trim, slider, locus
    case solid, section, text, ink, grid, frame, custom
    case plugin(String)

    /// 自带工具的编号：存在工作区、快捷键里，不能改
    private static let names: [Tool: String] = [
        .select: "select", .point: "point", .segment: "segment", .fixedSegment: "fixedSegment", .line: "line", .ray: "ray",
        .vector: "vector", .circle: "circle", .circleRadius: "circleRadius", .circle3: "circle3", .arc: "arc", .polygon: "polygon",
        .regularPolygon: "regularPolygon", .vectorAt: "vectorAt", .midpoint: "midpoint", .divide: "divide", .intersection: "intersection",
        .perpendicular: "perpendicular", .parallel: "parallel", .perpBisector: "perpBisector", .angleBisector: "angleBisector",
        .triangleCenters: "triangleCenters", .angleWithSize: "angleWithSize", .compass: "compass", .harmonic: "harmonic",
        .ellipse: "ellipse", .hyperbola: "hyperbola", .parabola: "parabola", .function: "function", .tangent: "tangent",
        .functionPoints: "functionPoints", .region: "region", .freeTransform: "freeTransform", .translate: "translate", .rotate: "rotate",
        .reflect: "reflect", .centralSymmetry: "centralSymmetry", .dilate: "dilate", .invert: "invert", .matrix: "matrix",
        .iterate: "iterate", .angleMark: "angleMark", .fill: "fill", .trim: "trim", .slider: "slider", .locus: "locus", .solid: "solid",
        .section: "section", .text: "text", .ink: "ink", .grid: "grid", .frame: "frame", .custom: "custom"
    ]
    /// 自带的工具，按工具栏里的顺序
    static let allCases: [Tool] = [
        .select, .point, .segment, .fixedSegment, .line, .ray,
        .vector, .circle, .circleRadius, .circle3, .arc, .polygon,
        .regularPolygon, .vectorAt, .midpoint, .divide, .intersection,
        .perpendicular, .parallel, .perpBisector, .angleBisector,
        .triangleCenters, .angleWithSize, .compass, .harmonic,
        .ellipse, .hyperbola, .parabola, .function, .tangent,
        .functionPoints, .region, .freeTransform, .translate, .rotate,
        .reflect, .centralSymmetry, .dilate, .invert, .matrix,
        .iterate, .angleMark, .fill, .trim, .slider, .locus, .solid,
        .section, .text, .ink, .grid, .frame, .custom
    ]
    private static let byName = Dictionary(uniqueKeysWithValues: names.map { ($1, $0) })
    static let pluginPrefix = "plugin:"
    /// 自带的，加上现在能用的插件工具
    static var available: [Tool] { allCases + PluginRegistry.tools }

    var rawValue: String {
        if case .plugin(let id) = self { return Self.pluginPrefix + id }
        return Self.names[self] ?? ""
    }
    /// 插件工具要装着、没停用才有
    init?(rawValue: String) {
        if rawValue.hasPrefix(Self.pluginPrefix) {
            let id = String(rawValue.dropFirst(Self.pluginPrefix.count))
            guard PluginRegistry.entry(id) != nil else { return nil }
            self = .plugin(id)
        } else if let t = Self.byName[rawValue] { self = t } else { return nil }
    }
    /// 工作区里能存的编号：停用的插件工具也留着，启用后还在原处
    static func isKnown(_ raw: String) -> Bool { raw.hasPrefix(pluginPrefix) || byName[raw] != nil }
    var isPlugin: Bool { if case .plugin = self { return true }; return false }
    /// 用自定义工具的方式作图：插件工具，和“自定义工具”入口
    var isCustom: Bool { self == .custom || isPlugin }

    var id: String { rawValue }

    static let groups: [[Tool]] = [
        [.select, .point, .segment, .fixedSegment, .line, .ray, .vector, .vectorAt, .circle, .circleRadius, .circle3, .arc, .polygon, .regularPolygon],
        [.midpoint, .divide, .intersection, .perpendicular, .parallel, .perpBisector, .angleBisector,
         .triangleCenters, .angleWithSize, .compass, .harmonic],
        [.ellipse, .hyperbola, .parabola, .function, .tangent, .functionPoints, .region],
        [.freeTransform, .translate, .rotate, .reflect, .centralSymmetry, .dilate, .invert, .matrix, .iterate],
        [.angleMark, .fill, .trim, .slider, .locus, .text, .ink, .grid, .frame, .custom],
        [.solid, .section],
    ]

    var title: String {
        switch self {
        case .select: return "选择 / 移动"
        case .point: return "点"
        case .segment: return "线段"
        case .fixedSegment: return "定长线段"
        case .line: return "直线"
        case .ray: return "射线"
        case .vector: return "向量"
        case .vectorAt: return "平移向量（作相等向量）"
        case .circle: return "圆（圆心 + 圆上一点）"
        case .circle3: return "圆（过三点）"
        case .circleRadius: return "圆（圆心 + 半径）"
        case .regularPolygon: return "正多边形"
        case .polygon: return "多边形"
        case .arc: return "圆弧 / 扇形"
        case .midpoint: return "中点"
        case .trim: return "修剪（删掉交点之间的一段）"
        case .harmonic: return "调和点 / 调和线"
        case .divide: return "n 等分点"
        case .intersection: return "交点"
        case .perpendicular: return "垂线"
        case .parallel: return "平行线"
        case .perpBisector: return "垂直平分线"
        case .angleBisector: return "角平分线"
        case .triangleCenters: return "三角形的心（外心、内心、重心、垂心）"
        case .angleWithSize: return "定角"
        case .compass: return "圆规"
        case .ellipse: return "椭圆（两焦点 + 曲线上一点）"
        case .hyperbola: return "双曲线（两焦点 + 曲线上一点）"
        case .parabola: return "抛物线（焦点 + 准线）"
        case .function: return "函数图像 / 曲线方程"
        case .tangent: return "切线"
        case .functionPoints: return "零点与极值点"
        case .region: return "区域（定积分）"
        case .fill: return "填充（点哪块填哪块）"
        case .freeTransform: return "自由变换（缩放、拉伸、旋转）"
        case .translate: return "平移"
        case .rotate: return "旋转"
        case .reflect: return "轴对称"
        case .centralSymmetry: return "中心对称"
        case .dilate: return "位似"
        case .invert: return "反演"
        case .matrix: return "矩阵变换"
        case .iterate: return "迭代"
        case .angleMark: return "角标记"
        case .slider: return "参数滑块"
        case .locus: return "轨迹"
        case .solid: return "立体图形"
        case .section: return "截面"
        case .text: return "LaTeX 文本"
        case .ink: return "手写批注"
        case .custom: return "自定义工具"
        case .plugin(let id): return PluginRegistry.entry(id)?.tool.name ?? "停用的插件工具"
        case .grid: return "网格"
        case .frame: return "坐标轴（可以放多个）"
        }
    }

    /// 默认快捷键；实际用的见 ShortcutStore
    var shortcut: Character? {
        switch self {
        case .select: return "v"
        case .point: return "p"
        case .segment: return "s"
        case .line: return "l"
        case .ray: return "r"
        case .circle: return "c"
        case .polygon: return "g"
        case .midpoint: return "m"
        case .intersection: return "i"
        case .text: return "t"
        case .ink: return "d"
        case .angleMark: return "a"
        case .function: return "f"
        case .fill: return "b"
        default: return nil
        }
    }

    var isTransform: Bool { [.translate, .rotate, .reflect, .centralSymmetry, .dilate, .invert, .matrix].contains(self) }

    /// 根据已选输入数量给出提示
    func hint(step: Int, hasSources: Bool = false) -> String {
        if isTransform && !hasSources {
            return "单击要\(title)的对象（也可以先选中多个对象再选这个工具）"
        }
        switch self {
        case .select: return "单击选择，拖动移动；在空白处拖动可框选；双击编辑标注；双指滑动平移，捏合或 ⌘ / ⌥ + 滚轮缩放"
        case .point: return "在空白处、线或曲线上、交点处、立体图形的棱上或圆柱圆锥的圆周 / 母线上单击创建点"
        case .segment, .line, .ray: return step == 0 ? "选择或创建第一个点" : "选择或创建第二个点"
        case .vector: return step == 0 ? "选择或创建向量的起点" : "选择或创建向量的终点"
        case .vectorAt: return step == 0 ? "选择一个向量" : "选择或创建新的起点，作与它相等的向量"
        case .circle: return step == 0 ? "选择圆心" : "选择圆上一点"
        case .circle3: return "依次选择圆上的三个点（\(step)/3）"
        case .fixedSegment: return "选择或创建线段的起点，然后输入长度"
        case .circleRadius: return "选择或创建圆心，然后输入半径"
        case .regularPolygon: return step == 0 ? "选择或创建一条边的第一个顶点" : "选择第二个顶点，然后输入边数（逆时针方向作图）"
        case .polygon: return step < 3 ? "依次选择顶点（已选 \(step) 个）" : "继续选择顶点，或单击第一个顶点闭合"
        case .arc: return ["选择圆心", "选择圆弧起点（决定半径）", "选择终点方向（逆时针）"][min(step, 2)]
        case .divide: return step == 0 ? "选择一条线段、圆弧或圆，或依次选两个点，然后输入份数" : "选择第二个点"
        case .midpoint: return step == 0 ? "选择一条线段，或选择第一个点" : "选择第二个点"
        case .harmonic: return ["依次选择 A、B、C 三个点（作 C 关于 A、B 的调和点），或三条共点直线 a、b、c（作第四调和线）",
                                "选择第二个（B 或 b）", "选择第三个（C 或 c）"][min(step, 2)]
        case .perpBisector: return step == 0 ? "选择一条线段，或选择第一个点" : "选择第二个点"
        case .intersection: return step == 0 ? "单击两条线的交叉处，或选择第一个对象" : "选择第二个对象"
        case .perpendicular, .parallel: return "选择一条线和一个点（顺序不限）"
        case .angleBisector: return ["选择角一边上的点", "选择角的顶点", "选择另一边上的点"][min(step, 2)]
        case .triangleCenters: return step == 0 ? "单击一个三角形，或依次选择三个顶点" : "继续选择顶点（\(step)/3）"
        case .angleWithSize: return step == 0 ? "单击角的顶点" : "再单击角一边上的点，然后输入角度或点角标记/滑块"
        case .compass: return step == 0 ? "选择一条线段（或依次选两个点）作为半径" : (step == 1 ? "选择半径的另一个端点" : "选择圆心")
        case .ellipse, .hyperbola: return ["选择第一个焦点", "选择第二个焦点", "选择曲线经过的点"][min(step, 2)]
        case .parabola: return "选择焦点和准线（顺序不限）"
        case .function: return "在下方面板输入函数、参数方程、圆锥曲线、分段函数或数列，回车加入画板"
        case .functionPoints: return "单击函数图像，标出当前画面里的零点和极值点"
        case .region:
            return step == 0 ? "单击上方的曲线（函数图像或直线）"
                             : "单击下方的曲线；或单击空白处，取曲线与 x 轴之间的区域"
        case .tangent:
            return step == 0 ? "选择曲线（圆、圆锥曲线、函数图像、参数曲线）和一个点，顺序不限；点在曲线上作该点处的切线，在曲线外作过该点的所有切线"
                             : "再选择另一个：曲线，或者点（可以直接点在曲线上新建切点）"
        case .freeTransform: return "单击要变换的图形，然后拖框上的方块缩放、拉伸，拖圆点旋转"
        case .translate: return step == 0 ? "选择平移向量的起点" : "选择平移向量的终点"
        case .rotate: return "选择旋转中心，然后输入角度"
        case .reflect: return "选择对称轴（直线、线段、坐标轴）"
        case .centralSymmetry: return "选择对称中心"
        case .dilate: return "选择位似中心，然后输入位似比"
        case .invert: return "选择反演圆"
        case .matrix: return "填写二阶矩阵"
        case .iterate: return "依次选择原象点，选完按回车或点“下一步”"
        case .angleMark: return ["选择角一边上的点", "选择角的顶点", "选择另一边上的点"][min(step, 2)] + "（90° 自动画成直角符号）"
        case .trim: return "单击线段、直线、射线、圆、圆弧、椭圆、双曲线、抛物线、函数图像、参数曲线在两个交点之间的那一段，把它删掉（红色虚线是要删的部分）"
        case .fill: return "单击由线、圆、曲线围起来的区域，把它填上颜色；按住 ⇧ 单击别的区域加进同一个填充，再点一次去掉"
        case .slider: return "单击放置参数滑块；滑块的名字可以在函数、方程、旋转角中当变量用"
        case .locus: return step == 0 ? "选择要描出轨迹的点（例如中点、交点）" : "选择驱动它运动的点（线上 / 圆上的点）或滑块"
        case .solid: return "单击放置立体图形（底面中心放在单击处）"
        case .section: return "依次选择立体图形上的三个点（顶点、棱上的点、底面圆周或母线上的点、中点），作截面（\(step)/3）"
        case .text: return "单击放置 LaTeX 文本"
        case .ink: return "按住拖动手写批注；右侧属性栏可切换钢笔、荧光笔、橡皮擦以及颜色和粗细"
        case .custom, .plugin: return "在右侧选一个自定义工具，然后依次单击已知对象"
        case .grid: return "单击放一个网格，左下角在单击处（放不下会挪进画面）；大小、颜色在右侧属性里改"
        case .frame: return "单击放一组坐标轴，原点在单击处；长度、刻度、名字在右侧属性里改"
        }
    }

    /// 悬停时高亮的对象类型
    var hoverKinds: Set<ObjectKind>? {
        let curves: Set<ObjectKind> = [.point, .line, .circle, .function, .conic, .arc]
        switch self {
        case .select, .freeTransform: return nil
        case .point, .segment, .line, .ray, .vector, .circle, .circle3, .polygon, .angleBisector, .angleMark,
             .fixedSegment, .circleRadius, .regularPolygon,
             .arc, .ellipse, .hyperbola:
            return curves
        case .midpoint, .perpBisector, .perpendicular, .parallel, .parabola, .vectorAt, .compass: return [.point, .line]
        case .divide: return [.point, .line, .arc, .circle]
        case .harmonic: return [.point, .line]
        case .triangleCenters: return [.point, .polygon]
        case .angleWithSize: return [.point, .angle, .slider]
        case .intersection: return [.line, .circle, .function, .conic, .arc]
        case .tangent: return [.point, .circle, .function, .conic, .arc]
        case .functionPoints: return [.function]
        case .region: return [.function, .line]
        case .invert: return [.point, .line, .circle, .polygon, .conic, .arc, .locus, .function]
        case .translate, .rotate, .reflect, .centralSymmetry, .dilate, .matrix:
            return [.point, .line, .circle, .polygon, .conic, .arc, .angle, .solid, .locus, .function, .image]
        case .iterate: return [.point]
        case .locus: return [.point, .slider]
        case .section: return [.point]
        case .text, .ink, .function, .solid, .slider, .fill, .grid, .frame: return []
        case .custom, .plugin: return [.point, .line, .circle, .polygon, .conic, .arc, .function]
        case .trim: return [.line, .circle, .arc, .function, .conic]
        }
    }
}
