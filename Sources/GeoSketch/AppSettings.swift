import AppKit
import SwiftUI
import GeoKernel

/// 智能吸附用的修饰键
enum SmartKey: String, Codable, CaseIterable, Identifiable {
    case control, option, command, shift
    var id: String { rawValue }
    var symbol: String { [.control: "⌃", .option: "⌥", .command: "⌘", .shift: "⇧"][self]! }
    var flag: NSEvent.ModifierFlags { [.control: .control, .option: .option, .command: .command, .shift: .shift][self]! }

    /// 没有 ⌘ 键的电脑（Windows）：Win 键会被系统拿走，只用 Ctrl、Alt、Shift，并按 Windows 的叫法显示
    nonisolated(unsafe) static var pcKeyboard = false
    /// 设置里能选的键
    static var choices: [SmartKey] { pcKeyboard ? [.control, .option, .shift] : allCases }
    /// 默认：中点、垂足、平行；水平、竖直、四心；暂停吸附
    static var defaults: (relation: SmartKey, direction: SmartKey, pause: SmartKey) {
        pcKeyboard ? (.control, .option, .shift) : (.control, .command, .option)
    }
    /// 给人看的名字：Mac 上是 ⌃⌥⌘⇧，Windows 上是 Ctrl、Alt、Shift
    var name: String { Self.pcKeyboard ? [.control: "Ctrl", .option: "Alt", .command: "Win", .shift: "Shift"][self]! : symbol }
}

/// 标签、公式的笔画粗细。数学字体的细笔画缩小打印后容易断，默认描粗一点
enum TextWeight: String, Codable, CaseIterable {
    case regular, medium, bold
    var title: String { switch self { case .regular: "细"; case .medium: "标准"; case .bold: "粗" } }
    /// 描边宽度，千分之一字号
    var stroke: Double { switch self { case .regular: 0; case .medium: 22; case .bold: 45 } }
}

enum RulerUnit: String, Codable, CaseIterable {
    case off = "关闭", math = "数学单位", mm, cm
}

/// ⌘C 拷贝出去的格式
enum CopyFormat: String, Codable, CaseIterable, Identifiable {
    /// emf 只在 Windows 版有
    /// [改动] sde：EduEditor 的图形剪贴板格式 SDE Graphics（只在 Windows 版有；粘到 EduEditor 绘图页直接是可编辑图形）
    case png, pdf, svg, emf, sde
    var id: String { rawValue }
    var title: String {
        switch self {
        case .png: return "PNG 图片"
        case .pdf: return "PDF（矢量）"
        case .svg: return "SVG（矢量）"
        case .emf: return "EMF（矢量，Word / WPS）"
        case .sde: return "SDE Graphics（EduEditer 图形）"
        }
    }
}

/// 外观：跟随系统，或者固定浅色、深色（画布始终是白纸）
enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// 图形始终以屏幕点保存，单位只影响输入和显示。
enum LineWidthUnit: String, Codable, CaseIterable {
    case pt, mm, px

    private var scale: Double {
        switch self {
        case .pt: return 1
        case .mm: return 25.4 / 72
        case .px: return 1 / 0.75
        }
    }

    func display(_ points: Double) -> Double { points * scale }
    func points(_ value: Double) -> Double { value / scale }
    func display(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        display(range.lowerBound)...display(range.upperBound)
    }
    var decimals: Int { self == .pt ? 2 : 4 }
    static let hint = "1 pt = 1/72 英寸，1 px = 0.75 pt（96 dpi）"
}

/// 手写批注模式
enum InkMode: String, Codable, CaseIterable, Identifiable {
    case pen, highlighter, eraser
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pen: return "钢笔"
        case .highlighter: return "荧光笔"
        case .eraser: return "橡皮擦"
        }
    }
}

/// 手写批注粗细档位
enum InkWidth: String, Codable, CaseIterable, Identifiable {
    case thin, medium, thick
    var id: String { rawValue }
    var title: String {
        switch self {
        case .thin: return "细"
        case .medium: return "中"
        case .thick: return "粗"
        }
    }
    /// 钢笔线宽（屏幕点）；荧光笔绘制时在此基础上加粗约 3 倍
    var lineWidth: Double {
        switch self {
        case .thin: return 1.5
        case .medium: return 2.5
        case .thick: return 4.0
        }
    }
}

/// 手写批注常用颜色
enum InkColors {
    static let presets: [(name: String, color: RGBA)] = [
        ("红", .red),
        ("蓝", .blue),
        ("墨黑", .ink),
        ("绿", RGBA(0.15, 0.6, 0.3)),
        ("橙", RGBA(0.9, 0.45, 0.1)),
        ("黄", RGBA(0.95, 0.75, 0.1)),
        ("紫", RGBA(0.55, 0.25, 0.75)),
    ]
}

/// 偏好设置（工作区和快捷键另外存）
struct AppSettings: Codable, Equatable {
    // 常规
    var returnToSelect = false
    var appearance = Appearance.system
    /// 删除父对象时，子对象尽量留在原处
    var deleteKeepsChildren = false
    var showInspector = true
    /// 每天查一次有没有新版本
    var checksUpdates = true
    // 顶栏显示哪些按钮。坐标系、运动、说明平时收在“更多”里，打开后单独放在顶栏上
    var toolbarAssistant = true
    var toolbarExport = true
    var toolbarHelp = false
    var toolbarInspector = true
    var toolbarMotion = false
    /// 左侧工具栏折叠：每组只显示一个工具，双击、长按（或右键）换成同组别的（像 Ps）
    var toolbarFolded = true
    /// 工具栏只有一列：一格一组，鼠标停在上面往右展开同组的
    var toolbarSingle = false
    /// 一格一组。单栏总是这样
    var toolbarFolds: Bool { toolbarFolded || toolbarSingle }
    enum ToolbarMode: Int, CaseIterable {
        case expanded, folded, single
        var title: String {
            switch self {
            case .expanded: return "双栏，每个工具一格"
            case .folded: return "双栏，同组的收在一格"
            case .single: return "单栏，悬停展开同组的"
            }
        }
    }
    var toolbarMode: ToolbarMode {
        get { toolbarSingle ? .single : toolbarFolded ? .folded : .expanded }
        set { toolbarSingle = newValue == .single; if newValue != .single { toolbarFolded = newValue == .folded } }
    }
    /// 工具图标下面写名字
    var toolNames = true
    var toolCards = true
    /// 公式输入：可视化（MathLive，所见即所得）或纯 LaTeX 源码
    var visualFormula = true
    var showCoordinates = true
    /// 状态栏里输入构造脚本的输入栏
    var showCommandInput = false
    var latexMacros = ""
    var tikzPreamble = ""
    static let macroExample = "\\newcommand{\\R}{\\mathbb{R}}\n\\newcommand{\\vv}[1]{\\overrightarrow{#1}}"
    static let preambleExample = "\\usepackage{amssymb}\n\\usetikzlibrary{arrows.meta}"
    // 标签：新建对象时
    var labelPoints = true
    var labelLines = false
    var labelCircles = false
    var labelFunctions = true
    var labelAngles = false
    /// 自动避让图形和其他标签
    var labelAuto = true
    /// 新建对象的标签字号
    var labelSize = LabelSpec.standardSize
    /// 公式、标签的笔画加粗多少
    var textWeight = TextWeight.medium
    /// 新建的点画不画圆点。不画时只留字母，编辑时有个淡色小点方便拖
    var pointDots = true
    // 点、线各自按需保存；未保存时保留自由点、交点等原有的分类配色。
    var creationStyles = CreationStyles()
    /// 自己建的样式，和改过的自带样式（见 BoardStyles.swift）
    var stylePresets: [StylePreset] = []
    /// 新画板用哪套样式
    var newLook = StylePreset.plainID
    // 新建多边形的样式
    var polygonColor = RGBA.brown
    var polygonFill = 0.15
    var polygonWidth = Style.standardWidth
    var polygonDash = DashStyle.solid
    var polygonPattern = FillPattern.solid
    var polygonMarks = 0
    /// 新建网格、坐标轴的大小和样式（在属性栏里“新建的都用这个样子”）
    var newGrid = GridPreset.grid
    var newFrame = GridPreset.frame
    /// 函数图像的标注跟着画面移动（缩放、平移时总留在画面里）；默认固定在曲线上的一点
    var functionLabelsFollowView = false
    /// 90° 的角标记自动画成直角符号（单个角标记可以在属性栏里另外设）
    var rightAngleSymbol = true
    // 变换
    var rotateKeepsOriginal = true
    var rotateMarksAngle = false
    /// ⌘ / Ctrl 拖端点延长线段时，延长出来的部分用什么线型（默认虚线）
    var extensionDash: DashStyle = .dashed
    /// 新插入的立体图形（含模板里的）保形：拖动只改大小
    var solidKeepsShape = false
    // 坐标系：新插入的坐标系有限延伸
    var axesFinite = false
    // 画布与导出
    var lineWidthUnit = LineWidthUnit.pt
    var rulerUnit = RulerUnit.off
    var mmPerUnit = 10.0
    var fixedEEScale = true
    /// 导出、拷贝到 EE 的大小跟着画板缩放：100% 时每个数学单位是 mmPerUnit 毫米，200% 时大一倍
    var eeFollowZoom = false
    /// 导出到 EduEditor 的线宽（毫米）和标签字号（磅）
    var wsdLineWidth = 0.2
    var eeLabelSize = 9.0
    var limitLowerView = false

    var pitchRange: ClosedRange<Double> { (limitLowerView ? 0.0 : -89.0)...89.0 }
    func constrainedPitch(_ angle: Double) -> Double { min(89, max(pitchRange.lowerBound, angle)) }
    var eeImportUnit: Double { fixedEEScale ? mmPerUnit * 400 : 4233.4 }
    var rulerFactor: Double {
        switch rulerUnit {
        case .mm: return mmPerUnit
        case .cm: return mmPerUnit / 10
        case .off, .math: return 1
        }
    }

    var newBackground = RGBA.white
    var exportBackground = true
    /// 导出、拷贝时线、点、字都换成纯黑（黑白打印用）；画板上不变
    var exportBlack = false
    /// 新画板用的模式，跟着上次在画板上选的走
    /// 导出（PNG/PDF/SVG/TikZ/CeTZ）和 ⌘C 拷贝图片时是否包含操作按钮（默认关）
    var exportButtons = false
    /// ⌘C 拷贝出去的格式（总会附带 PNG，粘回 GeoSketch 仍能编辑）
    var copyFormat = CopyFormat.png
    // 手写批注
    var inkMode = InkMode.pen
    var inkColor = RGBA.red
    /// 荧光笔单独一个颜色（默认黄色），和钢笔互不影响
    var highlighterColor = RGBA(0.95, 0.75, 0.1)
    var inkWidth = InkWidth.medium
    /// 当前模式（钢笔 / 荧光笔）用的颜色
    var currentInkColor: RGBA {
        get { inkMode == .highlighter ? highlighterColor : inkColor }
        set { if inkMode == .highlighter { highlighterColor = newValue } else { inkColor = newValue } }
    }
    // 吸附
    var snapGrid = true
    var alignmentGrid = AlignmentGrid()
    var snapAxes = true
    var snapAlign = true
    var snapAttach = true
    /// 吸附范围的倍数
    var snapStrength = 1.0
    var haptics = true
    // 智能吸附
    var smartSnap = true
    /// 建立真实的几何关系；否则只对齐位置
    var smartRelations = true
    var relationKey = SmartKey.defaults.relation
    var directionKey = SmartKey.defaults.direction
    var pauseKey = SmartKey.defaults.pause

    static let strengthRange = 0.25...3.0

    /// 每一项的说明（给 MCP 用）
    static let catalog: [(key: String, about: String)] = [
        ("returnToSelect", "作完图自动回到选择工具（true / false）"),
        ("deleteKeepsChildren", "删除父对象时，子对象尽量留在原处（true / false）"),
        ("showInspector", "显示右侧属性栏（true / false）"),
        ("toolbarAssistant", "顶栏显示 AI 助手按钮（true / false）"),
        ("toolbarExport", "顶栏显示导出按钮（true / false）"),
        ("toolbarHelp", "说明按钮单独放在顶栏上；关着时在“更多”里（true / false）"),
        ("toolbarInspector", "顶栏显示检查器按钮（true / false）"),
        ("toolbarMotion", "运动控制台按钮单独放在顶栏上；关着时在“更多”里（true / false）"),
        ("toolCards", "悬停或聚焦时显示工具提示卡片（true / false）"),
        ("toolNames", "左侧工具栏的图标下面写名字（true / false）"),
        ("toolbarFolded", "左侧工具栏折叠：每组只显示一个工具，双击或长按换成同组别的（true / false）"),
        ("toolbarSingle", "左侧工具栏只有一列：一格一组，鼠标停在上面展开同组的（true / false）"),
        ("visualFormula", "公式输入用可视化编辑（true），或纯 LaTeX 源码（false）"),
        ("showCoordinates", "状态栏显示鼠标坐标（true / false）"),
        ("showCommandInput", "状态栏显示输入构造脚本的输入栏（true / false）"),
        ("latexMacros", "标注用的 LaTeX 自定义宏，每行一个"),
        ("tikzPreamble", "TikZ 导言区附加内容"),
        ("rulerUnit", "二维标尺（关闭 / 数学单位 / mm / cm）"),
        ("mmPerUnit", "每个数学单位的毫米数（0.1…100）"),
        ("eeFollowZoom", "导出和拷贝到 EduEditer 时大小跟随画板缩放：100% 时每个数学单位是上面的毫米数，200% 时大一倍（true / false，默认关）"),
        ("fixedEEScale", "读取 EE 图形时按每个数学单位的毫米数换算；读 0.4.2 及以前导出的图时用 false（true / false，不影响导出）"),
        ("wsdLineWidth", "导出到 EduEditer 的图形线宽，毫米（0.1…1.5）"),
        ("eeLabelSize", "导出到 EduEditer 的标签字号，磅（6…24；9 磅时 EduEditer 认成它自带的“几何”样式）"),
        ("limitLowerView", "三维视角不转到水平面下方（true / false）"),
        ("lineWidthUnit", "线宽单位（pt / mm / px）"),
        ("creationStyles", "新建点线的默认样式。对象可含 point、line，例如 {\"point\":{\"hollow\":true,\"pointSize\":4},\"line\":{\"dash\":\"dashed\"}}；颜色用 r、g、b、a 均在 0 到 1 的对象。空对象恢复默认。"),
        ("labelPoints", "新建的点显示标签（true / false）"),
        ("labelLines", "新建的线显示标签（true / false）"),
        ("labelCircles", "新建的圆显示标签（true / false）"),
        ("labelFunctions", "新建的函数显示标签（true / false）"),
        ("labelAngles", "新建的角标记显示度数（true / false）"),
        ("checksUpdates", "每天检查一次有没有新版本（true / false）"),
        ("labelSize", "新建对象的标签字号（8…48）"),
        ("textWeight", "标签和公式的笔画粗细：regular（细）/ medium（标准）/ bold（粗）"),
        ("polygonColor", "新建多边形的颜色（#RRGGBB）"),
        ("polygonFill", "新建多边形的填充深浅（0…1）"),
        ("polygonWidth", "新建多边形的线宽，磅（0…20）"),
        ("polygonDash", "新建多边形的线型：solid / dashed / dotted"),
        ("polygonPattern", "新建多边形的填充样式：solid（纯色）/ 其余为斜线、交叉线等图案的名字"),
        ("polygonMarks", "新建多边形的等长标记（0…3）"),
        ("labelAuto", "新建对象的标签自动避让（true / false）"),
        ("functionLabelsFollowView", "函数图像的标注跟着画面移动、总留在画面里（true / false；默认固定在曲线上）"),
        ("rightAngleSymbol", "90° 的角标记自动画成直角符号（true / false）"),
        ("rotateKeepsOriginal", "旋转时保留原图形（true / false）"),
        ("rotateMarksAngle", "旋转后标出旋转角（true / false）"),
        ("extensionDash", "⌘ / Ctrl 拖端点延长线段时延长部分的线型（dashed 虚线 / solid 实线 / dotted 点线）"),
        ("solidKeepsShape", "新插入的立体图形保形，拖动只改大小（true / false）"),
        ("axesFinite", "新插入的坐标系有限延伸（true / false）"),
        ("stylePresets", "自己建的和改过的样式，整组覆盖：[{id, name, labelSize, looks:{line:{color:{r,g,b,a}, width, dash}, point:{dot, size}, polygon:{fill}, …}}]；没写的项用默认。种类有 " + StyleClass.allCases.map(\.rawValue).joined(separator: " ")),
        ("newLook", "新画板用的样式：color（彩色）/ print（试卷：黑线、不画点、不填充）/ handout（讲义：黑白灰）/ projector（投影：放大），或自己建的编号"),
        ("newBackground", "新画板的底色（#RRGGBB，白色导出时透明）"),
        ("exportBackground", "导出时带上底色（true / false）"),
        ("exportBlack", "导出和拷贝成黑白，适合黑白打印（true / false）；画板上仍是彩色"),
        ("pointDots", "新建的点画圆点（true / false）；false 时只留字母"),
        ("exportButtons", "导出和拷贝图片时包含操作按钮（true / false，默认关）"),
        ("appearance", "外观：system（跟随系统）/ light（浅色）/ dark（深色）；画布始终是白色"),
        ("copyFormat", "⌘C 拷贝成什么格式：png（Word、WPS 用）/ pdf / svg（Illustrator、Affinity 用）/ sde（SDE Graphics：EduEditer 图形，Windows 版有）"),
        ("inkMode", "手写批注模式：pen（钢笔）/ highlighter（荧光笔）/ eraser（橡皮擦）"),
        ("inkColor", "手写批注钢笔颜色（#RRGGBB）"),
        ("highlighterColor", "手写批注荧光笔颜色（#RRGGBB）"),
        ("inkWidth", "手写批注粗细：thin（细）/ medium（中）/ thick（粗）"),
        ("alignmentGrid", "正交辅助网格（仅编辑时显示），例如 {\"enabled\":true,\"visible\":true,\"spacing\":1}。格距范围 \(AlignmentGrid.spacingRange.lowerBound)…\(AlignmentGrid.spacingRange.upperBound)，吸附由 snapGrid 控制。"),
        ("snapGrid", "拖动、作图时吸附到网格（true / false）"),
        ("snapAxes", "吸附到坐标轴（true / false）"),
        ("snapAlign", "吸附到与其他点对齐的位置（true / false）"),
        ("snapAttach", "拖动点靠近线、圆时附着上去（true / false）"),
        ("snapStrength", "吸附范围的倍数（0.25…3）"),
        ("haptics", "触控板震动反馈（true / false）"),
        ("smartSnap", "智能吸附（true / false）"),
        ("smartRelations", "智能吸附建立真实的几何关系，否则只对齐位置（true / false）"),
        ("relationKey", "智能吸附：中点、平行、垂足的按键（control / option / command / shift）"),
        ("directionKey", "智能吸附：水平竖直、垂线、三角形的心的按键（control / option / command / shift）"),
        ("pauseKey", "暂停吸附的按键（control / option / command / shift）"),
    ]

    /// 在默认值上套用读到的内容：缺的、类型不对的、不认识的项都忽略（旧版本的设置、别人导出的文件都能读）
    init(merging raw: [String: Any]) {
        self.init()
        // 0.5.0 的默认是 10.5，存下来的 10.5 不算用户改过
        if let v = raw["wsdLabelSize"] as? Double, v != 10.5 { eeLabelSize = v }
        // 0.5.4 以前的默认字号 16、线宽 1.5：存下来的一样不算改过
        var raw = raw
        if raw["textWeight"] == nil {
            if raw["labelSize"] as? Double == 16 { raw["labelSize"] = nil }
            if raw["polygonWidth"] as? Double == 1.5 { raw["polygonWidth"] = nil }
        }
        // 0.5.4 以前没有工具名字：写上名字，那三个按钮收进“更多”；展开、折叠照旧，第一次打开时引导里会问
        if raw["toolNames"] == nil, raw["toolbarFolded"] is Bool {
            raw["toolNames"] = true
            for k in ["toolbarHelp", "toolbarMotion"] { raw[k] = nil }
        }
        for (k, v) in raw {
            guard var d = Self.dictionary(self), d[k] != nil else { continue }
            d[k] = v
            if JSONSerialization.isValidJSONObject(d), let data = try? JSONSerialization.data(withJSONObject: d),
               let s = try? JSONDecoder().decode(AppSettings.self, from: data) { self = s }
        }
        newBackground.a = 1
        inkColor.a = 1
        highlighterColor.a = 1
        let keys = Set([relationKey, directionKey, pauseKey])
        if keys.count < 3 || !keys.isSubset(of: SmartKey.choices) { (relationKey, directionKey, pauseKey) = SmartKey.defaults }
        mmPerUnit = min(100, max(0.1, mmPerUnit))
        labelSize = min(120, max(4, labelSize))
        polygonFill = min(1, max(0, polygonFill)); polygonWidth = min(20, max(0, polygonWidth)); polygonMarks = min(3, max(0, polygonMarks))
        if !creationStyles.isValid { creationStyles = CreationStyles() }
        normalizeStyles()
        alignmentGrid.normalize()
        newGrid.spec.normalize(); newFrame.spec.normalize()
        wsdLineWidth = min(1.5, max(0.1, wsdLineWidth))
        eeLabelSize = min(24, max(6, eeLabelSize))
        snapStrength = min(Self.strengthRange.upperBound, max(Self.strengthRange.lowerBound, snapStrength))
    }

    init() {}

    /// 换一个修饰键；别项正在用的话两项互换
    mutating func setSmartKey(_ kp: WritableKeyPath<AppSettings, SmartKey>, _ k: SmartKey) {
        let old = self[keyPath: kp]
        for other in [\AppSettings.relationKey, \.directionKey, \.pauseKey] where other != kp && self[keyPath: other] == k { self[keyPath: other] = old }
        self[keyPath: kp] = k
    }

    static func dictionary(_ s: AppSettings) -> [String: Any]? {
        (try? JSONEncoder().encode(s)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    nonisolated static let key = "appSettings"
    private let defaults: UserDefaults
    /// 设置窗口里的草稿不是真正在用的设置：不影响画图（见 SettingsSession）
    private let live: Bool

    private(set) var macros = LatexMacros("")
    var macroSummary: String {
        let count = "已识别 \(macros.definitions.count) 个宏"
        let lines = macros.unrecognizedLines.map(String.init).joined(separator: "、")
        return lines.isEmpty ? count : count + "，未识别第 \(lines) 行"
    }

    @Published var value: AppSettings {
        didSet {
            if value.latexMacros != oldValue.latexMacros {
                macros = LatexMacros(value.latexMacros)
                if live { LatexRenderer.macros = macros }
            }
            if live {
                SketchRenderer.functionLabelsFollowView = value.functionLabelsFollowView
                SketchRenderer.rightAngleSymbol = value.rightAngleSymbol
                LatexRenderer.stroke = value.textWeight.stroke
            }
            guard value != oldValue else { return }
            save()
        }
    }
    /// 没改过的设置平时不写；第一次打开时写下来
    func save() { defaults.set(try? JSONEncoder().encode(value), forKey: Self.key) }

    init(defaults: UserDefaults = .standard, live: Bool = true) {
        self.defaults = defaults
        self.live = live
        value = Self.stored(defaults)
        macros = LatexMacros(value.latexMacros)
        if live {
            LatexRenderer.macros = macros
            SketchRenderer.functionLabelsFollowView = value.functionLabelsFollowView
            SketchRenderer.rightAngleSymbol = value.rightAngleSymbol
            LatexRenderer.stroke = value.textWeight.stroke
        }
    }

    /// 别的进程改过之后重新读取
    func reload() {
        let v = Self.stored(defaults)
        if v != value { value = v }
    }

    /// 直接读保存的设置（新建文档时可能不在主线程）
    nonisolated static func stored(_ defaults: UserDefaults = .standard) -> AppSettings {
        var raw = defaults.data(forKey: key).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if raw != nil, raw?["toolbarFolded"] == nil { raw?["toolbarFolded"] = false }     // 更早的版本没有折叠
        var prefs = raw.map { AppSettings(merging: $0) } ?? AppSettings()
        return prefs
    }
}

/// 导入 / 导出的文件：设置、快捷键、工作区
@MainActor
enum PreferencesFile {
    static let magic = "GeoSketch 设置"

    static func encode(settings: SettingsStore, shortcuts: ShortcutStore, workspaces: WorkspaceStore) throws -> Data {
        let ws = try JSONSerialization.jsonObject(with: JSONEncoder().encode(workspaces.state))
        let dict: [String: Any] = [
            "type": magic, "version": 1,
            "settings": AppSettings.dictionary(settings.value) ?? [:],
            "shortcuts": shortcuts.overrides,
            "workspaces": ws,
        ]
        return try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
    }

    struct Invalid: LocalizedError {
        var errorDescription: String? { "这不是 GeoSketch 导出的设置文件" }
    }

    static func apply(_ data: Data, settings: SettingsStore, shortcuts: ShortcutStore, workspaces: WorkspaceStore) throws {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], d["type"] as? String == magic else { throw Invalid() }
        if let s = d["settings"] as? [String: Any] { settings.value = AppSettings(merging: s) }
        if let k = d["shortcuts"] as? [String: Any] { shortcuts.load(k.compactMapValues { $0 as? String }, save: true) }
        if let w = d["workspaces"], JSONSerialization.isValidJSONObject(w),
           let st = try? JSONDecoder().decode(WorkspaceState.self, from: JSONSerialization.data(withJSONObject: w)) {
            workspaces.change { $0 = st }
        }
    }
}
