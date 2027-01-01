import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

struct LabelEditRequest: Identifiable {
    enum Target { case object(UUID), newText(Vec2), axisText(UUID, AxisText) }
    let id = UUID()
    let target: Target
    var replacement: ImageReplacement?
}

/// 画布下方的曲线输入面板（新建或编辑曲线、数列）
struct CurveDraft: Equatable {
    var definition: Definition
    var label: String?
}

struct CurveInput: Identifiable, Equatable {
    let id = UUID()
    var editing: UUID?
    /// 打开时光标放进式子框（撤销后重新读一遍式子时不抢画布的焦点）
    var focuses = true
}

/// n 等分的对象
enum DivideTarget: Hashable {
    case points(UUID, UUID)
    case curve(UUID)
}

/// 新建时需要输入的数值
enum ValuePrompt: Hashable {
    case angle(side: UUID, vertex: UUID, preset: String? = nil)
    case length(start: UUID)
    case radius(center: UUID)
    case sides(a: UUID, b: UUID)
    /// 给已有的线段 AB 设长度（见 FixedValueEditing）
    case setLength(a: UUID, b: UUID)
    /// 给已有的 ∠AVC 设角度
    case setAngle(a: UUID, vertex: UUID, c: UUID)
}

enum ActiveSheet: Identifiable {
    case solid(at: Vec2)
    case slider(at: Vec2)
    case transformParam(rotate: Bool, sources: [UUID], center: UUID)
    /// 矩阵变换
    case matrix(sources: [UUID])
    case tikz
    /// 定长线段的长度 / 圆的半径 / 正多边形的边数
    case valuePrompt(ValuePrompt)
    case region(upper: UUID, lower: UUID?)
    case triangleCenters(a: UUID, b: UUID, c: UUID)
    case divide(DivideTarget)
    /// 新建迭代参数弹窗
    case iteration
    /// 反馈问题（网页版、Windows 版从设置里打开）
    case feedback
    /// 导出动画（MP4，Mac）
    case recordVideo
    /// 运行插件程序之前填参数；选好的文件一起带着
    case plugin(Plugin.Command, PluginInput.File?)
    /// 写自己的插件程序，nil 是新写一段
    case pluginCode(Plugin.Command?)
    var id: String {
        switch self {
        case .solid(let p): return "solid-\(p.x)-\(p.y)"
        case .slider(let p): return "slider-\(p.x)-\(p.y)"
        case .transformParam(let r, _, let c): return "tp-\(r)-\(c.uuidString)"
        case .matrix(let s): return "matrix-\(s.count)-\(s.first?.uuidString ?? "")"
        case .tikz: return "tikz"
        case .plugin(let c, _): return "plugin-" + c.id
        case .pluginCode(let c): return "pluginCode-" + (c?.id ?? "")
        case .valuePrompt(let v): return "prompt-\(v)"
        case .divide(let t): return "divide-\(t)"
        case .iteration: return "iteration"
        case .region(let u, let l): return "region-\(u)-\(l?.uuidString ?? "x")"
        case .triangleCenters(let a, let b, let c): return "tc-\(a)-\(b)-\(c)"
        case .feedback: return "feedback"
        case .recordVideo: return "recordVideo"
        }
    }
}

/// 状态栏信息单独放一个对象，鼠标移动时只刷新状态栏
final class StatusModel: ObservableObject {
    @Published var coordinate: Vec2?
    /// 一次性的提示，过几秒自动消失，回到当前工具的操作提示
    @Published var message: String? { didSet { expire() } }
    /// 智能吸附的提示，按住快捷键期间一直显示
    @Published var smartHint: String?

    static let lifetime = 3.5
    private var ticket = 0
    private func expire() {
        ticket += 1
        guard message != nil else { return }
        let mine = ticket
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lifetime) { [weak self] in
            guard let self, self.ticket == mine else { return }
            self.message = nil
        }
    }
}

/// 每个窗口一个：工具、选择、交互逻辑、撤销
@MainActor
final class EditorModel: ObservableObject {
    let document: SketchDocument
    var undoManager: UndoManager?
    /// 菜单“使用说明”：ContentView 收到后打开右侧说明页
    @Published var helpRequest = 0
    /// 菜单“帮助 → 入门”：打开说明页，展开入门
    @Published var introRequest = 0
    /// 帮助 → 新手引导
    @Published var guideRequest = 0
    /// 菜单“AI 助手”“检查器”
    @Published var assistantRequest = 0
    @Published var inspectorRequest = 0
    @Published var polygonInput: PolygonInput?
    @Published var revealProperties = 0

    @Published var tool: Tool = .select {
        didSet {
            guard oldValue != tool, oldValue != .function else { return }
            // “曲线”是输入面板的开关，不是工具：正在用的工具和作到一半的图都不变
            if tool == .function { tool = oldValue; if let inputArea { inputArea.startFunction() } else { toggleCurvePanel() }; return }
            cancelSession()
            rotating = nil
            freeTransform = nil
            status.message = nil
            smart = nil
            status.smartHint = nil
            // 先选中对象再选变换工具：直接把所选对象作为变换的对象
            if tool.isTransform {
                transformSources = Set(selectedObjects.filter(Sketch.isTransformable).map(\.id))
                if tool == .matrix { askMatrix() }
            }
            // 这几个工具在右侧属性栏里有自己的设置：取消对象选择，直接显示出来
            if tool.isCustom || [.ink, .polygon, .regularPolygon].contains(tool), !selection.isEmpty {
                selection = []
            }
            if tool == .freeTransform { beginFreeTransform() }
        }
    }
    /// 变换工具要作用的对象
    @Published var transformSources: Set<UUID> = []
    /// 正在播放动画的滑块 / 线上的点
    @Published var animating: Set<UUID> = []
    /// 用控制条“暂停”的动画：“继续”时接着播
    @Published var pausedAnimations: Set<UUID> = []
    /// 全部动画的速度倍数（控制条上调，×0.25 到 ×4，不存文件）
    @Published var animationRate: Double = 1
    /// 画布底部的运动控制台（顶栏按钮、显示菜单、⌥⌘M 打开 / 收起）
    @Published var showMotionConsole = false
    /// 题目栏（ProblemBoard.swift）
    @Published var problemOpen: Bool?
    #if os(macOS)
    /// 插入的 Word 文档里有题目：弹窗让用户选哪些题
    @Published var wordImport: WordImport?
    /// 开一张新画板（标签页）
    var openBoard: ((Sketch) -> Void)?
    #endif
    /// 正在走动画的一帧：这时画板的变化不刷新面板
    var inAnimationFrame = false
    var animationStates: [UUID: Animator.State] = [:]

    // MARK: 时间轴（运动控制台上的进度条）

    /// 时间轴的显示：只给控制台的进度条用，播放时最多每秒刷新 15 次，不打扰别的面板
    final class Timeline: ObservableObject {
        @Published var time = 0.0
        @Published var length = 0.0
    }
    let timeline = Timeline()
    /// 时间轴的开头：能动的对象当时的定义（第一次播放时记下，“设为开头”可以改）
    var timelineOrigin: [UUID: Definition]?
    /// 从开头算起经过的时间（按 ×1 的速度算，秒）
    var timelineTime = 0.0
    var timelinePublished = Date.distantPast
    var timelineLengthKey = ""
    /// 拖进度条时停住的动画
    var scrubHeld: Set<UUID> = []
    var scrubbing = false
    /// 开始播放前的画板：停下时记一步撤销“动画”，可以回到播放前
    var animationStart: Sketch?
    /// 画布用屏幕刷新驱动动画（Mac 的 CADisplayLink）时设置：开始 / 停止。没有时用定时器（网页版、测试）
    var animationClock: ((Bool) -> Void)?
    /// 打开了“追踪”的点
    @Published var traced: Set<UUID> = []
    var traces: [UUID: [Vec2]] = [:]
    var animationTimer: Timer?
    var lastTick = Date()
    /// 不用 @Published：拖框选时每移动一下都会变，只重画画布，面板等松手再刷新
    /// （属性栏跟着换内容一次要几十毫秒，会让选框一顿一顿的）
    var selection: Set<UUID> = [] {
        // 按着鼠标时先只重画画布，松手再刷新面板：按下、松开各重建一次，点起来就顿两下
        willSet { if case .marquee = drag { canvasChanged.send() } else if press != nil { canvasChanged.send(); refreshPanelsLater() } else { objectWillChange.send() } }
        didSet {
            if selection != oldValue && imageEdit != nil { finishPictureTool() }
            if let input = polygonInput, selection != [input.id] { polygonInput = nil }
            syncSelectionOrder()
            if selection != oldValue, freeTransform != nil { finishFreeTransform() }   // 在别处换了选中的对象，变换就此结束
        }
    }
    /// 所选对象的先后顺序（右键“移动 A 到 B”“合成系列按钮”按此顺序）
    private(set) var selectionOrder: [UUID] = []
    /// 当前被鼠标按下的操作按钮（绘制按下反馈用）
    @Published var pressedButton: UUID? = nil

    /// 按钮触发的自由点平滑移动（运行时状态，不存文件）
    struct ActiveMove {
        var buttonID: UUID
        var pointID: UUID
        var from: Vec2
        var to: Vec2
        var duration: Double
        var elapsed: Double = 0
        var returning: Bool
        var returnToOrigin: Bool
        /// 单独执行时记移动前快照；由系列按钮统一记撤销时为 nil
        var undoBase: Sketch?
    }

    /// 正在执行的系列按钮状态（运行时状态，不存文件）
    struct ActiveSeries {
        var rootButtonID: UUID
        var queue: [UUID]
        var waitingMoveButtons: Set<UUID> = []
        var waitingAnimTargets: Set<UUID> = []
        var undoBase: Sketch?
        var didUndoableChange = false
        var executedOrder: [UUID] = []
    }

    var activeMoves: [ActiveMove] = []
    /// 开启“再点一次回到原位”的移动按钮记录的原位置
    var moveOrigins: [UUID: Vec2] = [:]
    var activeSeries: [ActiveSeries] = []
    /// 最近一次系列按钮实际触发的子按钮顺序（按执行先后，供测试和调试查看）
    var lastSeriesExecuted: [UUID] = []
    /// 只影响画布，面板用不到：不用 @Published，免得鼠标每划过一个对象就重建一次面板
    var hover: UUID? { willSet { if newValue != hover { canvasChanged.send() } } }
    @Published var pictureSession: PictureSession?
    @Published var imageEdit: PictureTool?
    @Published var picturePen = RGBA(0.86, 0.15, 0.18)
    @Published var pictureMarker = RGBA(1, 0.81, 0.05)
    @Published var picturePenWidth = 4.0
    @Published var pictureMarkerWidth = 24.0
    var pictureFontScale = 1.0
    @Published var imageBrush = 18.0
    @Published var imagePaint: RGBA?
    var previousPictureTool: PictureTool?
    var pictureDrag: PictureDrag?
    var wordBoxes: [ImageBox] = []
    var imageSearchID: UUID?
    @Published var editRequest: LabelEditRequest?
    @Published var activeSheet: ActiveSheet?
    /// 输入区（Mac、网页）；iPad 没有，用下面的曲线面板
    var inputArea: InputArea?
    /// 曲线输入面板；打开时输入的内容实时画在画布上（curvePreview）
    @Published var curveInput: CurveInput? {
        didSet {
            guard curveInput?.id != oldValue?.id else { return }
            curveParked = false; curvePreview = nil; curveDraft = nil
            curveSaved = nil; curveApplied = nil; curveOriginal = nil; curveDraftSeen = false
        }
    }
    /// 曲线面板收成一行（只有用户自己收起，换工具不影响它）
    @Published var curveParked = false { didSet { if curveParked != oldValue { curveInput?.focuses = !curveParked } } }
    /// 面板里写完整了、可以加入画板的曲线
    @Published var curveDraft: CurveDraft? {
        didSet { if !curveDraftSeen, curveInput != nil { curveDraftSeen = true; curveSaved = curveDraft; curveApplied = curveDraft } }
    }
    private(set) var curveDraftSeen = false
    /// 打开面板时、或上次确定时的内容：和它不同就是改过了
    @Published var curveSaved: CurveDraft?
    /// 画板上这条曲线现在的内容（点画布时改动会先用上）
    var curveApplied: CurveDraft?
    /// 还没确定的改动先用到了画板上：这条曲线原来的样子，“放弃修改”时还原
    var curveOriginal: GeoObject?
    @Published var curvePreview: Definition?
    /// 正在把面板里的曲线写进画板
    var writingCurve = false
    /// 输入数列时自动调过画面：原来的画面和调成的画面（取消时还原）
    var viewBeforeCurve: (old: ViewState, framed: ViewState)?
    @Published var showHidden = false
    /// “显示哪些图形”里关掉的类别，和当时一起隐藏的对象
    @Published var layersOff: [FigureLayer: Set<UUID>] = [:]
    /// 是否显示手写批注（关掉时不画、也不能选中，导出跟随此开关）
    @Published var showInk = true
    /// 正在拖动书写的一笔（松手时化简并写入画板）
    struct ActiveInk {
        var points: [Vec2]
        var highlighter: Bool
        var style: Style
    }
    var activeInk: ActiveInk?
    /// 当前构造中已选的输入
    @Published var pending: [UUID] = []
    /// 对话框开着时点过的点（凑够三个就是 directedAngle）
    var sheetPickPoints: [UUID] = []
    /// 开着的定角弹窗（浮动面板，开着时点画布是在挑角标记 / 点）
    var floatingAnglePrompt: ValuePrompt? {
        if case .valuePrompt(let v)? = activeSheet, case .angle = v { return v }
        return nil
    }

    /// 迭代工具创建过程中的草稿状态
    struct IterationDraft: Equatable {
        enum Phase: Equatable {
            /// ① 依次点选原象点
            case pickingSources
            /// ② 依次点选每个原象点的象点
            case pickingTargets
            /// ③ 弹窗确认参数（可点“再加一组对应”回到 pickingTargets）
            case configuring
        }
        var phase: Phase = .pickingSources
        /// 有序的原象点（不重复）
        var sources: [UUID] = []
        /// 已配好的各组象点（每组长度与 sources 相同）
        var completedTargetGroups: [[UUID]] = []
        /// 正在配的这一组已选的象点
        var currentTargets: [UUID] = []
        /// 弹窗里保留的深度与只显示最后一层开关
        var depth: String = "3"
        var onlyLast: Bool = false

        var maps: [[IterationPair]] {
            completedTargetGroups.map { targets in
                zip(sources, targets).map { IterationPair(source: $0, target: $1) }
            }
        }
    }
    @Published var iterationDraft: IterationDraft?

    /// 偏好设置（测试时可以换成独立的一份）
    var settings = SettingsStore.shared
    var prefs: AppSettings { settings.value }

    let status = StatusModel()
    var viewSize = CGSize(width: 800, height: 600) {
        didSet {
            viewSizeKnown = true
            if fitWhenSized { fitWhenSized = false; zoomToFitIfOffscreen() }
        }
    }
    /// 画布报告过真实大小（之前的 800 × 600 只是占位）
    private var viewSizeKnown = false
    private var fitWhenSized = false
    var mouseScreen: CGPoint?
    var marquee: CGRect?

    var sessionStart: Sketch?
    var drag: DragState = .none
    private var cancellables = Set<AnyCancellable>()
    private var cachedRevision = -1
    private var cachedSolve = SolveResult(geometry: [:], variables: [:], space: [:])
    /// cachedSolve 对应的画板：下次求解时没变的轨迹直接沿用（见 PreviousSolve）
    private var cachedSketch: Sketch?
    private var previousSolve: PreviousSolve? { cachedSketch.map { PreviousSolve(sketch: $0, result: cachedSolve) } }
    var coalesceKey: String?
    var coalesceTime = Date.distantPast

    enum DragState {
        case none
        case objects(start: Vec2, base: Sketch, handles: Set<UUID>, onObject: Set<UUID>)
        case label(id: UUID, start: CGPoint, startOffset: Vec2, base: Sketch)
        /// toggle：按住 ⌘ 框选，框到的和原来选中的取反（和访达一样）
        case marquee(start: CGPoint, base: Set<UUID>, toggle: Bool)
        case pan(last: CGPoint)
        case slider(id: UUID, base: Sketch)
        /// 自由变换：from 是按下时的变换，base 是按下时的画板（撤销用）
        case freeTransform(handle: FreeTransform.Handle, start: Vec2, from: FreeTransform, base: Sketch)
        /// 拖圆周上的方块改半径（offset：圆周比鼠标远多少）
        case circleSize(id: UUID, center: Vec2, radius: Double, offset: Double, base: Sketch)
        /// 拖动图片的角：对角 anchor 不动，保持比例
        case imageCorner(id: UUID, anchor: Vec2, base: Sketch)
        /// 拖动立体图形的顶点、圆周来改形状（offset：它相对鼠标的偏移）
        case solidHandle(id: UUID, handle: SolidHandle, offset: Vec2, base: Sketch)
        /// 拖动有限坐标轴的端点
        case axisEnd(id: UUID, axis: Int, upper: Bool, base: Sketch)
        /// 拖动坐标轴上的字（O、x、y）
        case axisText(id: UUID, part: AxisText, start: CGPoint, startOffset: Vec2, base: Sketch)
        /// 拖动由别的对象决定的点：反过来调整上游“曲线上的点”（offset：点相对鼠标的偏移）
        case inverse(id: UUID, offset: Vec2, base: Sketch, handles: [UUID])
        /// 按住 ⌘（Windows 上 Ctrl）拖线段的端点：沿线段方向延长。
        /// [改动] 端点本身向外移（不新建点），线段就变长；origin / end 是拖动开始时另一点和被拖点的位置
        case extend(from: UUID, other: UUID, segment: UUID, origin: Vec2, end: Vec2, base: Sketch)
        /// 手写批注：拖动书写一笔
        case inkDraw
        /// 手写批注：橡皮擦拖动删除（一次拖动算一步撤销）
        case inkErase(last: CGPoint, base: Sketch, erased: Int)
        /// 按下操作按钮：轻点松手执行动作，拖动超过阈值挪位置
        case buttonPress(id: UUID, startScreen: CGPoint, startWorld: Vec2, base: Sketch, dragging: Bool)
    }

    // MARK: - 鼠标与吸附状态

    /// 最近操作过的画板（设置窗口里“反馈问题”附带当前图形用）
    nonisolated(unsafe) static weak var current: EditorModel?

    /// 播放时按下鼠标：动画先停住（拖动的起点就是现在的样子，不会和动画抢），松手后接着播
    var heldAnimations: Set<UUID> = []

    /// 这次按下的位置；多选单击时手抖几个像素不算拖动
    var press: (point: CGPoint, multi: Bool, moved: Bool)?
    var lastClick: CGPoint?
    var deselectOnUp: UUID?
    /// ⌘ 按在线段端点上、还没拖动：拖动方向顺着某条线段往外时变成延长
    var pendingExtend: (point: UUID, start: CGPoint, selection: Set<UUID>)?
    var selectOnlyOnUp: UUID?

    /// 拖动中准备附着的目标；松手时生效
    var attach: (id: UUID, target: AttachTarget)?

    /// 拖动时显示的对齐参考线
    var guides: (x: Double?, y: Double?) = (nil, nil)
    var lastSnapKey: String?

    /// 按住的修饰键（由画布随事件更新）
    var modifiers: NSEvent.ModifierFlags = [] {
        didSet { if modifiers != oldValue { refreshSmart() } }
    }
    /// 鼠标当前位置的智能吸附，用于预览
    var smart: SmartSnap.Result?

    static let smartTools: Set<Tool> = [.point, .segment, .line, .ray, .vector, .circle, .circleRadius, .circle3, .arc, .polygon,
                                        .regularPolygon, .fixedSegment, .ellipse, .hyperbola, .angleMark, .angleBisector, .angleWithSize, .harmonic]
    static let directionTools: Set<Tool> = [.segment, .line, .ray, .vector, .polygon]

    // MARK: - 构造与预览状态

    /// 这次单击完成了一个图形（设置“作完图回到选择工具”用）
    var finishedConstruction = false

    /// 作图过程中的一次单击，用于右键退回
    struct Step {
        var pending: [UUID]
        var sources: Set<UUID>
        var before: [GeoObject]
        var after: [GeoObject]
    }
    var steps: [Step] = []

    /// 鼠标下面那块要填的区域（预览）
    var fillPreview: [[Vec2]]?
    var fillCache: (revision: Int, view: ViewState, size: CGSize, arr: RegionArrangement)?
    var trimPreview: [Vec2]?

    /// 自定义工具作到一半时已经放进画板的部分：工具里的对象 → 画板上的对象
    var toolParts: [UUID: UUID] = [:]

    /// 拖动时每一下都变：只有开始、结束才刷新面板
    var rotating: DragRotation? { willSet { if (newValue == nil) == (rotating == nil) { canvasChanged.send() } else { objectWillChange.send() } } }
    /// 正在自由变换（拖动时每帧都变，所以不用 @Published，画布跟着画板重画）
    var freeTransform: FreeTransform?
    var shownDegrees = 0.0

    /// 输入过的内容（↑↓ 可以翻）
    @Published var inputHistory: [String] = []
    var displayCache: (revision: Int, definition: Definition, sketch: Sketch, geometry: [UUID: Geometry], preview: UUID)?

    static let reservedNames: Set<String> = ["x", "y", "t", "e", "pi", "theta"]
    static let animationAction = "动画"

    // MARK: - 画板更新与初始化

    /// 画布要重画：画板每次变化都发。面板（属性栏、工具栏……）跟着 objectWillChange 刷新，重建一次要几十毫秒，
    /// 所以平移缩放、拖动时不跟着每帧刷新：停下来或松手才刷新。拖动时也要跟着变的几个数自己跟着画布走（见 followsDrag）
    let canvasChanged = ObservableObjectPublisher()
    private var panelsDue: Date?
    /// 方向键微调：按住不放时一秒几十下，和拖动一样停下再刷新面板
    var holdingKey = false
    static let panelDelay = 0.12

    /// 画面停下 panelDelay 秒后刷新面板；一直在变就一直往后推
    func refreshPanelsLater() {
        let waiting = panelsDue != nil
        panelsDue = Date().addingTimeInterval(Self.panelDelay)
        if !waiting { waitForPanels(Self.panelDelay) }
    }
    private func waitForPanels(_ s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self, let due = self.panelsDue else { return }
            let left = due.timeIntervalSince(Date())
            if left > 0.001 { self.waitForPanels(left) } else { self.refreshPanels() }
        }
    }
    private func refreshPanels() { panelsDue = nil; objectWillChange.send() }

    private func documentWillChange() {
        canvasChanged.send()
        // 平移缩放：只有状态栏的百分比要马上跟着变
        if document.changingView { status.objectWillChange.send(); refreshPanelsLater(); return }
        // 动画走一帧时面板不跟着刷新（一直在播，重建面板会让动画周期性地顿一下），暂停、停止时再刷新；
        // 播放中改设置（速度、方向）照常刷新
        if inAnimationFrame { return }
        if isDragging || holdingKey { refreshPanelsLater() } else { objectWillChange.send() }
    }

    init(document: SketchDocument) {
        self.document = document
        document.objectWillChange
            .sink { [weak self] _ in self?.documentWillChange() }
            .store(in: &cancellables)
        // 旧文件里的坐标轴补上可用于作图的轴线（不计入撤销）
        var s = document.sketch
        if s.ensureAxisLines() { document.sketch = s }
    }

    /// 坐标轴直线是否可用（对应的轴显示中）
    func isUsableAxisLine(_ obj: GeoObject) -> Bool {
        guard case .axisLine(let a, let i) = obj.definition else { return true }
        guard let axes = sketch[a], !axes.hidden, case .axes(let spec) = axes.definition else { return false }
        return i == 0 ? spec.showXAxis : spec.showYAxis
    }

    // MARK: - 基本访问

    var sketch: Sketch { document.sketch }

    /// 导出、拷贝时画的那一份：开了“黑白”就换成纯黑。写进文件里、能拖回来改的还是原来的颜色
    var exportSketch: Sketch { prefs.exportBlack ? sketch.inBlack : sketch }

    var solved: SolveResult {
        if cachedRevision != document.content {
            cachedSolve = Solver.solve(document.sketch, reusing: previousSolve)
            cachedSketch = document.sketch
            cachedContext = EvalContext.of(document.sketch, result: cachedSolve)
            cachedRevision = document.content
        }
        return cachedSolve
    }

    var geometry: [UUID: Geometry] { solved.geometry }

    // MARK: 交点连续

    /// 交点、切线的记忆（GeoGebra 把它存在算法对象里，一直保留）。松手后不清掉：
    /// 在圆内松手、再从对面拖出来，仍按合并前的位置配对
    private var intersectionMemory: Continuity?
    /// 两次连续变化之间画板可能被别的操作改过：下次开始时先用现在的位置更新记忆
    private var memoryNeedsRefresh = true

    /// 连续变化时更新画板：交点跟着上一次的位置走，不会突然换成另一个交点（见 Solver.solve(_:following:)）。
    /// 选定的序号写回定义，存盘、撤销后还是同一个点
    func setSketchContinuously(_ new: Sketch) {
        guard new.objects.contains(where: { $0.definition.branchGroup != nil || $0.isLocus || $0.isIteration }) else {
            document.sketch = new
            return
        }
        var s = new
        if memoryNeedsRefresh || intersectionMemory == nil {
            intersectionMemory = refreshedMemory(intersectionMemory ?? Continuity())
            memoryNeedsRefresh = false
        }
        // 轨迹按草稿精度算（松手后在 endContinuousChange 里重算），和它无关的变化直接沿用上次的
        let (result, branches, memory) = Solver.solve(s, following: intersectionMemory!, reusing: previousSolve, draft: true)
        for (id, k) in branches {
            if let d = s[id]?.definition { s[id]?.definition = d.withBranch(k) }
        }
        intersectionMemory = memory
        document.sketch = s
        // 这一帧已经算好了（暂时没有交点的点是未定义，按序号重算会不一样），直接用
        cachedSolve = result
        cachedSketch = document.sketch
        cachedContext = EvalContext.of(s, result: result)
        cachedRevision = document.content
    }

    /// 正在拖动或播放动画：这时不推导精确值（每一帧函数都在变），松手后再算
    var changingContinuously: Bool {
        if case .none = drag { return !animating.isEmpty || !activeMoves.isEmpty }
        return true
    }

    /// 连续变化结束（松手、动画停止）。pressing：刚按下鼠标，面板等松手再刷新
    func endContinuousChange(pressing: Bool = false) {
        memoryNeedsRefresh = true
        cachedLayout = nil        // 拖动时标签沿用了上一帧的方向，停下后按正常规则重排
        if pressing { canvasChanged.send() } else if holdingKey { refreshPanelsLater() } else { refreshPanels() }   // 拖动时面板没有刷新
        // 拖动时轨迹 / 迭代可能是草稿：按正常精度补全一次（交点仍跟着这一帧的位置配对）
        guard !cachedSolve.draftLoci.isEmpty || !cachedSolve.draftIterations.isEmpty, cachedRevision == document.content else { return }
        let r = Solver.solve(sketch, following: intersectionMemory ?? Continuity(), reusing: previousSolve).result
        cachedSolve = r
        cachedSketch = sketch
        cachedContext = EvalContext.of(sketch, result: r)
        cachedLayout = nil
        objectWillChange.send()
    }

    /// 用画板现在的位置更新记忆。一组（同两条曲线的交点、过同一点的切线）里有点没有定义时，
    /// 说明正处在合并或消失的状态，这一组保留原来的记忆
    private func refreshedMemory(_ old: Continuity) -> Continuity {
        var m = old
        let ids = Set(sketch.objects.map(\.id))
        m.points = m.points.filter { ids.contains($0.key) }
        var groups: [String: [GeoObject]] = [:]
        for o in sketch.objects { if let key = o.definition.branchGroup?.key { groups[key, default: []].append(o) } }
        let objects = Dictionary(sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (key, members) in groups {
            let positions = members.map { geometry[$0.id]?.branchPosition }
            guard positions.allSatisfy({ $0 != nil }) else { continue }
            for (o, p) in zip(members, positions) { m.points[o.id] = p }
            // 和已知公共点分开着：记下这些交点都不是它。正好重合时分不清，保留原来的
            if case .intersection(let a, let b, _)? = members.first?.definition {
                let known = Solver.commonPoints(a, b, in: objects).compactMap { geometry[$0]?.asPoint }
                let apart = known.allSatisfy { k in positions.allSatisfy { $0!.distance(to: k) > 1e-6 * max(1, k.length) } }
                if known.isEmpty { m.avoidsKnown[key] = nil } else if apart {
                    if m.avoidsKnown[key] != true { m.others[key] = nil }   // 以前可能把已知点记在里面
                    m.avoidsKnown[key] = true
                }
                else if members.count > 1 { m.avoidsKnown[key] = false }
            }
        }
        return m
    }
    /// 立体图形中各点的三维坐标
    var space: [UUID: SpacePoint] { solved.space }

    private var cachedContext = EvalContext()
    /// 动态文本 / 度量求值上下文
    var evalContext: EvalContext {
        _ = geometry
        return cachedContext
    }

    private var cachedLayout: (revision: Int, size: CGSize, hidden: Bool, macros: String, value: [UUID: CGPoint])?
    private var labelDirections: [UUID: Vec2] = [:]
    /// 自动避让后的标签位置
    var labelLayout: [UUID: CGPoint] {
        if let c = cachedLayout, c.revision == document.revision, c.size == viewSize, c.hidden == showHidden, c.macros == prefs.latexMacros { return c.value }
        // 拖动、动画时标签尽量保持上一帧的方向（不碰到东西就不换边）；停下后按正常规则重排，和导出的一致
        var dirs: [UUID: Vec2] = [:]
        let v = SketchRenderer.autoLayout(sketch: sketch, geometry: geometry, viewport: viewport, context: evalContext, showHidden: showHidden,
                                          previous: changingContinuously ? labelDirections : nil, directions: &dirs)
        labelDirections = dirs
        cachedLayout = (document.revision, viewSize, showHidden, prefs.latexMacros, v)
        return v
    }

    var viewport: Viewport { Viewport(document.sketch.view, size: viewSize) }

    var selectedObjects: [GeoObject] { sketch.objects.filter { selection.contains($0.id) } }

    /// 按选中先后顺序排列的所选对象
    var orderedSelectedObjects: [GeoObject] {
        var out: [GeoObject] = []
        var seen = Set<UUID>()
        for id in selectionOrder where selection.contains(id) {
            if let o = sketch[id] { out.append(o); seen.insert(id) }
        }
        for o in sketch.objects where selection.contains(o.id) && !seen.contains(o.id) {
            out.append(o)
        }
        return out
    }

    /// 框选没有点选顺序，按重心极角排列。其余对象仍保持原次序。
    func orderMarqueePoints() {
        let g = geometry
        let points = selectionOrder.compactMap { id in g[id]?.asPoint.map { (id, $0) } }
        guard points.count >= 3 else { return }
        let center = points.reduce(Vec2.zero) { $0 + $1.1 } / Double(points.count)
        let sorted = points.sorted { l,r in
            let u = l.1 - center, v = r.1 - center
            let a = atan2(u.y, u.x), b = atan2(v.y, v.x)
            return a == b ? u.length < v.length : a < b
        }
        selectionOrder = sorted.map { $0.0 } + selectionOrder.filter { g[$0]?.asPoint == nil }
    }

    private func syncSelectionOrder() {
        selectionOrder.removeAll { !selection.contains($0) }
        let existing = Set(selectionOrder)
        for o in sketch.objects where selection.contains(o.id) && !existing.contains(o.id) {
            selectionOrder.append(o.id)
        }
    }

    var hint: String {
        if rotating != nil { return "在画布上按住拖动来旋转，松手确定；Esc 取消" }
        if tool == .freeTransform, freeTransform == nil { return tool.hint(step: 0) }
        if let ft = freeTransform {
            return "拖角缩放（⇧ 不等比，⌥ 以中心为准），拖边拉伸，" + (ft.canRotate ? "拖圆点旋转，" : "") + "拖框内移动；回车完成，Esc 还原"
        }
        if tool == .ink {
            switch prefs.inkMode {
            case .eraser:
                return showInk ? "按住拖动擦除手写批注（拖过整笔删除）" : "手写批注已隐藏，请在“显示”菜单中打开“显示手写批注”"
            case .highlighter:
                return "按住拖动用荧光笔标注；右侧属性栏可切换模式、颜色和粗细"
            case .pen:
                return "按住拖动手写批注；右侧属性栏可切换模式、颜色和粗细"
            }
        }
        if tool == .iterate {
            return iterationHint
        }
        // [改动 2026-12-20] 角度对话框开着时，底部提示别再回退成「单击角的顶点」；提示当前可以怎么填
        if case .valuePrompt(.angle)? = activeSheet {
            return "角度：可在框里直接输入角度/角名，或点画布上的角标记、依次点三个点（先一边、再顶点、再另一边）；填好按「确定」"
        }
        if tool == .select, !circleHandles().isEmpty { return "拖圆周上的方块改半径，拖圆本身是平移" }
        if tool == .select, let s = deformableSolid {
            if sketch[s]?.locked == true { return "这个立体图形已锁定" }
            if case .solid(let spec)? = sketch[s]?.definition {
                return spec.keepShape ? "拖顶点或小方块改大小（已保形，按住 ⇧ 可自由变形），拖棱平移" : "拖顶点或小方块改形状（按住 ⇧ 保形），拖棱平移"
            }
        }
        if tool.isCustom { return customToolHint }
        return tool.hint(step: pending.count, hasSources: !transformSources.isEmpty)
    }

    // MARK: - 撤销

    func registerUndo(from old: Sketch, action: String) {
        // 播放动画时做了别的修改：先把到这里为止的动画记成一步，再记这次修改
        if let start = animationStart, action != Self.animationAction {
            animationStart = nil
            if start.objects != old.objects {
                undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(start, action: Self.animationAction) } }
            }
            defer { if !animating.isEmpty { animationStart = document.sketch } }
            registerUndoNow(from: old, action: action)
            return
        }
        registerUndoNow(from: old, action: action)
    }

    private func registerUndoNow(from old: Sketch, action: String) {
        // 手动改了会动的对象的位置：时间轴从这里重新开始
        if timelineOrigin != nil, action != Self.animationAction,
           document.sketch.objects.contains(where: { o in canAnimate(o) && old[o.id].map { $0.definition != o.definition } ?? true }) {
            timelineOrigin = nil; timelineTime = 0; timeline.time = 0
            animationStates = animationStates.filter { animating.contains($0.key) }
        }
        coalesceKey = nil
        if freeTransform != nil, action != Self.freeTransformAction { finishFreeTransform() }
        applyCreationDefaults(since: old)
        guard old.objects != document.sketch.objects || old.background != document.sketch.background || old.problem != document.sketch.problem else { return }
        undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(old, action: action) } }
        undoManager?.setActionName(action)
    }

    /// 和开着的三维画板对一遍（Mac 由 SceneLinks 设，网页由 main.swift 设）
    var refreshFollowing: (() -> Void)?
    /// 双击放进来的三维场景：到三维画板里改
    var openSpaceFigure: ((UUID) -> Void)?
    /// 把一个场景打开成新的三维画板
    var openSpaceScene: ((SpaceScene) -> Void)?

    func restore(_ target: Sketch, action: String) {
        if imageEdit != nil { finishPictureTool() }
        defer { refreshFollowing?() }
        // 播放中撤销：先停下（不再记“动画”这一步）
        if !animating.isEmpty || animationStart != nil || !activeMoves.isEmpty || !activeSeries.isEmpty {
            animationStart = nil
            animating = []
            animationStates = [:]
            activeMoves = []
            activeSeries = []
            pressedButton = nil
            updateTimer()
        }
        moveOrigins = [:]
        let current = document.sketch
        var s = target
        s.view = current.view   // 撤销不改变视图
        document.sketch = s
        rereadCurve(since: current)
        selection = selection.filter { s.contains($0) }
        // 撤销作图中途新建的点时，保留仍然存在的已选输入，可以接着作图
        pending = pending.filter { s.contains($0) }
        sessionStart = nil
        coalesceKey = nil
        refreshFreeTransform()
        undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(current, action: action) } }
        undoManager?.setActionName(action)
    }

    /// 插入模板、输入脚本：对象的标签由它们自己决定，不套用“新建对象”的设置
    var keepsOwnLabels = false
    var pasting = false

    /// 新建的对象按设置显示标签、自动避让。只管还是默认样子的标签
    private func applyCreationDefaults(since old: Sketch) {
        guard document.sketch.objects.count > old.objects.count else { return }
        guard !keepsOwnLabels else {
            // 模板、脚本作的图也听“不画圆点”的；粘贴的照原样
            guard !pasting else { return }
            let before = Set(old.objects.map(\.id))
            defer { dressNew(since: before) }
            guard !prefs.pointDots else { return }
            for (i, o) in document.sketch.objects.enumerated() where o.kind == .point && o.style.showDot && !o.hidden && !before.contains(o.id) {
                document.sketch.objects[i].style.showDot = false
            }
            return
        }
        let before = Set(old.objects.map(\.id))
        var s = document.sketch
        var changed = false
        for i in s.objects.indices where !before.contains(s.objects[i].id) {
            var o = s.objects[i]
            o.style = prefs.creationStyles.applying(to: o)
            if o.kind == .point, !prefs.pointDots, !o.hidden { o.style.showDot = false }
            if o.style != s.objects[i].style { s.objects[i].style = o.style; changed = true }
            // 函数的标签在输入面板里已经定好了，只管位置
            let ownText = (o.kind == .function || o.kind == .sequence) && o.label == LabelSpec(text: o.label.text, visible: o.label.visible)
            let untouched = o.label == LabelSpec(visible: o.kind == .point)
                || o.kind == .angle && o.label == LabelSpec(visible: false, offset: .zero, fontSize: LabelSpec.angleSize)
            guard ownText || untouched else { continue }
            switch o.kind {
            case .point: o.label.visible = prefs.labelPoints
            case .line: if case .axisLine = o.definition { continue } else { o.label.visible = prefs.labelLines }
            case .circle: o.label.visible = prefs.labelCircles
            case .angle:
                if prefs.labelAngles, let t = angleValueLabel(o.id) { o.label.text = t; o.label.visible = true }
            case .function, .sequence, .conic, .arc, .locus, .polygon: break
            case .text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration: continue
            }
            o.label.auto = prefs.labelAuto
            if o.kind != .angle { o.label.fontSize = prefs.labelSize }
            if o != s.objects[i] { s.objects[i] = o; changed = true }
        }
        if changed { document.sketch = s }
        dressNew(since: before)
    }

    /// 画板选了样式：新画的按它来
    private func dressNew(since before: Set<UUID>) {
        guard document.sketch.look != nil else { return }
        document.sketch.dress(Set(document.sketch.objects.map(\.id)).subtracting(before), base: prefs.baseStyle)
    }

    /// 粘贴：标签保持原样
    func performKeepingLabels(_ action: String, _ body: (inout Sketch) -> Void) {
        keepsOwnLabels = true
        defer { keepsOwnLabels = false }
        perform(action, body)
    }
    /// 连续粘贴同一份内容的次数，用来错开位置
    var pasteCount = 0

    func insertImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image] + [UTType(filenameExtension: "docx")].compactMap { $0 }
        #if os(macOS)
        panel.allowedContentTypes += [UTType(filenameExtension: "wsd")].compactMap { $0 }
        panel.message = "选择图片；也可以选 Word 文档，把里面的图放进来；或者选 EduEditer 文档（.wsd），里面的图形会变成可以编辑的对象"
        #else
        panel.message = "选择图片；也可以选 Word 文档，取回里面用 GeoSketch 画的图"
        #endif
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Clipboard.importFile(url, into: self)
    }

    /// 改完后有图形的式子绕成了一圈（圆的半径用了 B 的坐标，B 又在这个圆上）：说明原因，这次不改
    private func loops(_ s: Sketch, since old: Sketch) -> Bool {
        for o in s.objects where old[o.id]?.definition != o.definition {
            guard let n = s.nameCycle(o.id, o.definition) else { continue }
            status.message = "没有改：\(o.name) 的式子用到 \(n)，而 \(n) 又是由 \(o.name) 作出来的"
            return true
        }
        return false
    }

    /// 一次可撤销的修改
    func perform(_ action: String, _ body: (inout Sketch) -> Void) {
        let old = document.sketch
        var s = old
        body(&s)
        guard s != old, !loops(s, since: old) else { return }
        document.sketch = s
        rereadCurve(since: old)
        registerUndo(from: old, action: action)
    }

    /// 同一组的几次修改合成一步撤销（中间用户自己改过或撤销过就另起一步）
    func perform(_ action: String, group: String, _ body: (inout Sketch) -> Void) {
        let old = document.sketch
        var s = old
        body(&s)
        guard s != old, !loops(s, since: old) else { return }
        document.sketch = s
        rereadCurve(since: old)
        pending = pending.filter { s.contains($0) }
        if coalesceKey == group { applyCreationDefaults(since: old) } else { registerUndo(from: old, action: action) }
        coalesceKey = group
    }

    /// 修改若干对象的属性；coalesce 为 true 时，连续拖动滑块只记一步撤销
    func edit(_ ids: Set<UUID>, action: String, coalesce: Bool = false, _ body: (inout GeoObject) -> Void) {
        let old = document.sketch
        var s = old
        for id in ids {
            if var o = s[id] { body(&o); s[id] = o }
        }
        guard s != old, !loops(s, since: old) else { return }
        document.sketch = s
        rereadCurve(since: old)
        let key = action + ids.map(\.uuidString).sorted().joined()
        if coalesce, key == coalesceKey, Date().timeIntervalSince(coalesceTime) < 1.5 {
            coalesceTime = Date()
            return
        }
        registerUndo(from: old, action: action)
        if coalesce { coalesceKey = key; coalesceTime = Date() }
    }

    /// 改名；返回 false 表示没有改
    func rename(_ id: UUID, to raw: String) -> Bool {
        let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let o = sketch[id], !n.isEmpty, n != o.name else { return false }
        if o.kind == .slider, sketch.objects.first(where: { $0.name == n })?.kind != .slider, let why = sliderNameProblem(n, excluding: id) {
            status.message = why
            return false
        }
        // 名字被别人用着：对方如果是滑块，它的新名字必须还能当变量，所以只和滑块互换
        if o.kind != .slider, sketch.objects.contains(where: { $0.name == n && $0.kind == .slider }) {
            status.message = "“\(n)”是滑块的名字，不能用"
            return false
        }
        var pushed: UUID?
        perform("重命名") { pushed = $0.rename(id, to: n) }
        if let p = pushed, let other = sketch[p] { status.message = "已改名为 \(n)；原来的 \(n) 改叫 \(other.name)" }
        return true
    }

    /// 让画布拿到键盘焦点（由画布设置）
    var focusCanvas: () -> Void = {}
    /// 停下滚轮缩放还没走完的惯性（回到标准视图、显示全部之前）
    var stopZooming: () -> Void = {}

    // MARK: - 视图

    func pan(byScreen d: CGSize) {
        var v = document.sketch.view
        v.center = v.center - Vec2(d.width, d.height) / v.scale
        document.setView(v)
    }

    func zoom(by factor: Double, around p: CGPoint? = nil) {
        let vp = viewport
        let anchor = p ?? CGPoint(x: vp.size.width / 2, y: vp.size.height / 2)
        let w = vp.toWorld(anchor)
        var v = document.sketch.view
        v.scale = min(5000, max(2, v.scale * factor))
        v.center = w - Vec2(anchor.x - vp.size.width / 2, anchor.y - vp.size.height / 2) / v.scale
        document.setView(v)
    }

    // MARK: 缩放档位

    /// 放大、缩小按钮和快捷键（网页版还有滚轮）的下一档：每档 10%，200% 以上每档 50%，1000% 以上每档 500%。
    /// 二维、三维画板共用；不整齐的比例先跳到相邻的整档，所以总能回到 100%
    nonisolated static func nextZoom(_ cur: Double, up: Bool) -> Double {
        // 正好在分界上：放大用上面的间隔，缩小用下面的
        let probe = up ? cur * 1.0001 : cur / 1.0001
        let step: Double = probe > 1000 ? 500 : probe > 200 ? 50 : 10
        let next = up ? (probe / step).rounded(.up) * step : (probe / step).rounded(.down) * step
        return min(10000, max(5, next))
    }
    /// 状态栏划条的范围（对数刻度，100% 在正中）
    static let zoomSliderRange: ClosedRange<Double> = 10...1000

    /// 当前比例（100 = 每单位 50 像素）
    var zoomPercent: Double { sketch.view.scale * 2 }

    func zoom(toPercent p: Double, around anchor: CGPoint? = nil) {
        guard p > 0, zoomPercent > 0 else { return }
        zoom(by: p / zoomPercent, around: anchor)
    }

    /// 放大 / 缩小到下一档：137% 放大到 140%，缩小到 130%
    func zoomStep(_ up: Bool, around anchor: CGPoint? = nil) {
        let cur = zoomPercent, next = Self.nextZoom(cur, up: up)
        // 划条、捏合能缩到比最小一档还小：这时再缩小就不动
        if up ? next > cur : next < cur { zoom(toPercent: next, around: anchor) }
    }

    /// 图形有一部分在画面外时，缩放到全部看得见（打开 GeoGebra 文件时用：窗口大小和原来不一样）
    func zoomToFitIfOffscreen() {
        // 窗口刚打开时画布还没报告真实大小：等报告了再看
        guard viewSizeKnown else { fitWhenSized = true; return }
        // 坐标轴铺满整个画面，算范围时不算它（否则总以为都在画面里）
        var s = sketch
        s.objects.removeAll {
            if case .axisLine = $0.definition { return true }
            return $0.kind == .axes
        }
        guard viewSize.width > 10, viewSize.height > 10,
              let b = SketchRenderer(sketch: s, geometry: geometry, viewport: viewport).contentBounds(),
              !viewport.bounds.contains(b) else { return }
        zoomToFit()
    }

    /// 标准视图（⌥⌘0）：100%，有坐标系时原点在正中，没有时图形在正中；放不下就缩小到放得下
    func standardView() {
        stopZooming()
        let axes = hasVisibleAxes
        var v = ViewState()
        if let fit = SketchRenderer.fittingView(for: sketch, geometry: geometry, size: viewSize, padding: 60, including: axes ? [.zero] : [], showInk: showInk) {
            v.scale = min(v.scale, fit.scale)
            let b = SketchRenderer.worldBounds(for: sketch, geometry: geometry, showInk: showInk)
            let half = Vec2(viewSize.width, viewSize.height) / (2 * v.scale)
            let centered = b.map { max(abs($0.lo.x), abs($0.hi.x)) <= half.x && max(abs($0.lo.y), abs($0.hi.y)) <= half.y } ?? true
            if !(axes && centered) { v.center = fit.center }
        }
        document.setView(v)
    }

    /// 适应画面（⌘0，和 Photoshop 一样）：全部图形正好放满，会放大也会缩小
    func zoomToFit() {
        stopZooming()
        document.setView(FigureChecks.viewAll(self) ?? ViewState())
    }
}

/// 滑块参数（供检查器绑定）
struct SliderFields {
    var value, min, max, step, x, y: Double
    init?(_ def: Definition?) {
        guard case .slider(let v, let lo, let hi, let st, let x, let y)? = def else { return nil }
        value = v; min = lo; max = hi; step = st; self.x = x; self.y = y
    }
}
