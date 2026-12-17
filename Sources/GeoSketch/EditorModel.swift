import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

struct LabelEditRequest: Identifiable {
    enum Target { case object(UUID), newText(Vec2) }
    let id = UUID()
    let target: Target
}

/// 其他弹出面板：函数输入、立体图形选择、滑块、变换参数
/// 画布下方的曲线输入面板（新建或编辑函数 / 参数方程 / 圆锥曲线方程）
struct CurveInput: Identifiable, Equatable {
    let id = UUID()
    var editing: UUID?
}

/// n 等分的对象
enum DivideTarget: Hashable {
    case points(UUID, UUID)
    case curve(UUID)
}

/// 新建时需要输入的数值
enum ValuePrompt: Hashable {
    case angle(side: UUID, vertex: UUID)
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
    var id: String {
        switch self {
        case .solid(let p): return "solid-\(p.x)-\(p.y)"
        case .slider(let p): return "slider-\(p.x)-\(p.y)"
        case .transformParam(let r, _, let c): return "tp-\(r)-\(c.uuidString)"
        case .tikz: return "tikz"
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
    /// 菜单“AI 助手”“检查器”
    @Published var assistantRequest = 0
    @Published var inspectorRequest = 0

    @Published var tool: Tool = .select {
        didSet {
            guard oldValue != tool else { return }
            cancelSession()
            rotating = nil
            status.message = nil
            smart = nil
            status.smartHint = nil
            // 选中“函数”工具直接打开输入面板；换成别的工具时关掉还没确定的新建面板
            if tool == .function, curveInput == nil {
                curveInput = CurveInput(editing: nil)
            } else if oldValue == .function, curveInput?.editing == nil {
                closeCurveInput()
            }
            // 先选中对象再选变换工具：直接把所选对象作为变换的对象
            if tool.isTransform {
                transformSources = Set(selectedObjects.filter(Sketch.isTransformable).map(\.id))
            }
            // 切到手写批注工具时取消对象选择，让右侧属性栏直接显示笔的设置
            if tool == .ink && !selection.isEmpty {
                selection = []
            }
        }
    }
    /// 变换工具要作用的对象
    @Published private(set) var transformSources: Set<UUID> = []
    /// 正在播放动画的滑块 / 线上的点
    @Published private(set) var animating: Set<UUID> = []
    /// 用控制条“暂停”的动画：“继续”时接着播
    @Published private(set) var pausedAnimations: Set<UUID> = []
    /// 全部动画的速度倍数（控制条上调，×0.25 到 ×4，不存文件）
    @Published var animationRate: Double = 1
    /// 画布底部的运动控制台（顶栏按钮、显示菜单、⌥⌘M 打开 / 收起）
    @Published var showMotionConsole = false
    /// 正在走动画的一帧：这时画板的变化不刷新面板
    private var inAnimationFrame = false
    private var animationStates: [UUID: Animator.State] = [:]

    // MARK: 时间轴（运动控制台上的进度条）

    /// 时间轴的显示：只给控制台的进度条用，播放时最多每秒刷新 15 次，不打扰别的面板
    final class Timeline: ObservableObject {
        @Published var time = 0.0
        @Published var length = 0.0
    }
    let timeline = Timeline()
    /// 时间轴的开头：能动的对象当时的定义（第一次播放时记下，“设为开头”可以改）
    private(set) var timelineOrigin: [UUID: Definition]?
    /// 从开头算起经过的时间（按 ×1 的速度算，秒）
    private(set) var timelineTime = 0.0
    private var timelinePublished = Date.distantPast
    private var timelineLengthKey = ""
    /// 拖进度条时停住的动画
    private var scrubHeld: Set<UUID> = []
    private var scrubbing = false
    /// 开始播放前的画板：停下时记一步撤销“动画”，可以回到播放前
    private var animationStart: Sketch?
    /// 画布用屏幕刷新驱动动画（Mac 的 CADisplayLink）时设置：开始 / 停止。没有时用定时器（网页版、测试）
    var animationClock: ((Bool) -> Void)?
    /// 打开了“追踪”的点
    @Published private(set) var traced: Set<UUID> = []
    private(set) var traces: [UUID: [Vec2]] = [:]
    private var animationTimer: Timer?
    private var lastTick = Date()
    @Published var selection: Set<UUID> = [] {
        didSet { syncSelectionOrder() }
    }
    /// 所选对象的先后顺序（右键“移动 A 到 B”“合成系列按钮”按此顺序）
    private(set) var selectionOrder: [UUID] = []
    /// 当前被鼠标按下的操作按钮（绘制按下反馈用）
    @Published private(set) var pressedButton: UUID? = nil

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

    private(set) var activeMoves: [ActiveMove] = []
    /// 开启“再点一次回到原位”的移动按钮记录的原位置
    private(set) var moveOrigins: [UUID: Vec2] = [:]
    private(set) var activeSeries: [ActiveSeries] = []
    /// 最近一次系列按钮实际触发的子按钮顺序（按执行先后，供测试和调试查看）
    private(set) var lastSeriesExecuted: [UUID] = []
    @Published var hover: UUID?
    @Published var editRequest: LabelEditRequest?
    @Published var activeSheet: ActiveSheet?
    /// 曲线输入面板；打开时输入的内容实时画在画布上（curvePreview）
    @Published var curveInput: CurveInput?
    @Published var curvePreview: Definition?
    @Published var showHidden = false
    /// 是否显示手写批注（关掉时不画、也不能选中，导出跟随此开关）
    @Published var showInk = true
    /// 正在拖动书写的一笔（松手时化简并写入画板）
    struct ActiveInk {
        var points: [Vec2]
        var highlighter: Bool
        var style: Style
    }
    private(set) var activeInk: ActiveInk?
    /// 当前构造中已选的输入
    @Published private(set) var pending: [UUID] = []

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
    private var prefs: AppSettings { settings.value }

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
    private(set) var mouseScreen: CGPoint?
    private(set) var marquee: CGRect?

    private var sessionStart: Sketch?
    private var drag: DragState = .none
    private var cancellables = Set<AnyCancellable>()
    private var cachedRevision = -1
    private var cachedSolve = SolveResult(geometry: [:], variables: [:], space: [:])
    /// cachedSolve 对应的画板：下次求解时没变的轨迹直接沿用（见 PreviousSolve）
    private var cachedSketch: Sketch?
    private var previousSolve: PreviousSolve? { cachedSketch.map { PreviousSolve(sketch: $0, result: cachedSolve) } }
    private var coalesceKey: String?
    private var coalesceTime = Date.distantPast

    private enum DragState {
        case none
        case objects(start: Vec2, base: Sketch, handles: Set<UUID>, onObject: Set<UUID>)
        case label(id: UUID, start: CGPoint, startOffset: Vec2, base: Sketch)
        /// toggle：按住 ⌘ 框选，框到的和原来选中的取反（和访达一样）
        case marquee(start: CGPoint, base: Set<UUID>, toggle: Bool)
        case pan(last: CGPoint)
        case slider(id: UUID, base: Sketch)
        /// 拖动图片的角：对角 anchor 不动，保持比例
        case imageCorner(id: UUID, anchor: Vec2, base: Sketch)
        /// 拖动立体图形的顶点、圆周来改形状（offset：它相对鼠标的偏移）
        case solidHandle(id: UUID, handle: SolidHandle, offset: Vec2, base: Sketch)
        /// 拖动有限坐标轴的端点
        case axisEnd(id: UUID, axis: Int, upper: Bool, base: Sketch)
        /// 拖动由别的对象决定的点：反过来调整上游“曲线上的点”（offset：点相对鼠标的偏移）
        case inverse(id: UUID, offset: Vec2, base: Sketch, handles: [UUID])
        /// 按住 ⌘（Windows 上 Ctrl）拖选中线段的端点：延长线段。from 是被拖的端点，other 是另一端；
        /// made：已经作出的射线（隐藏）、延长线上的点、延长部分（虚线）
        case extend(from: UUID, other: UUID, style: Style, base: Sketch, made: Extension?)
        /// 手写批注：拖动书写一笔
        case inkDraw
        /// 手写批注：橡皮擦拖动删除（一次拖动算一步撤销）
        case inkErase(last: CGPoint, base: Sketch, erased: Int)
        /// 按下操作按钮：轻点松手执行动作，拖动超过阈值挪位置
        case buttonPress(id: UUID, startScreen: CGPoint, startWorld: Vec2, base: Sketch, dragging: Bool)
    }
    struct Extension: Equatable { var ray: UUID; var point: UUID; var segment: UUID }

    /// 画布要重画：画板每次变化都发。面板（属性栏、工具栏……）跟着 objectWillChange 刷新，
    /// 拖动、动画时最多每 1/15 秒一次：每帧都重建整个界面会让拖动发卡（松手时会再刷新一次）
    let canvasChanged = ObservableObjectPublisher()
    private var lastPanelRefresh = Date.distantPast

    private func documentWillChange() {
        canvasChanged.send()
        // 动画走一帧时面板不跟着刷新（一直在播，重建面板会让动画周期性地顿一下），暂停、停止时再刷新；
        // 播放中改设置（速度、方向）照常刷新
        if inAnimationFrame { return }
        let now = Date()
        if case .none = drag {} else if now.timeIntervalSince(lastPanelRefresh) < 1.0 / 15 { return }   // 拖动时限速
        lastPanelRefresh = now
        objectWillChange.send()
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

    var solved: SolveResult {
        if cachedRevision != document.revision {
            cachedSolve = Solver.solve(document.sketch, reusing: previousSolve)
            cachedSketch = document.sketch
            cachedContext = EvalContext.of(document.sketch, result: cachedSolve)
            cachedRevision = document.revision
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
        cachedSketch = s
        cachedContext = EvalContext.of(s, result: result)
        cachedRevision = document.revision
    }

    /// 正在拖动或播放动画：这时不调 Giac（每一帧函数都在变），松手后再算精确值
    var changingContinuously: Bool {
        if case .none = drag { return !animating.isEmpty || !activeMoves.isEmpty }
        return true
    }

    /// 连续变化结束（松手、动画停止）
    func endContinuousChange() {
        memoryNeedsRefresh = true
        cachedLayout = nil        // 拖动时标签沿用了上一帧的方向，停下后按正常规则重排
        objectWillChange.send()   // 拖动时面板可能少刷新了最后几帧
        // 拖动时轨迹 / 迭代可能是草稿：按正常精度补全一次（交点仍跟着这一帧的位置配对）
        guard !cachedSolve.draftLoci.isEmpty || !cachedSolve.draftIterations.isEmpty, cachedRevision == document.revision else { return }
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
        for (_, members) in groups {
            let positions = members.map { geometry[$0.id]?.branchPosition }
            guard positions.allSatisfy({ $0 != nil }) else { continue }
            for (o, p) in zip(members, positions) { m.points[o.id] = p }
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

    private var cachedLayout: (revision: Int, size: CGSize, hidden: Bool, value: [UUID: CGPoint])?
    private var labelDirections: [UUID: Vec2] = [:]
    /// 自动避让后的标签位置
    var labelLayout: [UUID: CGPoint] {
        if let c = cachedLayout, c.revision == document.revision, c.size == viewSize, c.hidden == showHidden { return c.value }
        // 拖动、动画时标签尽量保持上一帧的方向（不碰到东西就不换边）；停下后按正常规则重排，和导出的一致
        var dirs: [UUID: Vec2] = [:]
        let v = SketchRenderer.autoLayout(sketch: sketch, geometry: geometry, viewport: viewport, context: evalContext, showHidden: showHidden,
                                          previous: changingContinuously ? labelDirections : nil, directions: &dirs)
        labelDirections = dirs
        cachedLayout = (document.revision, viewSize, showHidden, v)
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

    private func syncSelectionOrder() {
        selectionOrder.removeAll { !selection.contains($0) }
        let existing = Set(selectionOrder)
        for o in sketch.objects where selection.contains(o.id) && !existing.contains(o.id) {
            selectionOrder.append(o.id)
        }
    }

    var hint: String {
        if rotating != nil { return "在画布上按住拖动来旋转，松手确定；Esc 取消" }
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
        if tool == .select, let s = deformableSolid {
            if sketch[s]?.locked == true { return "这个立体图形已锁定" }
            if case .solid(let spec)? = sketch[s]?.definition {
                return spec.keepShape ? "拖顶点或小方块改大小（已保形，按住 ⇧ 可自由变形），拖棱平移" : "拖顶点或小方块改形状（按住 ⇧ 保形），拖棱平移"
            }
        }
        return tool.hint(step: pending.count, hasSources: !transformSources.isEmpty)
    }

    // MARK: - 撤销

    private func registerUndo(from old: Sketch, action: String) {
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
        applyCreationDefaults(since: old)
        guard old.objects != document.sketch.objects || old.background != document.sketch.background else { return }
        undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(old, action: action) } }
        undoManager?.setActionName(action)
    }

    private func restore(_ target: Sketch, action: String) {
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
        selection = selection.filter { s.contains($0) }
        // 撤销作图中途新建的点时，保留仍然存在的已选输入，可以接着作图
        pending = pending.filter { s.contains($0) }
        sessionStart = nil
        coalesceKey = nil
        undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(current, action: action) } }
        undoManager?.setActionName(action)
    }

    /// 插入模板、输入脚本：对象的标签由它们自己决定，不套用“新建对象”的设置
    private var keepsOwnLabels = false

    /// 新建的对象按设置显示标签、自动避让。只管还是默认样子的标签
    private func applyCreationDefaults(since old: Sketch) {
        guard !keepsOwnLabels, document.sketch.objects.count > old.objects.count else { return }
        let before = Set(old.objects.map(\.id))
        var s = document.sketch
        var changed = false
        for i in s.objects.indices where !before.contains(s.objects[i].id) {
            var o = s.objects[i]
            // 函数的标签在输入面板里已经定好了，只管位置
            let ownText = o.kind == .function && o.label == LabelSpec(text: o.label.text, visible: o.label.visible)
            let untouched = o.label == LabelSpec(visible: o.kind == .point)
                || o.kind == .angle && o.label == LabelSpec(visible: false, offset: .zero, fontSize: 14)
            guard ownText || untouched else { continue }
            switch o.kind {
            case .point: o.label.visible = prefs.labelPoints
            case .line: if case .axisLine = o.definition { continue } else { o.label.visible = prefs.labelLines }
            case .circle: o.label.visible = prefs.labelCircles
            case .angle:
                if prefs.labelAngles, let t = angleValueLabel(o.id) { o.label.text = t; o.label.visible = true }
            case .function, .conic, .arc, .locus, .polygon: break
            case .text, .axes, .solid, .slider, .image, .ink, .button, .iteration: continue
            }
            o.label.auto = prefs.labelAuto
            if o != s.objects[i] { s.objects[i] = o; changed = true }
        }
        if changed { document.sketch = s }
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
        panel.message = "选择图片；也可以选 Word 文档，取回里面用 GeoSketch 画的图"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Clipboard.importFile(url, into: self)
    }

    /// 一次可撤销的修改
    func perform(_ action: String, _ body: (inout Sketch) -> Void) {
        let old = document.sketch
        var s = old
        body(&s)
        guard s != old else { return }
        document.sketch = s
        registerUndo(from: old, action: action)
    }

    /// 同一组的几次修改合成一步撤销（中间用户自己改过或撤销过就另起一步）
    func perform(_ action: String, group: String, _ body: (inout Sketch) -> Void) {
        let old = document.sketch
        var s = old
        body(&s)
        guard s != old else { return }
        document.sketch = s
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
        guard s != old else { return }
        document.sketch = s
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

    // MARK: - 视图

    func pan(byScreen d: CGSize) {
        var v = document.sketch.view
        v.center = v.center - Vec2(d.width, d.height) / v.scale
        document.sketch.view = v
    }

    func zoom(by factor: Double, around p: CGPoint? = nil) {
        let vp = viewport
        let anchor = p ?? CGPoint(x: vp.size.width / 2, y: vp.size.height / 2)
        let w = vp.toWorld(anchor)
        var v = document.sketch.view
        v.scale = min(5000, max(2, v.scale * factor))
        v.center = w - Vec2(anchor.x - vp.size.width / 2, anchor.y - vp.size.height / 2) / v.scale
        document.sketch.view = v
    }

    // MARK: 缩放档位

    /// 放大、缩小按钮和快捷键依次经过的百分比（和 Word、预览一样）；触控板、滚轮、划条是连续的
    static let zoomLevels: [Double] = [5, 10, 25, 33, 50, 67, 75, 90, 100, 110, 125, 150, 175, 200, 250, 300, 400, 500,
                                       750, 1000, 1500, 2000, 3000, 5000, 7500, 10000]
    /// 状态栏划条的范围（对数刻度，100% 在正中）
    static let zoomSliderRange: ClosedRange<Double> = 10...1000

    /// 当前比例（100 = 每单位 50 像素）
    var zoomPercent: Double { sketch.view.scale * 2 }

    func zoom(toPercent p: Double, around anchor: CGPoint? = nil) {
        guard p > 0, zoomPercent > 0 else { return }
        zoom(by: p / zoomPercent, around: anchor)
    }

    /// 放大 / 缩小到下一档：137% 放大到 150%，缩小到 125%
    func zoomStep(_ up: Bool) {
        let cur = zoomPercent
        let next = up ? Self.zoomLevels.first { $0 > cur * 1.001 } : Self.zoomLevels.last { $0 < cur / 1.001 }
        if let next { zoom(toPercent: next) }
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

    func zoomToFit() {
        if let v = SketchRenderer.fittingView(for: sketch, geometry: geometry, size: viewSize, padding: 60, showInk: showInk) {
            document.sketch.view = v
        } else {
            document.sketch.view = ViewState()
        }
    }

    // MARK: - 命中检测（屏幕坐标）

    /// 锁定的图片当作背景，平时点不到；右键菜单用 includeLockedImages 才能选中它来解锁
    func hitTest(_ p: CGPoint, kinds: Set<ObjectKind>? = nil, includeLockedImages: Bool = false) -> UUID? {
        let vp = viewport
        let g = geometry
        var best: (id: UUID, priority: Int, dist: Double)?
        for obj in sketch.objects.reversed() where !obj.hidden || showHidden {
            if obj.kind == .ink && !showInk { continue }
            if let kinds, !kinds.contains(obj.kind) { continue }
            // 选择工具点坐标轴时选中坐标轴本身；作图工具才把坐标轴当作直线
            if case .axisLine = obj.definition, kinds == nil || !isUsableAxisLine(obj) { continue }
            guard let geo = g[obj.id] else { continue }
            var cand: (Int, Double)?
            switch geo {
            case .point(let w):
                let d = vp.toScreen(w).distance(to: p)
                if d <= obj.style.pointSize + 5 { cand = (0, Double(d)) }
            case .text:
                if let r = SketchRenderer.labelRect(obj, geometry: g, viewport: vp, context: evalContext, layout: labelLayout), r.insetBy(dx: -3, dy: -3).contains(p) {
                    cand = (0, 0)
                }
            case .line(let l):
                let d = vp.toScreen(l).distance(to: p.vec)
                if d <= 6 { cand = (1, d) }
            case .circle(let c, let r):
                let d = abs(Double(vp.toScreen(c).distance(to: p)) - r * vp.scale)
                if d <= 6 { cand = (1, d) }
            case .polygon(let pts):
                let sp = pts.map { vp.toScreen($0).vec }
                var dmin = Double.infinity
                for i in sp.indices {
                    let e = LineGeom(p: sp[i], q: sp[(i + 1) % sp.count], kind: .segment)
                    dmin = min(dmin, e.distance(to: p.vec))
                }
                if dmin <= 6 { cand = (1, dmin) }
                else if GeoMath.polygonContains(sp, p.vec) { cand = (2, 0) }
            case .axes:
                if case .axes(let spec) = obj.definition {
                    var d = Double.infinity
                    if spec.polar {
                        let step = AxesLayout.step(spec, scale: vp.scale)
                        guard let layout = AxesPlan.PolarLayout(spec, viewport: vp, step: step) else { continue }
                        if spec.showGrid { d = abs(Double(layout.origin.distance(to: p) - layout.radius)) }
                        for l in layout.axes {
                            d = min(d, LineGeom(p: l.a.vec, q: l.b.vec, kind: .segment).distance(to: p.vec))
                        }
                    } else {
                        let o = vp.toScreen(.zero)
                        let w = vp.toWorld(p), pad = 6 / vp.scale
                        if spec.showXAxis, !spec.xFinite || (w.x > spec.xMin - pad && w.x < spec.xMax + pad) { d = min(d, Double(abs(p.y - o.y))) }
                        if spec.showYAxis, !spec.yFinite || (w.y > spec.yMin - pad && w.y < spec.yMax + pad) { d = min(d, Double(abs(p.x - o.x))) }
                    }
                    if d <= 5 { cand = (3, d) }
                }
            case .function(let f):
                if let d = functionDistance(f, to: p, vp), d <= 6 { cand = (1, d) }
            case .angle(let a):
                let c = vp.toScreen(a.vertex)
                let d = Double(c.distance(to: p))
                if d <= a.radius + 4 && d > 3 {
                    var ang = atan2(Double(p.y - c.y), Double(p.x - c.x)) - a.start
                    if a.sweep < 0 { ang = -ang }
                    ang = ang.truncatingRemainder(dividingBy: 2 * .pi)
                    if ang < 0 { ang += 2 * .pi }
                    if ang <= abs(a.sweep) { cand = (2, d) }
                }
            case .conic, .arc, .polyline:
                if let d = curveScreenDistance(geo, to: p, vp), d <= 6 { cand = (1, d) }
                else if case .arc(let a) = geo, a.sector, a.contains(point: vp.toWorld(p)),
                        vp.toWorld(p).distance(to: a.center) <= a.radius {
                    cand = (2, 0)
                }
            case .slider(let sg):
                let (p0, len) = SketchRenderer.sliderTrack(sg, vp)
                if CGRect(x: p0.x - 10, y: p0.y - 10, width: len + 20, height: 34).contains(p) { cand = (0, 0) }
            case .solid(let sg):
                var dmin = Double.infinity
                for seg in sg.segments {
                    let e = LineGeom(p: vp.toScreen(seg.a).vec, q: vp.toScreen(seg.b).vec, kind: .segment)
                    dmin = min(dmin, e.distance(to: p.vec))
                }
                for arc in sg.arcs {
                    for i in 0...48 {
                        let t = arc.t0 + (arc.t1 - arc.t0) * Double(i) / 48
                        dmin = min(dmin, Double(vp.toScreen(arc.point(t)).distance(to: p)))
                    }
                }
                if dmin <= 6 { cand = (1, dmin) }
            case .fill(let f):
                if f.contains(vp.toWorld(p)) { cand = (2, 1) }   // 和多边形内部同级，略让给多边形
            case .image(let a, let b):
                let w = vp.toWorld(p)
                if includeLockedImages || !obj.locked, w.x >= a.x, w.x <= b.x, w.y >= a.y, w.y <= b.y { cand = (4, 0) }
            case .ink(let pts):
                let highlighter: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
                let w = SketchRenderer.inkStrokeWidth(obj.style, highlighter: highlighter)
                let tol = max(6.0, w / 2 + 3.0)
                if let d = Self.inkScreenDistance(pts, to: p, vp), d <= tol {
                    cand = (highlighter ? 2 : 1, d)
                }
            case .button:
                let r = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(obj.id), viewport: vp)
                if r.contains(p) { cand = (-1, 0) }
            case .iterationCopies(let ig):
                cand = hitIteration(ig, to: p, vp: vp)
            case .undefined:
                break
            }
            if let (pr, d) = cand {
                if best == nil || pr < best!.priority || (pr == best!.priority && d < best!.dist) {
                    best = (obj.id, pr, d)
                }
            }
        }
        return best?.id
    }

    func hitLabel(_ p: CGPoint) -> UUID? {
        let vp = viewport, g = geometry
        for obj in sketch.objects.reversed() where obj.kind != .text && (!obj.hidden || showHidden) {
            if let r = SketchRenderer.labelRect(obj, geometry: g, viewport: vp, context: evalContext, layout: labelLayout), r.insetBy(dx: -2, dy: -2).contains(p) {
                return obj.id
            }
        }
        return nil
    }

    /// 屏幕点到函数图像的距离（屏幕点）
    func functionDistance(_ f: FunctionGeom, to p: CGPoint, _ vp: Viewport) -> Double? {
        closestOnFunction(f, to: vp.toWorld(p), vp).map { $0.distance * vp.scale }
    }

    /// 函数图像上离 w 最近的参数和距离（世界单位）
    func closestOnFunction(_ f: FunctionGeom, to w: Vec2, _ vp: Viewport) -> (t: Double, distance: Double)? {
        if f.isGraph {
            let r = 20 / vp.scale
            guard var best = f.closestParameter(to: w, near: (w.x - r)...(w.x + r), samples: 40) else { return nil }
            // 局部细化
            let step = 2 * r / 40
            if let fine = f.closestParameter(to: w, near: (best.t - step)...(best.t + step), samples: 20), fine.distance < best.distance {
                best = fine
            }
            return best
        }
        guard let v = f.visibleRange(vp.worldMin, vp.worldMax),
              case let (a, b) = (v.lowerBound, v.upperBound),
              var best = f.closestParameter(to: w, near: a...b, samples: f.isBaseGraph ? 800 : 400) else { return nil }
        let step = (b - a) / (f.isBaseGraph ? 800 : 400)
        if let fine = f.closestParameter(to: w, near: (best.t - step)...(best.t + step), samples: 20), fine.distance < best.distance {
            best = fine
        }
        return best
    }

    /// 曲线（函数图像、圆锥曲线、圆弧）上离 w 最近的参数和点
    func closestOnCurve(_ geo: Geometry, to w: Vec2, _ vp: Viewport) -> (t: Double, point: Vec2, distance: Double)? {
        switch geo {
        case .function(let f):
            guard let best = closestOnFunction(f, to: w, vp), let p = f.point(at: best.t) else { return nil }
            return (best.t, p, best.distance)
        case .conic(let k):
            let t = k.closestParameter(to: w)
            guard let p = k.point(at: t) else { return nil }
            return (t, p, p.distance(to: w))
        case .arc(let a):
            let d = w - a.center
            let t = a.clamp(angle: atan2(d.y, d.x))
            let p = a.point(at: t)
            return (t, p, p.distance(to: w))
        default:
            return nil
        }
    }

    /// 屏幕点到曲线的距离（屏幕点）
    func curveScreenDistance(_ geo: Geometry, to p: CGPoint, _ vp: Viewport) -> Double? {
        switch geo {
        case .polyline(let runs):
            var dmin = Double.infinity
            for run in runs where run.count >= 2 {
                for i in 1..<run.count {
                    let e = LineGeom(p: vp.toScreen(run[i - 1]).vec, q: vp.toScreen(run[i]).vec, kind: .segment)
                    dmin = min(dmin, e.distance(to: p.vec))
                }
            }
            return dmin
        default:
            return closestOnCurve(geo, to: vp.toWorld(p), vp).map { $0.distance * vp.scale }
        }
    }

    /// 鼠标附近的直线 / 圆 / 函数图像，按距离排序
    private func curvesNear(_ p: CGPoint, tolerance: CGFloat = 7, excluding: Set<UUID> = []) -> [UUID] {
        let vp = viewport, g = geometry
        var found: [(UUID, CGFloat)] = []
        for obj in sketch.objects where (!obj.hidden || showHidden) && !excluding.contains(obj.id) && isUsableAxisLine(obj) {
            switch g[obj.id] {
            case .line(let l)?:
                let d = vp.toScreen(l).distance(to: p.vec)
                if d <= tolerance { found.append((obj.id, d)) }
            case .circle(let c, let r)?:
                let d = abs(vp.toScreen(c).distance(to: p) - r * vp.scale)
                if d <= tolerance { found.append((obj.id, d)) }
            case .function(let f)?:
                if let d = functionDistance(f, to: p, vp), d <= Double(tolerance) { found.append((obj.id, CGFloat(d))) }
            case let geo? where { if case .conic = geo { return true }; if case .arc = geo { return true }; return false }():
                if let d = curveScreenDistance(geo, to: p, vp), d <= Double(tolerance) { found.append((obj.id, CGFloat(d))) }
            default: break
            }
        }
        return found.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// 鼠标附近（多条曲线之间）最近的交点
    private func nearestIntersection(_ curves: [UUID], to p: CGPoint, tolerance: CGFloat) -> (UUID, UUID, Int)? {
        let vp = viewport, g = geometry
        var best: (UUID, UUID, Int, CGFloat)?
        for i in curves.indices {
            for j in curves.indices where j > i {
                guard let ga = g[curves[i]], let gb = g[curves[j]] else { continue }
                for (br, pt) in GeoMath.intersections(ga, gb).enumerated() {
                    guard let pt else { continue }
                    let d = vp.toScreen(pt).distance(to: p)
                    if d <= tolerance && (best == nil || d < best!.3) { best = (curves[i], curves[j], br, d) }
                }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    // MARK: - 附着（拖动自由点到线 / 圆 / 交点上）

    struct AttachTarget {
        var point: Vec2
        var definition: Definition
        var curves: [UUID]
    }

    /// 拖动中准备附着的目标；松手时生效
    private(set) var attach: (id: UUID, target: AttachTarget)?

    private func attachTarget(for w: Vec2, excluding: Set<UUID>) -> AttachTarget? {
        guard prefs.snapAttach else { return nil }
        let k = prefs.snapStrength
        let vp = viewport, g = geometry
        let sp = vp.toScreen(w)
        // 拖动时不附着到坐标轴（坐标轴只做坐标吸附），避免点被“困”在轴上
        let axisLines = Set(sketch.objects.filter { if case .axisLine = $0.definition { return true }; return false }.map(\.id))
        let curves = curvesNear(sp, tolerance: 10 * k, excluding: excluding.union(axisLines))
        if curves.count >= 2, let (a, b, br) = nearestIntersection(curves, to: sp, tolerance: 12 * k),
           let ga = g[a], let gb = g[b], let p = GeoMath.intersections(ga, gb)[br] {
            return AttachTarget(point: p, definition: .intersection(a: a, b: b, branch: br), curves: [a, b])
        }
        guard let c = curves.first else { return nil }
        switch g[c] {
        case .line(let l)?:
            let t = l.clamp(l.parameter(of: w))
            return AttachTarget(point: l.point(at: t), definition: .pointOnLine(line: c, t: t), curves: [c])
        case .circle(let center, let r)?:
            let d = w - center
            let angle = atan2(d.y, d.x)
            return AttachTarget(point: center + Vec2(cos(angle), sin(angle)) * r,
                                definition: .pointOnCircle(circle: c, angle: angle), curves: [c])
        case let geo?:
            guard let best = closestOnCurve(geo, to: w, vp) else { return nil }
            return AttachTarget(point: best.point, definition: .pointOnCurve(curve: c, t: best.t), curves: [c])
        default:
            return nil
        }
    }

    /// 把附着在线 / 圆上的点（或交点）变回自由点，位置不变
    func detach(_ id: UUID) {
        guard let p = geometry[id]?.asPoint else { return }
        edit([id], action: "变为自由点") { $0.definition = .freePoint(x: p.x, y: p.y) }
    }

    // MARK: - 吸附

    struct SnapResult {
        var point: Vec2
        /// 与其他点对齐时显示的参考线（世界坐标）
        var guideX: Double?
        var guideY: Double?
        var snapped = false
    }

    /// 拖动时显示的对齐参考线
    private(set) var guides: (x: Double?, y: Double?) = (nil, nil)
    private var lastSnapKey: String?

    /// 吸附规则（屏幕像素）：
    /// - 网格交点 12px（x、y 同时吸附）
    /// - 坐标轴 8px、网格线 6px、与其他点水平 / 竖直对齐 7px（各方向独立）
    /// 按住“暂停吸附”键（默认 ⌥）可临时关闭。
    private func snap(_ w: Vec2, excluding: Set<UUID> = []) -> SnapResult {
        var r = SnapResult(point: w)
        if snapPaused { return r }
        let scale = viewport.scale, k = prefs.snapStrength
        var xCands: [(value: Double, tol: Double, guide: Bool)] = []
        var yCands: [(value: Double, tol: Double, guide: Bool)] = []

        for obj in sketch.objects where !obj.hidden {
            guard case .axes(let spec) = obj.definition else { continue }
            if spec.polar {
                // 极坐标网格：同心圆和每 15° 一条射线的交点 12px；否则吸到最近的圆（沿半径方向）或射线 6px
                let R = AxesPlan.polarRadius(spec), step = AxesLayout.step(spec, scale: scale)
                let rho = w.length
                if spec.showGrid && prefs.snapGrid && rho <= R + 6 / scale {
                    let unit = Double.pi / 12
                    let th = atan2(w.y, w.x)
                    let rr = min((rho / step).rounded() * step, R), tt = (th / unit).rounded() * unit
                    let node = rr < 1e-12 ? Vec2.zero : Vec2(cos(tt), sin(tt)) * rr
                    if node.distance(to: w) * scale <= 12 * k { r.point = node; r.snapped = true; return r }
                    // 最近的圆（含最外圈）
                    let ring = abs(rho - R) < abs(rho - rr) ? R : rr
                    let onRing = rho > 1e-12 ? w * (ring / rho) : w
                    // 最近的射线
                    let dir = Vec2(cos(tt), sin(tt)), along = max(0, w.dot(dir))
                    let onRay = dir * along
                    let dRing = onRing.distance(to: w), dRay = onRay.distance(to: w)
                    if ring > 0, dRing <= dRay, dRing * scale <= 6 * k { r.point = onRing; r.snapped = true; return r }
                    if dRay * scale <= 6 * k { r.point = onRay; r.snapped = true; return r }
                }
                // 极轴（x 轴正半轴）、y 轴
                if spec.showXAxis && prefs.snapAxes && w.x >= 0 { yCands.append((0, 8, false)) }
                if spec.showYAxis && prefs.snapAxes { xCands.append((0, 8, false)) }
                continue
            }
            // 有限的网格外面不吸附到网格
            let onGrid = (!spec.xFinite || (w.x >= spec.xMin && w.x <= spec.xMax)) && (!spec.yFinite || (w.y >= spec.yMin && w.y <= spec.yMax))
            if spec.showGrid && prefs.snapGrid && onGrid {
                let step = AxesLayout.step(spec, scale: scale)
                let node = Vec2((w.x / step).rounded() * step, (w.y / step).rounded() * step)
                if node.distance(to: w) * scale <= 12 * k {
                    r.point = node
                    r.snapped = true
                    return r
                }
                xCands.append((node.x, 6, false))
                yCands.append((node.y, 6, false))
            }
            if spec.showYAxis && prefs.snapAxes { xCands.append((0, 8, false)) }
            if spec.showXAxis && prefs.snapAxes { yCands.append((0, 8, false)) }
        }
        let g = geometry
        for obj in sketch.objects where prefs.snapAlign && obj.kind == .point && !obj.hidden && !excluding.contains(obj.id) {
            guard let p = g[obj.id]?.asPoint else { continue }
            xCands.append((p.x, 7, true))
            yCands.append((p.y, 7, true))
        }

        func best(_ v: Double, _ cands: [(value: Double, tol: Double, guide: Bool)]) -> (value: Double, tol: Double, guide: Bool)? {
            cands.filter { abs($0.value - v) * scale <= $0.tol * k }
                .min { abs($0.value - v) < abs($1.value - v) }
        }
        if let c = best(w.x, xCands) {
            r.point.x = c.value
            r.snapped = true
            if c.guide { r.guideX = c.value }
        }
        if let c = best(w.y, yCands) {
            r.point.y = c.value
            r.snapped = true
            if c.guide { r.guideY = c.value }
        }
        return r
    }

    /// 吸附状态变化时给触控板一个轻微的震动反馈
    private func feedbackIfNeeded(_ r: SnapResult) {
        feedback(key: r.snapped ? "\(r.point.x),\(r.point.y)" : nil)
    }

    private func feedback(key: String?) {
        if key != nil && key != lastSnapKey && prefs.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastSnapKey = key
    }

    // MARK: - 构造会话


    private func finishSession(_ action: String, created: UUID?) {
        if let start = sessionStart { registerUndo(from: start, action: action) }
        sessionStart = nil
        pending = []
        finishedConstruction = true
        if let created { selection = [created] }
    }
    /// 这次单击完成了一个图形（设置“作完图回到选择工具”用）
    private var finishedConstruction = false

    /// 作图过程中的一次单击，用于右键退回
    private struct Step {
        var pending: [UUID]
        var sources: Set<UUID>
        var before: [GeoObject]
        var after: [GeoObject]
    }
    private var steps: [Step] = []

    /// 右键单击：退回作图的上一步，那一步新建的点也一起去掉。没有正在作的图时返回 false
    @discardableResult
    func stepBack() -> Bool {
        if tool == .iterate, stepBackIteration() { return true }
        guard !pending.isEmpty || (tool.isTransform && !transformSources.isEmpty) else { return false }
        var done = false
        // 中途用过 ⌘Z 的话，有的步骤已经不起作用了，跳过
        while !done, let s = steps.popLast() {
            let made = Set(s.after.map(\.id)).subtracting(s.before.map(\.id)).filter { sketch.contains($0) }
            let wanted = s.pending.filter { sketch.contains($0) }, sources = s.sources.filter { sketch.contains($0) }
            done = !made.isEmpty || wanted != pending || sources != transformSources
            if !made.isEmpty {
                if document.sketch.objects == s.after, let u = undoManager, u.canUndo {
                    u.undo()
                } else {
                    perform("退回上一步") { $0.remove(made) }
                }
            }
            pending = wanted.filter { sketch.contains($0) }
            transformSources = sources.filter { sketch.contains($0) }
        }
        if !done {
            if pending.isEmpty { transformSources = [] } else { pending.removeLast() }
        }
        if pending.isEmpty && transformSources.isEmpty { steps = [] }
        status.message = "已退回上一步"
        return true
    }

    func cancelSession() {
        steps = []
        if let start = sessionStart { registerUndo(from: start, action: "新建点") }
        sessionStart = nil
        pending = []
        transformSources = []
        iterationDraft = nil
        if case .iteration = activeSheet { activeSheet = nil }
        marquee = nil
        activeInk = nil
    }

    // MARK: - 智能吸附

    /// 按住的修饰键（由画布随事件更新）
    var modifiers: NSEvent.ModifierFlags = [] {
        didSet { if modifiers != oldValue { refreshSmart() } }
    }
    private var snapPaused: Bool { modifiers.contains(prefs.pauseKey.flag) }
    /// 鼠标当前位置的智能吸附，用于预览
    private(set) var smart: SmartSnap.Result?

    private static let smartTools: Set<Tool> = [.point, .segment, .line, .ray, .vector, .circle, .circleRadius, .circle3, .arc, .polygon,
                                                .regularPolygon, .fixedSegment, .ellipse, .hyperbola, .angleMark, .angleBisector, .angleWithSize, .harmonic]
    private static let directionTools: Set<Tool> = [.segment, .line, .ray, .vector, .polygon]

    /// 点 p 处的智能吸附；没按键、这个工具用不上、或者正指着已有的点时为 nil
    func smartResult(at p: CGPoint) -> SmartSnap.Result? {
        guard prefs.smartSnap, Self.smartTools.contains(tool), !snapPaused, hitTest(p, kinds: [.point]) == nil else { return nil }
        let g = geometry, w = viewport.toWorld(p), r = 14 * prefs.snapStrength / viewport.scale
        let start = pending.last { g[$0]?.asPoint != nil }
        if modifiers.contains(prefs.relationKey.flag) {
            return SmartSnap.relation(sketch, g, space: space, start: Self.directionTools.contains(tool) ? start : nil, mouse: w, radius: r)
        }
        if modifiers.contains(prefs.directionKey.flag) {
            if let start, Self.directionTools.contains(tool) {
                return SmartSnap.axisOrPerpendicular(sketch, g, space: space, start: start, mouse: w, radius: r)
            }
            return pending.isEmpty ? SmartSnap.center(sketch, g, space: space, mouse: w, radius: r) : nil
        }
        return nil
    }

    private func refreshSmart() {
        let new = isDragging ? nil : mouseScreen.flatMap { smartResult(at: $0) }
        guard new != smart else { return }
        smart = new
        status.smartHint = new.map { $0.hint + (makesCircle($0) ? "：单击作\(circleTitle($0))" : "") }
        if let new { feedback(key: "smart-\(new.recipe)") } else { lastSnapKey = nil }
        objectWillChange.send()
    }

    /// 圆工具上吸到外心、内心：单击直接作外接圆、内切圆
    private func makesCircle(_ r: SmartSnap.Result) -> Bool {
        guard tool == .circle, pending.isEmpty, case .center(let k, let a, _, _) = r.recipe, space[a] == nil else { return false }   // 立体上的圆画出来是椭圆
        return k == .circumcenter || k == .incenter   // 重心、垂心只当圆心用
    }
    private func circleTitle(_ r: SmartSnap.Result) -> String {
        if case .center(.incenter, _, _, _) = r.recipe { return "内切圆" }
        return "外接圆"
    }

    /// 在圆工具里单击外心、内心：作圆。返回是否处理了
    private func createTriangleCircle(at p: CGPoint) -> Bool {
        guard let r = smartResult(at: p), makesCircle(r), case .center(let kind, let a, let b, let c) = r.recipe else { return false }
        let def: Definition
        if prefs.smartRelations {
            let o = SmartSnap.apply(r.recipe, at: r.point, to: &document.sketch)
            def = kind == .incenter ? .incircle(a: a, b: b, c: c) : .circle(center: o, through: a)
        } else {
            let g = geometry
            guard let pa = g[a]?.asPoint, let pb = g[b]?.asPoint else { return false }
            let o = document.sketch.add(.freePoint(x: r.point.x, y: r.point.y))
            let radius = kind == .incenter ? LineGeom(p: pa, q: pb, kind: .line).distance(to: r.point) : pa.distance(to: r.point)
            def = .circleRadius(center: o, radius: String(format: "%.10f", radius))
        }
        create(def, action: circleTitle(r))
        return true
    }

    /// 取得一个点：命中已有点，或在交点 / 线上 / 空白处新建
    private func resolvePoint(at p: CGPoint) -> UUID {
        if let id = hitTest(p, kinds: [.point]) { return id }
        if let m = smartResult(at: p) {
            return prefs.smartRelations ? SmartSnap.apply(m.recipe, at: m.point, to: &document.sketch)
                                        : document.sketch.add(.freePoint(x: m.point.x, y: m.point.y))
        }
        let vp = viewport, g = geometry
        let curves = curvesNear(p)
        if curves.count >= 2, let (a, b, br) = nearestIntersection(curves, to: p, tolerance: 10) {
            return document.sketch.add(.intersection(a: a, b: b, branch: br))
        }
        let w = vp.toWorld(p)
        if let c = curves.first {
            switch g[c] {
            case .line(let l)?:
                return document.sketch.add(.pointOnLine(line: c, t: l.clamp(l.parameter(of: w))))
            case .circle(let center, _)?:
                let d = w - center
                return document.sketch.add(.pointOnCircle(circle: c, angle: atan2(d.y, d.x)))
            case let geo?:
                if let best = closestOnCurve(geo, to: w, vp) {
                    return document.sketch.add(.pointOnCurve(curve: c, t: best.t))
                }
            default: break
            }
        }
        // 立体图形的棱上取点
        if let (sid, i, j, t) = solidEdgeNear(p) {
            return document.sketch.add(.solidEdgePoint(solid: sid, i: i, j: j, t: t))
        }
        // 圆柱 / 圆锥 / 圆台的底面圆周、轮廓母线上取点
        if let (sid, a, t) = solidSurfaceNear(p) {
            return document.sketch.add(.solidSurfacePoint(solid: sid, angle: a, t: t))
        }
        let s = snap(w).point
        return document.sketch.add(.freePoint(x: s.x, y: s.y))
    }

    /// 鼠标所指的立体图形的棱的两个端点
    private func solidEdgeEnds(at p: CGPoint) -> (UUID, UUID)? {
        guard let (sid, i, j, _) = solidEdgeNear(p) else { return nil }
        func vertex(_ k: Int) -> UUID? {
            sketch.objects.first { if case .solidVertex(let s, let n) = $0.definition { return s == sid && n == k }; return false }?.id
        }
        guard let a = vertex(i), let b = vertex(j) else { return nil }
        return (a, b)
    }

    /// 鼠标所指的线段（含立体图形的棱）的两个端点
    private func segmentEnds(at p: CGPoint) -> (UUID, UUID)? {
        if let seg = hitTest(p, kinds: [.line]) {
            if case .lineThrough(let a, let b, let k)? = sketch[seg]?.definition, k.isFinite { return (a, b) }
            return nil
        }
        return solidEdgeEnds(at: p)
    }

    /// 鼠标所指的线；指着立体图形的棱时，用一条隐藏的辅助线代表它
    private func lineOrSolidEdge(at p: CGPoint) -> UUID? {
        if let l = hitTest(p, kinds: [.line]) { return l }
        guard let (a, b) = solidEdgeEnds(at: p) else { return nil }
        let old = sketch.objects.first {
            if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([a, b]) }
            return false
        }
        if let old { return old.id }
        let used = Set(sketch.objects.map(\.name))
        var i = 1
        while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
        return document.sketch.add(.lineThrough(a: a, b: b, kind: .line), name: "\(SmartSnap.helperPrefix)\(i)", label: LabelSpec(visible: false), hidden: true)
    }

    /// 鼠标附近的立体图形棱：(立体, 端点下标 i, j, 比例 t)
    /// 拖动旋转体表面上的点：圆周上的点沿圆周走，母线上的点沿母线走
    static func dragSurfacePoint(_ spec: SolidSpec, solid: UUID, angle a: Double, t: Double, to mouse: Vec2) -> Definition {
        let project = SolidBuilder.projector(spec)
        if t <= 0 || t >= 1 {
            var bestA = a, bestD = Double.infinity
            for i in 0..<360 {
                let x = 2 * Double.pi * Double(i) / 360
                let d = project(SolidBuilder.surfacePoint(spec, angle: x, t: t)).distance(to: mouse)
                if d < bestD { bestD = d; bestA = x }
            }
            var step = 2 * Double.pi / 360
            for _ in 0..<16 {
                for x in [bestA - step, bestA + step] {
                    let d = project(SolidBuilder.surfacePoint(spec, angle: x, t: t)).distance(to: mouse)
                    if d < bestD { bestD = d; bestA = x }
                }
                step /= 2
            }
            return .solidSurfacePoint(solid: solid, angle: bestA, t: t)
        }
        let e = LineGeom(p: project(SolidBuilder.surfacePoint(spec, angle: a, t: 0)),
                         q: project(SolidBuilder.surfacePoint(spec, angle: a, t: 1)), kind: .segment)
        return .solidSurfacePoint(solid: solid, angle: a, t: min(0.999, max(0.001, e.clamp(e.parameter(of: mouse)))))
    }

    private func solidEdgeNear(_ p: CGPoint, tolerance: Double = 7) -> (UUID, Int, Int, Double)? {
        let vp = viewport
        var best: (UUID, Int, Int, Double, Double)?
        for obj in sketch.objects where obj.kind == .solid && (!obj.hidden || showHidden) {
            guard case .solid(let sg)? = geometry[obj.id] else { continue }
            for seg in sg.segments {
                guard let i = seg.ia, let j = seg.ib else { continue }
                let e = LineGeom(p: vp.toScreen(seg.a).vec, q: vp.toScreen(seg.b).vec, kind: .segment)
                let d = e.distance(to: p.vec)
                if d <= tolerance && (best == nil || d < best!.4) {
                    best = (obj.id, i, j, e.clamp(e.parameter(of: p.vec)), d)
                }
            }
        }
        return best.map { ($0.0, $0.1, $0.2, $0.3) }
    }

    /// 鼠标附近的旋转体底面圆周或轮廓母线：(立体, 方位角, 沿母线的比例 t)
    private func solidSurfaceNear(_ p: CGPoint, tolerance: Double = 7) -> (UUID, Double, Double)? {
        let vp = viewport
        var best: (UUID, Double, Double, Double)?
        func consider(_ id: UUID, _ a: Double, _ t: Double, _ d: Double) {
            if d <= tolerance && (best == nil || d < best!.3) { best = (id, a, t, d) }
        }
        for obj in sketch.objects where obj.kind == .solid && (!obj.hidden || showHidden) {
            guard case .solid(let spec) = obj.definition, SolidBuilder.isRevolution(spec) else { continue }
            let project = SolidBuilder.projector(spec)
            func screen(_ a: Double, _ t: Double) -> Vec2 {
                vp.toScreen(project(SolidBuilder.surfacePoint(spec, angle: a, t: t))).vec
            }
            // 底面圆周：先粗采样再细化
            let (_, r2) = SolidBuilder.radii(spec)
            for t in (r2 > 0 ? [0.0, 1.0] : [0.0]) {
                var bestA = 0.0, bestD = Double.infinity
                for i in 0..<180 {
                    let a = 2 * Double.pi * Double(i) / 180
                    let d = screen(a, t).distance(to: p.vec)
                    if d < bestD { bestD = d; bestA = a }
                }
                var step = 2 * Double.pi / 180
                for _ in 0..<20 {
                    for a in [bestA - step, bestA + step] {
                        let d = screen(a, t).distance(to: p.vec)
                        if d < bestD { bestD = d; bestA = a }
                    }
                    step /= 2
                }
                let norm = bestA.truncatingRemainder(dividingBy: 2 * .pi)
                consider(obj.id, norm < 0 ? norm + 2 * .pi : norm, t, bestD)
            }
            // 轮廓母线（靠近两端时归到底面圆周上，避免出现 t≈0 的“母线上的点”）
            for a in SolidBuilder.silhouetteAngles(spec) {
                let e = LineGeom(p: screen(a, 0), q: screen(a, 1), kind: .segment)
                let t = e.clamp(e.parameter(of: p.vec))
                if t > 0.03 && t < 0.97 { consider(obj.id, a, t, e.distance(to: p.vec) - 0.01) }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    /// 作切线：点在曲线上作一条；在曲线外作出所有切线并标出切点
    private func createTangents(curve: UUID, point: UUID) {
        guard let geo = geometry[curve], let P = geometry[point]?.asPoint else { return }
        let known = GeoMath.knownParameter(of: sketch[point]?.definition, on: curve)
        let sols = GeoMath.tangents(of: geo, through: P, knownParameter: known)
        guard !sols.isEmpty else {
            pending = []
            status.message = "过 \(sketch[point]?.name ?? "这个点") 作不出 \(sketch[curve]?.name ?? "曲线") 的切线（点可能在曲线内部）"
            return
        }
        let onCurve = known != nil || sols.count == 1 && sols[0].point.distance(to: P) < 1e-7 * max(1, P.length)
        var made: [UUID] = []
        for i in sols.indices.prefix(6) {
            let t = document.sketch.add(.tangent(curve: curve, point: point, branch: i))
            made.append(t)
            if !onCurve { document.sketch.add(.tangentPoint(tangent: t)) }
        }
        finishSession("切线", created: made.first)
        selection = Set(made)
        if sols.count > 1 { status.message = "作出了 \(sols.count) 条切线" }
    }

    // MARK: 填充工具：点哪块，填哪块

    /// 鼠标下面那块要填的区域（预览）
    private(set) var fillPreview: [[Vec2]]?
    private var fillCache: (revision: Int, view: ViewState, size: CGSize, arr: RegionArrangement)?

    /// 当前画面上能围出区域的线：看得见的线、圆、弧、圆锥曲线、函数图像、多边形的边、立体图形的棱；显示着的坐标轴
    func fillArrangement() -> RegionArrangement {
        if let c = fillCache, c.revision == document.revision, c.view == sketch.view, c.size == viewSize { return c.arr }
        let g = geometry, vp = viewport
        let axesShown = sketch.objects.contains { o in if case .axes = o.definition { return !o.hidden }; return false }
        var curves: [(UUID, Geometry)] = []
        for o in sketch.objects {
            let isAxis: Bool = { if case .axisLine = o.definition { return true }; return false }()
            guard isAxis ? axesShown : (!o.hidden && o.style.lineWidth > 0), let geo = g[o.id] else { continue }
            switch o.definition {
            case .fillArea, .fillRegion, .region: continue
            default: break
            }
            switch geo {
            case .line, .circle, .polygon, .arc, .conic, .function, .solid: curves.append((o.id, geo))
            default: break
            }
        }
        let a = vp.worldMin, b = vp.worldMax
        let lo = Vec2(min(a.x, b.x), min(a.y, b.y)), hi = Vec2(max(a.x, b.x), max(a.y, b.y)), pad = hi - lo
        let arr = RegionArrangement(curves: curves, lo: lo - pad, hi: hi + pad)
        fillCache = (document.revision, sketch.view, viewSize, arr)
        return arr
    }

    // MARK: - 修剪（像 AutoCAD 的 TRIM：按交点切开，点哪段删哪段）

    /// 修剪的一刀：在目标上的参数（直线为 p→q 的比例，圆、弧为角度）、交点、和谁相交、第几个交点
    struct TrimCut: Equatable { var param: Double; var point: Vec2; var cutter: UUID; var branch: Int }

    /// 鼠标下面要删掉的那一段
    struct TrimPlan {
        /// curve 的 branch：双曲线点到的那一支（另一支整支留下）
        enum Shape { case line(LineGeom), circle(Vec2, Double), arc(ArcGeom), curve(FunctionGeom, period: Double?, branch: Int?) }
        var target: UUID
        var shape: Shape
        /// 删掉的那段两头的交点；nil 表示一直到目标的端点（直线、射线为无穷远）
        var lower: TrimCut?, upper: TrimCut?
        /// 删掉的那段（世界坐标折线），预览用
        var removed: [Vec2]
        /// 没有交点（封闭曲线只有一个交点）：整条删掉，和 AutoCAD 一样
        var whole = false
    }

    private(set) var trimPreview: [Vec2]?

    /// 当作刀口的曲线：所有看得见的线、圆、弧、圆锥曲线、函数图像（坐标轴显示时含两条轴）
    private func trimCutters(excluding target: UUID) -> [(UUID, Geometry)] {
        let axesShown = sketch.objects.contains { o in if case .axes = o.definition { return !o.hidden }; return false }
        return sketch.objects.compactMap { o in
            guard o.id != target else { return nil }
            let isAxis: Bool = { if case .axisLine = o.definition { return true }; return false }()
            guard isAxis ? axesShown : (!o.hidden && o.style.lineWidth > 0), let g = geometry[o.id] else { return nil }
            switch g {
            case .line, .circle, .arc, .conic, .function: return (o.id, g)
            default: return nil
            }
        }
    }

    /// 鼠标 p 下面的目标和要删的那段；没有交点时 plan 为 nil，message 说明原因
    func trimPlan(at p: CGPoint) -> (plan: TrimPlan?, message: String?) {
        guard let id = hitTest(p, kinds: [.line, .circle, .arc, .function, .conic]), let obj = sketch[id], let geo = geometry[id] else { return (nil, nil) }
        if case .axisLine = obj.definition { return (nil, "坐标轴不能修剪") }
        let w = viewport.toWorld(p), sc = viewport.scale
        var cuts: [TrimCut] = []
        func add(_ param: Double, _ x: Vec2, _ c: UUID, _ k: Int, close: (Double, Double) -> Bool) {
            if !cuts.contains(where: { close($0.param, param) }) { cuts.append(TrimCut(param: param, point: x, cutter: c, branch: k)) }
        }
        let cutters = trimCutters(excluding: id)
        switch geo {
        case .line(let l):
            guard l.kind != .vector else { return (nil, "向量不能修剪") }
            let d = l.q - l.p, l2 = d.lengthSquared
            guard l2 > 0 else { return (nil, nil) }
            let px = 0.5 / (l2.squareRoot() * sc)          // 半个像素对应的参数
            let lo = l.kind == .line ? -Double.infinity : 0, hi = l.kind == .segment ? 1 : Double.infinity
            for (c, g) in cutters {
                for (k, x) in GeoMath.intersections(geo, g).enumerated() {
                    guard let x else { continue }
                    let t = (x - l.p).dot(d) / l2
                    guard t > lo + px, t < hi - px else { continue }
                    add(t, x, c, k) { abs($0 - $1) < px }
                }
            }
            let tc = (w - l.p).dot(d) / l2
            let lower = cuts.filter { $0.param < tc }.max { $0.param < $1.param }
            let upper = cuts.filter { $0.param > tc }.min { $0.param < $1.param }
            // 预览：无穷远的一头画到画面外
            let far = (viewport.worldMax - viewport.worldMin).length * 2 / l2.squareRoot() + abs(tc)
            let a = lower?.param ?? (lo.isFinite ? lo : tc - far), b = upper?.param ?? (hi.isFinite ? hi : tc + far)
            return (TrimPlan(target: id, shape: .line(l), lower: lower, upper: upper, removed: [l.point(at: a), l.point(at: b)],
                             whole: lower == nil && upper == nil), nil)

        case .circle, .arc:
            var arc: ArcGeom?
            let o: Vec2, r: Double
            switch geo {
            case .circle(let c, let rr): (o, r) = (c, rr)
            case .arc(let a):
                guard !a.sector else { return (nil, "扇形不能修剪") }
                arc = a; (o, r) = (a.center, a.radius)
            default: return (nil, nil)
            }
            let px = 0.5 / max(r * sc, 1e-9)
            func angle(_ x: Vec2) -> Double {
                var a = atan2(x.y - o.y, x.x - o.x) - (arc?.start ?? 0)
                a = a.truncatingRemainder(dividingBy: 2 * .pi)
                return a < 0 ? a + 2 * .pi : a
            }
            for (c, g) in cutters {
                for (k, x) in GeoMath.intersections(geo, g).enumerated() {
                    guard let x else { continue }
                    let t = angle(x)
                    if let arc { guard t > px, t < arc.sweep - px else { continue } }
                    add(t, x, c, k) { d, e in let z = abs(d - e); return min(z, 2 * .pi - z) < px }
                }
            }
            let tc = angle(w)
            let base = arc?.start ?? 0
            func pts(_ a: Double, _ b: Double) -> [Vec2] {
                let n = max(4, Int((b - a) / (.pi / 90)))
                return (0...n).map { o + Vec2(cos(base + a + (b - a) * Double($0) / Double(n)), sin(base + a + (b - a) * Double($0) / Double(n))) * r }
            }
            if let arc {
                let lower = cuts.filter { $0.param < tc }.max { $0.param < $1.param }
                let upper = cuts.filter { $0.param > tc }.min { $0.param < $1.param }
                return (TrimPlan(target: id, shape: .arc(arc), lower: lower, upper: upper,
                                 removed: pts(lower?.param ?? 0, upper?.param ?? arc.sweep), whole: lower == nil && upper == nil), nil)
            }
            guard cuts.count >= 2 else {
                return (TrimPlan(target: id, shape: .circle(o, r), lower: nil, upper: nil, removed: pts(0, 2 * .pi), whole: true), nil)
            }
            let sorted = cuts.sorted { $0.param < $1.param }
            // 圆是首尾相接的：tc 落在最后一个交点和第一个交点之间时跨过 0°
            let lower = sorted.last { $0.param < tc } ?? sorted.last!
            let upper = sorted.first { $0.param > tc } ?? sorted.first!
            var b = upper.param
            if b <= lower.param { b += 2 * .pi }
            return (TrimPlan(target: id, shape: .circle(o, r), lower: lower, upper: upper, removed: pts(lower.param, b)), nil)

        case .function, .conic:
            // 函数图像、参数曲线、极坐标曲线、圆锥曲线：按参数切开。曲线自交、走好几圈时一个交点对应几个参数，都算一刀
            let f: FunctionGeom
            var branch: Int?
            switch geo {
            case .function(let x): f = x
            case .conic(let k):
                if k.kind == .hyperbola { branch = cos(k.closestParameter(to: w)) >= 0 ? 0 : 1 }
                f = .conic(k, branch: branch ?? 0)
            default: return (nil, nil)
            }
            let period = f.closedPeriod()
            let lo = f.tMin ?? -.infinity
            let hi = period.map { lo + $0 } ?? (f.tMax ?? .infinity)
            let vis = f.visibleRange(viewport.worldMin, viewport.worldMax)
            let span = hi.isFinite && lo.isFinite ? hi - lo : (vis.map { $0.upperBound - $0.lowerBound } ?? 10)
            let px = span * 1e-6
            for (c, g) in cutters {
                for (k, x) in GeoMath.intersections(geo, g).enumerated() {
                    guard let x else { continue }
                    for t in f.parameters(of: x) where period != nil || (t > lo + px && t < hi - px) {
                        add(t, x, c, k) { d, e in
                            let z = abs(d - e)
                            return (period.map { min(z, $0 - z) } ?? z) < px * 10
                        }
                    }
                }
            }
            // 鼠标对应的参数
            let tc: Double
            if f.isBaseGraph {
                let x = (f.map?.inverse ?? .identity).apply(w).x, r = 30 / sc
                guard let best = f.closestParameter(to: w, near: (x - r)...(x + r), samples: 400) else { return (nil, nil) }
                tc = best.t
            } else {
                guard lo.isFinite, hi.isFinite, let rough = f.closestParameter(to: w, near: lo...hi, samples: 2000) else { return (nil, nil) }
                let h = (hi - lo) / 2000
                tc = f.closestParameter(to: w, near: (rough.t - h)...(rough.t + h), samples: 100)?.t ?? rough.t
            }
            func samples(_ a: Double, _ b: Double) -> [Vec2] {
                var a = a, b = b
                if let v = vis { if !a.isFinite { a = v.lowerBound }; if !b.isFinite { b = v.upperBound } }
                guard a.isFinite, b.isFinite, b > a else { return [] }
                return (0...240).compactMap { f.point(at: a + (b - a) * Double($0) / 240) }
            }
            if let per = period {
                guard cuts.count >= 2 else {
                    return (TrimPlan(target: id, shape: .curve(f, period: per, branch: branch), lower: nil, upper: nil,
                                     removed: samples(lo, lo + per), whole: true), nil)
                }
                func norm(_ t: Double) -> Double { var u = (t - lo).truncatingRemainder(dividingBy: per); if u < 0 { u += per }; return u }
                let sorted = cuts.sorted { norm($0.param) < norm($1.param) }
                let c = norm(tc)
                let lower = sorted.last { norm($0.param) < c } ?? sorted.last!
                let upper = sorted.first { norm($0.param) > c } ?? sorted.first!
                var b = lo + norm(upper.param)
                let a = lo + norm(lower.param)
                if b <= a { b += per }
                return (TrimPlan(target: id, shape: .curve(f, period: per, branch: branch), lower: lower, upper: upper, removed: samples(a, b)), nil)
            }
            let lower = cuts.filter { $0.param < tc }.max { $0.param < $1.param }
            let upper = cuts.filter { $0.param > tc }.min { $0.param < $1.param }
            return (TrimPlan(target: id, shape: .curve(f, period: nil, branch: branch), lower: lower, upper: upper,
                             removed: samples(lower?.param ?? lo, upper?.param ?? hi), whole: lower == nil && upper == nil), nil)

        default:
            return (nil, nil)
        }
    }

    private func updateTrimPreview(at p: CGPoint) {
        let new = tool == .trim ? trimPlan(at: p).plan?.removed : nil
        if new != trimPreview {
            trimPreview = new
            canvasChanged.send()
        }
    }

    /// 交点用哪个点对象：已有的同一交点、刀口自己的定义点（例如中线的端点 M）优先，否则新建一个隐藏的交点
    private func trimPoint(_ c: TrimCut, target: UUID, in s: inout Sketch) -> UUID {
        let g = Solver.evaluate(s)
        let tol = 1e-9 * max(1, c.point.length)
        let cutterDeps = Set(s[c.cutter]?.definition.dependencies ?? [])
        for o in s.objects where o.kind == .point {
            guard let q = g[o.id]?.asPoint, q.distance(to: c.point) < tol else { continue }
            switch o.definition {
            case .intersection(let a, let b, _) where Set([a, b]) == Set([target, c.cutter]): return o.id
            default:
                let deps = Set(o.definition.dependencies)
                if cutterDeps.contains(o.id) || deps.contains(target) || deps.contains(c.cutter) { return o.id }
            }
        }
        return s.add(.intersection(a: target, b: c.cutter, branch: c.branch), hidden: true)
    }

    /// 修剪：删掉鼠标下面那段。原来的对象隐藏起来（依赖它的对象照常），剩下的部分作成新的线段、射线或圆弧
    func trim(at p: CGPoint) {
        let (planOpt, msg) = trimPlan(at: p)
        guard let plan = planOpt, let obj = sketch[plan.target] else {
            status.message = msg ?? "单击要删掉的那一段（线段、直线、射线、圆、圆弧，在两个交点之间的部分）"
            return
        }
        if plan.whole {
            // 没有刀口：整条删掉。有别的对象依赖它时只隐藏，依赖它的照常
            var hiddenEnds: [String] = []
            perform("修剪") { s in
                let ends: [UUID] = {
                    switch obj.definition {
                    case .lineThrough(let a, let b, let k): return k == .segment ? [a, b] : (k == .ray ? [a] : [])
                    case .arc(_, let a, let b, _): return [a, b]
                    default: return []
                    }
                }()
                if s.descendants(of: [plan.target]).isEmpty { _ = s.remove([plan.target]) } else { s[plan.target]?.hidden = true }
                for p in ends where s[p]?.kind == .point && !(s[p]?.hidden ?? true) {
                    let used = s.objects.contains { !$0.hidden && $0.kind != .point && $0.definition.dependencies.contains(p) }
                    if !used { s[p]?.hidden = true; hiddenEnds.append(s[p]?.name ?? "") }
                }
            }
            selection = []
            trimPreview = nil
            let note = hiddenEnds.isEmpty ? "" : "；端点 \(hiddenEnds.joined(separator: "、")) 不再用到，已隐藏"
            status.message = "\(obj.name) 没有和别的线相交，整条删掉了" + note + "；⌘Z 撤销"
            return
        }
        // 圆：要有圆心点
        var center: UUID?
        var centerDef: Definition?
        if case .circle = plan.shape {
            switch obj.definition {
            case .circle(let c, _), .circleRadius(let c, _), .compassCircle(let c, _, _): center = c
            case .circle3(let a, let b, let c): centerDef = .triangleCenter(a: a, b: b, c: c, kind: .circumcenter)
            case .incircle(let a, let b, let c): centerDef = .triangleCenter(a: a, b: b, c: c, kind: .incenter)
            default:
                status.message = "这个圆没有圆心点，暂时不能修剪（可以先作出圆心）"
                return
            }
        }
        let style = obj.style
        var made: [UUID] = []
        var hiddenEnds: [String] = []
        perform("修剪") { s in
            let lo = plan.lower.map { trimPoint($0, target: plan.target, in: &s) }
            let hi = plan.upper.map { trimPoint($0, target: plan.target, in: &s) }
            func add(_ d: Definition) { made.append(s.add(d, style: style, label: LabelSpec(visible: false))) }
            switch plan.shape {
            case .line(let l):
                // 目标上 t = 0、t = 1 的两个点：两点式直线就是它的两个定义点，否则作隐藏的线上点
                let (p0, p1): (UUID, UUID) = {
                    if case .lineThrough(let a, let b, _) = obj.definition { return (a, b) }
                    return (s.add(.pointOnLine(line: plan.target, t: 0), hidden: true), s.add(.pointOnLine(line: plan.target, t: 1), hidden: true))
                }()
                // 从 x 沿方向 from→to 的射线：方向点 = x 平移 (to − from)，交点怎么动方向都不会反
                func ray(_ x: UUID, _ from: UUID, _ to: UUID) {
                    let q = s.add(.transformed(source: x, transform: .translate(from: from, to: to), kind: .point), hidden: true)
                    add(.lineThrough(a: x, b: q, kind: .ray))
                }
                if let lo {
                    if l.kind == .line { ray(lo, p1, p0) } else { add(.lineThrough(a: p0, b: lo, kind: .segment)) }
                }
                if let hi {
                    if l.kind == .segment { add(.lineThrough(a: hi, b: p1, kind: .segment)) } else { ray(hi, p0, p1) }
                }
            case .circle:
                let c = center ?? s.add(centerDef!, hidden: true)
                // 留下从 upper 逆时针到 lower 的弧
                if let lo, let hi { add(.arc(center: c, start: hi, end: lo, sector: false)) }
            case .arc:
                guard case .arc(let c, let a, let b, _) = obj.definition else { return }
                if let lo { add(.arc(center: c, start: a, end: lo, sector: false)) }
                if let hi { add(.arc(center: c, start: hi, end: b, sector: false)) }
            case .curve(let f, let period, let branch):
                // 到端点的那头：参数取这一支的中间（双曲线靠它认出是哪一支）
                let mid = ((f.tMin ?? 0) + (f.tMax ?? 0)) / 2
                let t0 = plan.lower?.param ?? mid, t1 = plan.upper?.param ?? mid
                if let branch {
                    // 双曲线：另一支整支留下
                    let other = branch == 0 ? Double.pi : 0
                    add(.curvePiece(curve: plan.target, from: nil, to: nil, hintFrom: other, hintTo: other))
                }
                if period != nil {
                    // 封闭曲线：留下从 upper 沿参数走到 lower 的那段
                    if let lo, let hi { add(.curvePiece(curve: plan.target, from: hi, to: lo, hintFrom: t1, hintTo: t0)) }
                } else {
                    if let lo { add(.curvePiece(curve: plan.target, from: nil, to: lo, hintFrom: t0, hintTo: t0)) }
                    if let hi { add(.curvePiece(curve: plan.target, from: hi, to: nil, hintFrom: t1, hintTo: t1)) }
                }
                // 函数的标注（例如 y = x²）留给第一段
                if let first = made.first {
                    var l = obj.label
                    if l.text?.isEmpty ?? true { l.text = obj.labelLatex }   // 原来显示的是名字：照样显示原来的名字
                    s[first]?.label = l
                }
            }
            s[plan.target]?.hidden = true
            // 被删的那段一直到端点：端点没有别的看得见的线、圆用它了，就一起隐藏（像 AutoCAD 一样不留孤零零的点）
            var ends: [UUID] = []
            switch obj.definition {
            case .lineThrough(let a, let b, let k):
                if plan.lower == nil, k != .line { ends.append(a) }
                if plan.upper == nil, k == .segment { ends.append(b) }
            case .arc(_, let a, let b, _):
                if plan.lower == nil { ends.append(a) }
                if plan.upper == nil { ends.append(b) }
            default: break
            }
            for p in ends where s[p]?.kind == .point && !(s[p]?.hidden ?? true) {
                let used = s.objects.contains { !$0.hidden && $0.kind != .point && $0.definition.dependencies.contains(p) }
                if !used { s[p]?.hidden = true; hiddenEnds.append(s[p]?.name ?? "") }
            }
        }
        selection = []
        trimPreview = nil
        let note = hiddenEnds.isEmpty ? "" : "；端点 \(hiddenEnds.joined(separator: "、")) 不再用到，已隐藏（显示隐藏对象可以找回）"
        status.message = (made.isEmpty ? "\(obj.name) 已整段删掉" : "已修剪 \(obj.name)") + note + "；⌘Z 撤销"
    }

    private func updateFillPreview(at p: CGPoint) {
        let new = tool == .fill ? fillArrangement().face(at: viewport.toWorld(p))?.loops : nil
        if new != fillPreview {
            fillPreview = new
            canvasChanged.send()
        }
    }

    /// 已经填过、盖住 w 的填充对象
    private func fillObject(covering w: Vec2) -> GeoObject? {
        sketch.objects.last { o in
            guard case .fillRegion = o.definition, !o.hidden, case .fill(let f)? = geometry[o.id] else { return false }
            return f.contains(w)
        }
    }

    /// 填充对象各块面里的一个点（按它自己的曲线重新找回各块）
    private func fillPieces(_ obj: GeoObject) -> [(seed: Vec2, inner: Vec2)] {
        guard case .fillRegion(let curves, let seeds, let sides) = obj.definition else { return [] }
        let geos = curves.map { ($0, geometry[$0] ?? .undefined) }
        var (lo, hi) = RegionArrangement.box(for: geos.map(\.1))
        for s in seeds { lo = Vec2(min(lo.x, s.x), min(lo.y, s.y)); hi = Vec2(max(hi.x, s.x), max(hi.y, s.y)) }
        let arr = RegionArrangement(curves: geos, lo: lo, hi: hi)
        return seeds.enumerated().compactMap { i, seed in
            arr.match(curves: curves, seed: seed, sides: i < sides.count ? sides[i] : []).map { (seed, $0.inner) }
        }
    }

    func fillClick(at p: CGPoint) {
        let w = viewport.toWorld(p), arr = fillArrangement()
        guard let face = arr.face(at: w) else {
            status.message = "这里没有封闭的区域：要由线、圆、曲线完全围起来"
            return
        }
        let order = sketch.objects.map(\.id)
        let covering = fillObject(covering: face.inner)
        let target: GeoObject? = selection.count == 1 ? selection.first.flatMap { id in
            if case .fillRegion? = sketch[id]?.definition { return sketch[id] }
            return nil
        } : nil
        // ⇧ 单击：选中的填充里加入这一块，已经有了就去掉
        if modifiers.contains(.shift), let t = target, case .fillRegion(let curves, _, _) = t.definition {
            var pieces = fillPieces(t)
            if covering?.id == t.id {
                let outer = face.loops[0]
                pieces.removeAll { piece in GeoMath.polygonContains(outer, piece.inner) }
                if pieces.isEmpty {
                    document.sketch.remove([t.id])
                    finishSession("去掉填充", created: nil)
                    status.message = "去掉了最后一块，填充删除了"
                    return
                }
            } else {
                pieces.append((w, face.inner))
            }
            let ids = order.filter { Set(curves).union(face.curves).contains($0) }
            document.sketch[t.id]?.definition = .fillRegion(curves: ids, seeds: pieces.map(\.seed), sides: pieces.map { arr.sides(of: $0.inner, ids) })
            finishSession("填充", created: t.id)
            finishedConstruction = false
            status.message = "这个填充现在有 \(pieces.count) 块；按住 ⇧ 再单击一块可以加进来或去掉"
            return
        }
        if let c = covering {
            selection = [c.id]
            status.message = "这块已经填过了，选中了它。按住 ⇧ 单击别的区域可以加进同一个填充"
            return
        }
        let ids = order.filter { face.curves.contains($0) }
        create(.fillRegion(curves: ids, seeds: [w], sides: [arr.sides(of: face.inner, ids)]), action: "填充")
        finishedConstruction = false   // 填充一般要连着点好几块：留在填充工具里
        status.message = "已填充（面积 \(AxesLayoutFormat.format(face.area, decimals: 3))）。按住 ⇧ 单击别的区域加进同一个填充，再点一次去掉"
    }

    private func create(_ def: Definition, action: String) {
        let id = document.sketch.add(def)
        finishSession(action, created: id)
    }

    private func toolClick(at p: CGPoint) {
        pending = pending.filter { sketch.contains($0) }
        // 每次点击单独记一步撤销：多点了一个点，⌘Z 只会撤掉这个点，不会连带上一个图形
        sessionStart = document.sketch
        let before = document.sketch.objects, pendingBefore = pending, sourcesBefore = transformSources
        defer {
            if let start = sessionStart { registerUndo(from: start, action: "新建点") }
            sessionStart = nil
            if pending.isEmpty && transformSources.isEmpty {
                steps = []
            } else if pending != pendingBefore || transformSources != sourcesBefore {
                steps.append(Step(pending: pendingBefore, sources: sourcesBefore, before: before, after: document.sketch.objects))
            }
        }
        if createTriangleCircle(at: p) { return }
        switch tool {
        case .select, .ink:
            break

        case .trim:
            trim(at: p)
            finishedConstruction = false

        case .fill:
            fillClick(at: p)

        case .point:
            let id = resolvePoint(at: p)
            finishSession("新建点", created: id)

        case .segment, .line, .ray, .vector, .circle, .midpoint, .perpBisector:
            if pending.isEmpty, tool == .midpoint || tool == .perpBisector,
               hitTest(p, kinds: [.point]) == nil,
               let (a, b) = segmentEnds(at: p) {
                create(tool == .midpoint ? .midpoint(a: a, b: b) : .perpendicularBisector(a: a, b: b), action: tool.title)
                return
            }
            let isNew = !sketch.contains(hitTest(p, kinds: [.point]) ?? UUID())
            let id = resolvePoint(at: p)
            if pending.last == id { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                // 向量的终点是新建的点时不画圆点（箭头已经标出终点），仍然可以拖动箭头尖
                if tool == .vector, isNew { document.sketch[b]?.style.showDot = false }
                let def: Definition
                switch tool {
                case .segment: def = .lineThrough(a: a, b: b, kind: .segment)
                case .line: def = .lineThrough(a: a, b: b, kind: .line)
                case .ray: def = .lineThrough(a: a, b: b, kind: .ray)
                case .vector: def = .lineThrough(a: a, b: b, kind: .vector)
                case .circle: def = .circle(center: a, through: b)
                case .midpoint: def = .midpoint(a: a, b: b)
                default: def = .perpendicularBisector(a: a, b: b)
                }
                create(def, action: tool.title)
            }

        case .harmonic:
            // 三个点 → 调和点；三条直线 → 调和线（由第一下点到的是点还是线决定）
            let lines = pending.first.map { sketch[$0]?.kind == .line } ?? (hitTest(p, kinds: [.point]) == nil && hitTest(p, kinds: [.line]) != nil)
            let id: UUID
            if lines {
                guard let l = hitTest(p, kinds: [.line]) else { status.message = "再选一条直线（三条线要交于一点）"; return }
                id = l
            } else {
                id = resolvePoint(at: p)
            }
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                pending = []
                create(lines ? .harmonicLine(a: a, b: b, c: c) : .harmonicPoint(a: a, b: b, c: c), action: lines ? "调和线" : "调和点")
                if case .undefined? = geometry[selection.first ?? UUID()] {
                    status.message = lines ? "这三条线作不出调和线（要有两条相交，或三条都平行）"
                                           : "C 在 AB 的中点（或 A、B 重合），调和点在无穷远，暂时不画；拖动 C 就会出现"
                }
            }

        case .arc, .ellipse, .hyperbola:
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                switch tool {
                case .arc: create(.arc(center: a, start: b, end: c, sector: false), action: "圆弧")
                case .ellipse: create(.ellipse(f1: a, f2: b, through: c), action: "椭圆")
                default: create(.hyperbola(f1: a, f2: b, through: c), action: "双曲线")
                }
                if case .undefined? = geometry[selection.first ?? UUID()] {
                    status.message = tool == .ellipse ? "这三点不能确定椭圆（到两焦点距离之和需大于焦距）"
                        : "这三点不能确定双曲线（到两焦点距离之差需小于焦距）"
                }
            }

        case .parabola:
            let hasLine = pending.contains { sketch[$0]?.kind == .line }
            let hasPoint = pending.contains { sketch[$0]?.kind == .point }
            if !hasLine, hitTest(p, kinds: [.point]) == nil, let l = hitTest(p, kinds: [.line]) {
                pending.append(l)
            } else if !hasPoint {
                pending.append(resolvePoint(at: p))
            }
            if let l = pending.first(where: { sketch[$0]?.kind == .line }),
               let f = pending.first(where: { sketch[$0]?.kind == .point }) {
                create(.parabola(focus: f, directrix: l), action: "抛物线")
            }

        case .translate, .rotate, .reflect, .centralSymmetry, .dilate:
            if transformSources.isEmpty {
                guard let id = hitTest(p, kinds: tool.hoverKinds), let o = sketch[id], Sketch.isTransformable(o) else {
                    status.message = "请单击要\(tool.title)的对象（点、线、圆、多边形、曲线…）"
                    return
                }
                transformSources = [id]
                if let poly = sketch[id], poly.kind == .polygon { selection = [poly.id] }
                return
            }
            switch tool {
            case .reflect:
                guard let l = hitTest(p, kinds: [.line]) else {
                    status.message = "请选择一条直线、线段或坐标轴作为对称轴"
                    return
                }
                applyTransform(.reflectLine(line: l))
            case .centralSymmetry:
                applyTransform(.reflectPoint(center: resolvePoint(at: p)))
            case .translate:
                let id = resolvePoint(at: p)
                if pending.last == id { return }
                pending.append(id)
                if pending.count == 2 { applyTransform(.translate(from: pending[0], to: pending[1])) }
            default:
                let c = resolvePoint(at: p)
                steps = []
                activeSheet = .transformParam(rotate: tool == .rotate, sources: Array(transformSources), center: c)
            }

        case .divide:
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let id = hitTest(p, kinds: [.line, .arc, .circle]),
               let o = sketch[id], let t = divideTarget(of: o) {
                activeSheet = .divide(t)
                return
            }
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let (a, b) = solidEdgeEnds(at: p) {
                activeSheet = .divide(.points(a, b))
                return
            }
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                pending = []
                activeSheet = .divide(.points(a, b))
            }

        case .slider:
            sessionStart = nil
            activeSheet = .slider(at: viewport.toWorld(p))

        case .triangleCenters:
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let poly = hitTest(p, kinds: [.polygon]),
               case .polygon(let pts)? = sketch[poly]?.definition, pts.count == 3 {
                activeSheet = .triangleCenters(a: pts[0], b: pts[1], c: pts[2])
                return
            }
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                pending = []
                activeSheet = .triangleCenters(a: a, b: b, c: c)
            }

        case .angleWithSize:
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, v) = (pending[0], pending[1])
                pending = []
                activeSheet = .valuePrompt(.angle(side: a, vertex: v))
            }

        case .compass:
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let (a, b) = segmentEnds(at: p) {
                pending = [a, b]
                status.message = "半径取 \(sketch[a]?.name ?? "")\(sketch[b]?.name ?? "")，再选择圆心"
                return
            }
            let id = resolvePoint(at: p)
            if pending.count < 2, pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                create(.compassCircle(center: pending[2], a: pending[0], b: pending[1]), action: "圆规")
            }

        case .functionPoints:
            guard let fid = hitTest(p, kinds: [.function]), case .function(let f)? = geometry[fid], f.isGraph else {
                status.message = "请单击一个函数图像 y = f(x)"
                return
            }
            let lo = viewport.worldMin.x, hi = viewport.worldMax.x
            var made: [UUID] = []
            var counts: [String] = []
            for kind in FunctionPointKind.allCases {
                let pts = FunctionFeatures.points(f, kind)
                var n = 0
                for (i, q) in pts.enumerated() where q.x >= lo && q.x <= hi && n < 12 {
                    // 已经标过的不重复
                    let exists = sketch.objects.contains {
                        if case .functionPoint(let c, let k, let j) = $0.definition { return c == fid && k == kind && j == i }
                        return false
                    }
                    if exists { continue }
                    made.append(document.sketch.add(.functionPoint(curve: fid, kind: kind, index: i)))
                    n += 1
                }
                counts.append("\(n) 个\(kind.title)")
            }
            finishSession("零点与极值点", created: made.first)
            selection = Set(made)
            status.message = made.isEmpty ? "当前画面里没有新的零点或极值点" : "标出了 " + counts.joined(separator: "、")

        case .region:
            let kinds: Set<ObjectKind> = [.function, .line]
            func usable(_ id: UUID) -> Bool { geometry[id].flatMap(FunctionFeatures.evaluator) != nil }
            if pending.isEmpty {
                guard let u = hitTest(p, kinds: kinds), usable(u) else {
                    status.message = "请单击函数图像 y = f(x) 或一条不竖直的直线"
                    return
                }
                pending = [u]
                return
            }
            let upper = pending[0]
            var lower: UUID?
            if let l = hitTest(p, kinds: kinds), l != upper, usable(l) {
                if case .axisLine(_, 0)? = sketch[l]?.definition { lower = nil } else { lower = l }
            }
            pending = []
            activeSheet = .region(upper: upper, lower: lower)

        case .vectorAt:
            if pending.isEmpty {
                guard let v = hitTest(p, kinds: [.line]), case .lineThrough(_, _, .vector)? = sketch[v]?.definition else {
                    status.message = "请先选择一个向量"
                    return
                }
                pending = [v]
                return
            }
            guard case .lineThrough(let a, let b, .vector)? = sketch[pending[0]]?.definition else { pending = []; return }
            let start = resolvePoint(at: p)
            // 终点 = 起点按向量平移的像，这样拖动原向量时新向量跟着变（平行四边形法则等）
            let endDef = Definition.transformed(source: start, transform: .translate(from: a, to: b), kind: .point)
            var endStyle = Style.default(for: endDef)
            endStyle.showDot = false
            let end = document.sketch.add(endDef, style: endStyle)
            let id = document.sketch.add(.lineThrough(a: start, b: end, kind: .vector),
                                         style: sketch[pending[0]]?.style)
            finishSession("平移向量", created: id)

        case .fixedSegment, .circleRadius:
            let id = resolvePoint(at: p)
            pending = []
            activeSheet = .valuePrompt(tool == .fixedSegment ? .length(start: id) : .radius(center: id))

        case .regularPolygon:
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                pending = []
                activeSheet = .valuePrompt(.sides(a: a, b: b))
            }

        case .locus:
            if pending.isEmpty {
                guard let t = hitTest(p, kinds: [.point]) else {
                    status.message = "请选择要描出轨迹的点"
                    return
                }
                pending = [t]
                return
            }
            guard let d = hitTest(p, kinds: [.point, .slider]), d != pending[0], let drv = sketch[d] else { return }
            switch drv.definition {
            case .pointOnLine, .pointOnCircle, .pointOnCurve, .solidEdgePoint, .solidSurfacePoint:
                guard sketch.descendants(of: [d]).contains(pending[0]) else {
                    status.message = "\(drv.name) 运动时 \(sketch[pending[0]]?.name ?? "") 不会跟着动，换一个驱动点"
                    return
                }
            case .slider:
                break
            default:
                status.message = "驱动点需要是线上、圆上、曲线上或棱上的点（可以在上面拖动的点），也可以选滑块"
                return
            }
            create(.locus(tracer: pending[0], driver: d, samples: 300), action: "轨迹")

        case .iterate:
            sessionStart = nil
            handleIterationClick(at: p)

        case .section:
            var id = hitTest(p, kinds: [.point])
            if id == nil, let (sid, i, j, t) = solidEdgeNear(p) {
                id = document.sketch.add(.solidEdgePoint(solid: sid, i: i, j: j, t: t))
            }
            if id == nil, let (sid, a, t) = solidSurfaceNear(p) {
                id = document.sketch.add(.solidSurfacePoint(solid: sid, angle: a, t: t))
            }
            guard let id else {
                status.message = "请选择立体图形上的点：顶点、棱上的点、底面圆周或母线上的点，或它们的中点"
                return
            }
            guard space[id] != nil else {
                status.message = "\(sketch[id]?.name ?? "这个点") 不是立体图形上的点（顶点、棱上的点、圆周或母线上的点，或它们的中点）"
                return
            }
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let ids = pending
                let solids = Set(ids.compactMap { space[$0]?.solid })
                guard solids.count == 1 else {
                    status.message = "三个点需要在同一个立体图形上"
                    pending = []
                    return
                }
                create(.section(a: ids[0], b: ids[1], c: ids[2]), action: "截面")
                if case .undefined? = geometry[selection.first ?? UUID()] {
                    status.message = "这三点确定的平面截不到这个立体（三点不能共线；球暂不支持截面）"
                }
            }

        case .circle3, .angleBisector, .angleMark:
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                let def: Definition
                switch tool {
                case .circle3: def = .circle3(a: a, b: b, c: c)
                case .angleBisector: def = .angleBisector(a: a, vertex: b, c: c)
                default: def = .angleMark(a: a, vertex: b, c: c, radius: 20)
                }
                if tool == .angleMark {
                    let id = document.sketch.add(def, label: LabelSpec(visible: false, offset: .zero, fontSize: 14))
                    finishSession(tool.title, created: id)
                } else {
                    create(def, action: tool.title)
                }
            }

        case .polygon:
            let id = resolvePoint(at: p)
            if pending.count >= 3 && id == pending[0] {
                // 同时生成各条边（独立线段，可用于后续作图：垂线、交点等）
                let pts = pending
                var polyStyle = Style.default(for: .polygon(points: pts))
                let edgeStyle = Style(color: polyStyle.color, lineWidth: polyStyle.lineWidth)
                for i in pts.indices {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    let exists = sketch.objects.contains {
                        if case .lineThrough(let x, let y, .segment) = $0.definition { return Set([x, y]) == Set([a, b]) }
                        return false
                    }
                    if !exists {
                        // 三角形：边按惯例用对角顶点的小写字母命名（BC = a，CA = b，AB = c）
                        var name: String?
                        if pts.count == 3, let opp = sketch[pts[(i + 2) % 3]]?.name, opp.count == 1,
                           opp.uppercased() == opp {
                            let n = opp.lowercased()
                            if !sketch.objects.contains(where: { $0.name == n }) { name = n }
                        }
                        document.sketch.add(.lineThrough(a: a, b: b, kind: .segment), name: name, style: edgeStyle)
                    }
                }
                polyStyle.lineWidth = 0
                let id = document.sketch.add(.polygon(points: pts), style: polyStyle)
                finishSession("多边形", created: id)
                return
            }
            if pending.contains(id) { return }
            pending.append(id)

        case .tangent:
            let curveKinds: Set<ObjectKind> = [.circle, .conic, .arc, .function]
            if pending.isEmpty {
                if let pid = hitTest(p, kinds: [.point]) { pending = [pid]; return }
                if let c = hitTest(p, kinds: curveKinds) { pending = [c]; return }
                pending = [resolvePoint(at: p)]
                return
            }
            let first = pending[0]
            let curve: UUID, point: UUID
            if sketch[first]?.kind == .point {
                guard let c = hitTest(p, kinds: curveKinds) else {
                    status.message = "请选择曲线：圆、圆弧、圆锥曲线、函数图像或参数曲线"
                    return
                }
                (curve, point) = (c, first)
            } else {
                (curve, point) = (first, hitTest(p, kinds: [.point]) ?? resolvePoint(at: p))
            }
            createTangents(curve: curve, point: point)
            return

        case .intersection:
            if pending.isEmpty {
                let curves = curvesNear(p)
                if curves.count >= 2, let (a, b, br) = nearestIntersection(curves, to: p, tolerance: 12) {
                    create(.intersection(a: a, b: b, branch: br), action: "交点")
                    return
                }
            }
            guard let c = hitTest(p, kinds: [.line, .circle, .conic, .arc, .function]), !pending.contains(c) else { return }
            pending.append(c)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                let cands = GeoMath.intersections(geometry[a] ?? .undefined, geometry[b] ?? .undefined)
                let vp = viewport
                let near = cands.enumerated().compactMap { i, pt in pt.map { (i, vp.toScreen($0).distance(to: p)) } }
                    .filter { $0.1 <= 15 }.min { $0.1 < $1.1 }
                var branches = near.map { [$0.0] } ?? cands.indices.filter { cands[$0] != nil }
                if branches.isEmpty {
                    branches = [0]
                    status.message = "这两个对象目前没有交点，交点会在相交时出现"
                }
                var last: UUID?
                for br in branches { last = document.sketch.add(.intersection(a: a, b: b, branch: br)) }
                finishSession("交点", created: last)
            }

        case .perpendicular, .parallel:
            let hasLine = pending.contains { sketch[$0]?.kind == .line }
            let hasPoint = pending.contains { sketch[$0]?.kind == .point }
            if !hasLine, hitTest(p, kinds: [.point]) == nil, let l = lineOrSolidEdge(at: p) {
                pending.append(l)
            } else if !hasPoint {
                pending.append(resolvePoint(at: p))
            }
            if let l = pending.first(where: { sketch[$0]?.kind == .line }),
               let pt = pending.first(where: { sketch[$0]?.kind == .point }) {
                // 立体上：作空间里的垂线段（图上的直角不是真的直角）
                if tool == .perpendicular, case .lineThrough(let a, let b, _)? = sketch[l]?.definition,
                   let sid = space[pt]?.solid, space[a]?.solid == sid, space[b]?.solid == sid {
                    let foot = document.sketch.objects.first { $0.definition == .footPoint(p: pt, a: a, b: b) }?.id
                        ?? document.sketch.add(.footPoint(p: pt, a: a, b: b))
                    if let f = geometry[foot]?.asPoint, let q = geometry[pt]?.asPoint, f.distance(to: q) > 1e-9 {
                        create(.lineThrough(a: pt, b: foot, kind: .segment), action: tool.title)
                    } else {
                        // 点就在线上：没有垂线段
                        if let start = sessionStart { document.sketch = start }
                        sessionStart = nil
                        pending = []
                        status.message = "这个点在这条棱上，空间里过它的垂线不止一条"
                    }
                    return
                }
                create(tool == .perpendicular ? .perpendicular(line: l, point: pt) : .parallel(line: l, point: pt),
                       action: tool.title)
            }

        case .text:
            sessionStart = nil
            editRequest = LabelEditRequest(target: .newText(viewport.toWorld(p)))

        case .function:
            sessionStart = nil
            if curveInput == nil { curveInput = CurveInput(editing: nil) }

        case .solid:
            sessionStart = nil
            activeSheet = .solid(at: snap(viewport.toWorld(p)).point)
        }
    }

    // MARK: - 鼠标事件（来自画布）

    /// 最近操作过的画板（设置窗口里“反馈问题”附带当前图形用）
    nonisolated(unsafe) static weak var current: EditorModel?

    /// 播放时按下鼠标：动画先停住（拖动的起点就是现在的样子，不会和动画抢），松手后接着播
    private var heldAnimations: Set<UUID> = []

    func mouseDown(at p: CGPoint, clickCount: Int, shift: Bool, command: Bool = false, panning: Bool) {
        EditorModel.current = self
        // 选择工具普通单击按钮时直接响应按钮，不打断正在播放的动画（否则动画按钮无法判断“正在播放 → 停止”）
        if !panning, rotating == nil, tool == .select, !shift, !command,
           let bid = hitTest(p, kinds: [.button]) {
            FieldCommit.flush()
            mouseScreen = p
            press = (p, multi: false, moved: false)
            deselectOnUp = nil
            selectOnlyOnUp = nil
            status.message = nil
            pressedButton = bid
            drag = .buttonPress(id: bid, startScreen: p, startWorld: viewport.toWorld(p), base: sketch, dragging: false)
            canvasChanged.send()
            return
        }
        if !animating.isEmpty {
            heldAnimations = animating
            animating = []
            animationTimer?.invalidate(); animationTimer = nil
            animationClock?(false)
        }
        if animating.isEmpty { endContinuousChange() }
        FieldCommit.flush()
        mouseScreen = p
        press = (p, multi: false, moved: false)
        deselectOnUp = nil
        selectOnlyOnUp = nil
        status.message = nil
        if panning { drag = .pan(last: p); return }
        if rotating != nil {
            drag = .none
            updateDragRotation(to: p)
            return
        }
        // 作图工具的单击不会拖动对象；清掉可能残留的拖动状态（例如上一次按下后弹出了窗口，没收到松开），
        // 否则随后的微小移动会把画板还原成那次拖动开始时的样子
        drag = .none
        if tool == .ink {
            if prefs.inkMode == .eraser {
                guard showInk else {
                    status.message = "手写批注已隐藏，先在“显示”菜单中打开“显示手写批注”"
                    return
                }
                let base = sketch
                let count = eraseInk(from: p, to: p)
                drag = .inkErase(last: p, base: base, erased: count)
                return
            }
            if !showInk {
                showInk = true
                status.message = "已重新显示手写批注"
            }
            let hl = prefs.inkMode == .highlighter
            activeInk = ActiveInk(points: [viewport.toWorld(p)], highlighter: hl,
                                  style: Style(color: prefs.currentInkColor, lineWidth: prefs.inkWidth.lineWidth))
            drag = .inkDraw
            canvasChanged.send()
            return
        }
        guard tool == .select else {
            finishedConstruction = false
            toolClick(at: p)
            if finishedConstruction && prefs.returnToSelect { tool = .select }
            return
        }

        // 拖动滑块的轨道 / 滑钮改变数值；拖动滑块的名字移动滑块
        if let sid = hitTest(p, kinds: [.slider]), case .slider(let sg)? = geometry[sid] {
            let (p0, _) = SketchRenderer.sliderTrack(sg, viewport)
            if abs(p.y - p0.y) <= 9 {
                selection = [sid]
                drag = .slider(id: sid, base: sketch)
                setSliderValue(sid, screenX: p.x)
                return
            }
        }

        if !shift, !command, let c = imageCorners().filter({ $0.point.distance(to: p) <= 9 }).min(by: { $0.point.distance(to: p) < $1.point.distance(to: p) }) {
            drag = .imageCorner(id: c.id, anchor: c.opposite, base: sketch)
            return
        }
        if !shift, !command, hitTest(p, kinds: [.point, .text]) == nil, let (id, h, at) = solidHandle(at: p) {
            drag = .solidHandle(id: id, handle: h, offset: at - viewport.toWorld(p), base: sketch)
            return
        }
        if !shift, !command, let (id, h) = axisHandle(at: p) {
            drag = .axisEnd(id: id, axis: h.axis, upper: h.upper, base: sketch)
            return
        }

        let pointHit = hitTest(p, kinds: [.point, .text, .button])
        // ⌘（Windows 上 Ctrl）拖选中线段的端点：从这一端拖出延长线
        if command, !shift, let pid = pointHit, let (other, st) = extendableSegment(endpoint: pid) {
            drag = .extend(from: pid, other: other, style: st, base: sketch, made: nil)
            let names = [other, pid].compactMap { sketch[$0]?.name }.joined()
            status.message = "沿 \(names) 的方向拖出延长线，松手完成"
            return
        }
        // 没选中线段也行：⌘ 按在某条线段的端点上，等拖动方向出来再决定（顺着线段往外拖就是延长，单击仍是多选）
        pendingExtend = nil
        if command, !shift, let pid = pointHit, !segments(withEndpoint: pid).isEmpty {
            pendingExtend = (pid, p, selection)
        }
        let labelHit = pointHit == nil ? hitLabel(p) : nil
        let objHit = (pointHit == nil && labelHit == nil) ? hitTest(p) : nil

        // ⌘ 或 ⇧：多选。已经选中的要等松手才取消，这样才能接着拖动所有选中的对象
        let multi = shift || command
        press?.multi = multi
        // 两次点在不同的地方不算双击
        let near = lastClick.map { $0.distance(to: p) < 6 } ?? true
        lastClick = p
        if clickCount == 2, near, !multi, let id = pointHit ?? labelHit ?? objHit, ![.axes, .image, .ink, .button].contains(sketch[id]?.kind) {
            selection = [id]
            // 双击分段函数曲线本身（而非其标注）直接打开曲线编辑面板
            if pointHit == nil, labelHit == nil, case .piecewise? = sketch[id]?.definition {
                curveInput = CurveInput(editing: id)
            } else {
                editRequest = LabelEditRequest(target: .object(id))
            }
            drag = .none
            return
        }

        if let id = pointHit ?? objHit {
            if multi {
                if selection.contains(id) { deselectOnUp = id } else { selection.insert(id) }
            } else if !selection.contains(id) {
                selection = [id]
            } else {
                selectOnlyOnUp = id   // 没有接着拖动的话，松手时只选它一个
            }
            beginObjectDrag(at: p, pressed: id)
        } else if let id = labelHit, let obj = sketch[id] {
            if multi {
                if selection.contains(id) { deselectOnUp = id } else { selection.insert(id) }
            } else {
                selection = [id]
            }
            var startOffset = obj.label.offset
            if obj.label.auto, let geo = geometry[id], let a = SketchRenderer.labelAnchor(geo, viewport),
               let r = SketchRenderer.labelRect(obj, geometry: geometry, viewport: viewport, context: evalContext, layout: labelLayout) {
                startOffset = Vec2(r.minX - a.x, r.minY - a.y)
            }
            drag = .label(id: id, start: p, startOffset: startOffset, base: sketch)
        } else {
            if !multi { selection = [] }
            drag = .marquee(start: p, base: selection, toggle: command)
        }
    }

    /// 选中的线段里以 endpoint 为端点的那条：另一端和它的样式
    private func extendableSegment(endpoint: UUID) -> (UUID, Style)? {
        for id in selection {
            guard let o = sketch[id], case .lineThrough(let a, let b, .segment) = o.definition, a == endpoint || b == endpoint else { continue }
            return (a == endpoint ? b : a, o.style)
        }
        return nil
    }

    /// 延长线段：鼠标在 other → from 方向上的位置（from 处为 1）。靠近 2 时吸到 2（延长的部分和原线段一样长）
    private func extensionParameter(from: UUID, other: UUID, mouse: Vec2) -> (t: Double, doubled: Bool)? {
        guard let a = geometry[other]?.asPoint, let b = geometry[from]?.asPoint else { return nil }
        let d = b - a, l2 = d.lengthSquared
        guard l2 > 1e-18 else { return nil }
        let t = (mouse - a).dot(d) / l2, len = l2.squareRoot() * viewport.scale
        if !snapPaused, abs(t - 2) * len < 8 { return (2, true) }
        return (t, false)
    }

    private func beginObjectDrag(at p: CGPoint, pressed: UUID) {
        let base = sketch
        let movable = selection.filter { base[$0].map { !$0.locked && $0.kind != .axes } ?? false }
        let onObject = movable.filter {
            switch base[$0]?.definition {
            case .pointOnLine?, .pointOnCircle?, .pointOnCurve?, .solidEdgePoint?, .solidSurfacePoint?: return true
            default: return false
            }
        }
        // 拖立体图形的顶点：改形状。只有和别的图形一起选中时才是平移（插入模板后图形和顶点都选中着，也算改形状）
        if case .solidVertex(let sid, let i)? = base[pressed]?.definition, movable.contains(pressed), deformableSolid == sid,
           case .solid(let spec)? = base[sid]?.definition, base[sid]?.locked == false, SolidBuilder.isDraggable(spec, vertex: i),
           let at = geometry[pressed]?.asPoint {
            drag = .solidHandle(id: sid, handle: .vertex(i), offset: at - viewport.toWorld(p), base: base)
            return
        }
        // 只拖一个依赖点（交点、中点……），且它上游有曲线上的点：固定曲线，反过来移动那些点
        if movable.count == 1, onObject.isEmpty, let id = movable.first, let obj = base[id],
           obj.kind == .point, !obj.definition.isFree, let at = geometry[id]?.asPoint {
            let inv = InverseDrag.handles(for: id, in: base)
            if !inv.isEmpty {
                drag = .inverse(id: id, offset: at - viewport.toWorld(p), base: base, handles: inv)
                let names = inv.compactMap { base[$0]?.name }.joined(separator: "、")
                status.message = "拖动 \(obj.name)：\(names) 沿所在的线跟着移动"
                return
            }
        }
        let handles = base.freeHandles(for: movable.subtracting(onObject))
        drag = .objects(start: viewport.toWorld(p), base: base, handles: handles, onObject: onObject)
    }

    /// 这次按下的位置；多选单击时手抖几个像素不算拖动
    private var press: (point: CGPoint, multi: Bool, moved: Bool)?
    private var lastClick: CGPoint?
    private var deselectOnUp: UUID?
    /// ⌘ 按在线段端点上、还没拖动：拖动方向顺着某条线段往外时变成延长
    private var pendingExtend: (point: UUID, start: CGPoint, selection: Set<UUID>)?

    /// 以 endpoint 为端点的可见线段：(线段, 另一端, 样式)
    private func segments(withEndpoint endpoint: UUID) -> [(id: UUID, other: UUID, style: Style)] {
        sketch.objects.compactMap { o in
            guard !o.hidden, case .lineThrough(let a, let b, .segment) = o.definition, a == endpoint || b == endpoint else { return nil }
            return (o.id, a == endpoint ? b : a, o.style)
        }
    }

    /// 刚开始拖：方向和哪条线段的“往外”方向夹角小于 50°，就从那条线段延长
    private func startPendingExtension(to p: CGPoint) -> Bool {
        guard let pe = pendingExtend, pe.start.distance(to: p) >= 4 else { return false }
        pendingExtend = nil
        guard let from = geometry[pe.point]?.asPoint else { return false }
        let dir = (viewport.toWorld(p) - viewport.toWorld(pe.start)).normalized
        let best = segments(withEndpoint: pe.point).compactMap { s -> (UUID, Style, Double)? in
            guard let o = geometry[s.other]?.asPoint else { return nil }
            let u = (from - o).normalized
            return u == .zero ? nil : (s.other, s.style, u.dot(dir))
        }.max { $0.2 < $1.2 }
        guard let best, best.2 > cos(50 * Double.pi / 180) else { return false }
        // 按下时的多选不算
        selection = pe.selection
        deselectOnUp = nil
        selectOnlyOnUp = nil
        drag = .extend(from: pe.point, other: best.0, style: best.1, base: sketch, made: nil)
        status.message = "沿 \([best.0, pe.point].compactMap { sketch[$0]?.name }.joined()) 的方向拖出延长线，松手完成"
        return true
    }
    private var selectOnlyOnUp: UUID?

    func mouseDragged(to p: CGPoint) {
        mouseScreen = p
        if rotating != nil, case .none = drag { updateDragRotation(to: p); return }
        if let pr = press, !pr.moved {
            if pr.multi, pr.point.distance(to: p) < 4 { return }
            press?.moved = true
        }
        if pendingExtend != nil { _ = startPendingExtension(to: p) }
        switch drag {
        case .none:
            break

        case .pan(let last):
            pan(byScreen: CGSize(width: p.x - last.x, height: p.y - last.y))
            drag = .pan(last: p)

        case .objects(let start, let base, let handles, let onObject):
            // 拖动开始后画板的对象有增减（不应发生）：放弃这次拖动，绝不用旧快照覆盖
            guard tool == .select, base.objects.count == sketch.objects.count,
                  zip(base.objects, sketch.objects).allSatisfy({ $0.id == $1.id }) else {
                drag = .none
                return
            }
            let mouse = viewport.toWorld(p)
            var delta = mouse - start
            var s = base
            s.view = document.sketch.view
            // 吸附：以离鼠标最近的那个被拖动的自由点为准（拖线段 / 多边形时也生效）
            if onObject.isEmpty {
                let anchor = handles.compactMap { id -> Vec2? in
                    if case .freePoint(let x, let y)? = base[id]?.definition { return Vec2(x, y) }
                    return nil
                }.min { $0.distance(to: start) < $1.distance(to: start) }
                if let anchor {
                    let moving = handles.union(base.descendants(of: handles))
                    // 只拖一个自由点时：靠近线、圆或交点会吸上去，松手后附着（按住暂停吸附键不附着）
                    let singlePoint = handles.count == 1 && selection.count == 1 && selection == handles
                        && !snapPaused
                    if singlePoint, let id = handles.first,
                       let t = attachTarget(for: anchor + delta, excluding: moving) {
                        delta = t.point - anchor
                        guides = (nil, nil)
                        attach = (id, t)
                        feedback(key: "attach-" + t.curves.map(\.uuidString).joined())
                        let names = t.curves.compactMap { base[$0]?.name }.joined(separator: " 与 ")
                        status.message = t.curves.count == 2
                            ? "松手后成为 \(names) 的交点（按住 \(prefs.pauseKey.name) 拖动可不吸附）"
                            : "松手后附着到 \(names) 上（按住 \(prefs.pauseKey.name) 拖动可不吸附）"
                    } else {
                        if attach != nil { status.message = nil }
                        attach = nil
                        let r = snap(anchor + delta, excluding: moving)
                        delta = r.point - anchor
                        guides = (r.guideX, r.guideY)
                        feedbackIfNeeded(r)
                    }
                }
            }
            for id in handles {
                if let d = base[id]?.definition { s[id]?.definition = d.translated(by: delta) }
            }
            if !onObject.isEmpty {
                let g = Solver.evaluate(s)
                for id in onObject {
                    switch s[id]?.definition {
                    case .pointOnLine(let l, _)?:
                        if let lg = g[l]?.asLine { s[id]?.definition = .pointOnLine(line: l, t: lg.clamp(lg.parameter(of: mouse))) }
                    case .pointOnCircle(let c, _)?:
                        if let (center, _) = g[c]?.asCircle {
                            let d = mouse - center
                            s[id]?.definition = .pointOnCircle(circle: c, angle: atan2(d.y, d.x))
                        }
                    case .pointOnCurve(let c, _)?:
                        if case .function(let f)? = g[c], f.isGraph {
                            s[id]?.definition = .pointOnCurve(curve: c, t: f.clamp(mouse.x))
                        } else if let geo = g[c], let best = closestOnCurve(geo, to: mouse, viewport) {
                            s[id]?.definition = .pointOnCurve(curve: c, t: best.t)
                        }
                    case .solidEdgePoint(let sid, let i, let j, _)?:
                        if case .solid(let sg)? = g[sid], i < sg.points.count, j < sg.points.count {
                            let e = LineGeom(p: sg.points[i], q: sg.points[j], kind: .segment)
                            s[id]?.definition = .solidEdgePoint(solid: sid, i: i, j: j, t: e.clamp(e.parameter(of: mouse)))
                        }
                    case .solidSurfacePoint(let sid, let a, let t)?:
                        if case .solid(let spec)? = s[sid]?.definition {
                            s[id]?.definition = Self.dragSurfacePoint(spec, solid: sid, angle: a, t: t, to: mouse)
                        }
                    default: break
                    }
                }
            }
            setSketchContinuously(s)
            recordTraces()

        case .slider(let id, _):
            setSliderValue(id, screenX: p.x)
            recordTraces()

        case .imageCorner(let id, let anchor, _):
            guard case .image(var spec)? = sketch[id]?.definition else { break }
            let d = viewport.toWorld(p) - anchor
            let k = max(8 / viewport.scale / min(spec.width, spec.height), abs(d.x) / spec.width, abs(d.y) / spec.height)
            spec.width *= k
            spec.height *= k
            spec.center = anchor + Vec2(d.x < 0 ? -spec.width : spec.width, d.y < 0 ? -spec.height : spec.height) / 2
            document.sketch[id]?.definition = .image(spec)

        case .solidHandle(let id, let h, let offset, let base):
            // 抖动几个像素不算，免得单击选顶点时改了形状
            guard let pr = press, pr.point.distance(to: p) >= 3 || document.sketch != base else { break }
            guard case .solid(let spec)? = base[id]?.definition, sketch.contains(id) else { break }
            let r = SolidBuilder.drag(spec, h, to: viewport.toWorld(p) + offset, snap: snapPaused ? 0 : 8 * prefs.snapStrength / viewport.scale,
                                      keep: spec.keepShape != modifiers.contains(.shift))
            status.smartHint = r.hint
            guard let new = r.spec else { break }        // 不合理的位置：停在最后一个合理的样子
            document.sketch[id]?.definition = .solid(new)
            recordTraces()

        case .axisEnd(let id, let axis, let upper, _):
            dragAxisEnd(id, axis: axis, upper: upper, to: p)

        case .inverse(let id, let offset, let base, let handles):
            guard tool == .select, base.objects.count == sketch.objects.count,
                  zip(base.objects, sketch.objects).allSatisfy({ $0.id == $1.id }) else {
                drag = .none
                return
            }
            setSketchContinuously(InverseDrag.solve(document.sketch, point: id, to: viewport.toWorld(p) + offset, handles: handles))
            recordTraces()

        case .extend(let from, let other, let st, let base, let made):
            guard tool == .select, let (t, doubled) = extensionParameter(from: from, other: other, mouse: viewport.toWorld(p)) else { break }
            // 还没拖过端点：不延长（已经拖出来的收回去）
            guard t > 1 + 3 / max(1e-9, (geometry[from]?.asPoint).flatMap { b in geometry[other]?.asPoint.map { b.distance(to: $0) } } ?? 1) / viewport.scale else {
                if made != nil {
                    setSketchContinuously(base)
                    drag = .extend(from: from, other: other, style: st, base: base, made: nil)
                }
                status.message = "继续往外拖，拖出延长线"
                break
            }
            var s = document.sketch, m = made
            if m == nil {
                s = base
                let ray = s.add(.lineThrough(a: other, b: from, kind: .ray), hidden: true)
                let pt = s.add(.pointOnLine(line: ray, t: t))
                var dashed = st
                dashed.dash = prefs.extensionDash
                let seg = s.add(.lineThrough(a: from, b: pt, kind: .segment), style: dashed)
                m = Extension(ray: ray, point: pt, segment: seg)
                drag = .extend(from: from, other: other, style: st, base: base, made: m)
            }
            s[m!.point]?.definition = .pointOnLine(line: m!.ray, t: t)
            setSketchContinuously(s)
            let n = { (id: UUID) in s[id]?.name ?? "" }
            status.message = "延长 \(n(other))\(n(from)) 至 \(n(m!.point))" + (doubled ? "：\(n(from))\(n(m!.point)) = \(n(other))\(n(from))" : "")

        case .label(let id, let start, let startOffset, _):
            let off = startOffset + Vec2(p.x - start.x, p.y - start.y)
            document.sketch[id]?.label.offset = off
            document.sketch[id]?.label.auto = false

        case .marquee(let start, let base, let toggle):
            let rect = CGRect(from: start, to: p)
            marquee = rect
            selection = toggle ? base.symmetricDifference(objects(in: rect)) : base.union(objects(in: rect))

        case .inkDraw:
            guard var stroke = activeInk else { break }
            let w = viewport.toWorld(p)
            if stroke.points.last.map({ viewport.toScreen($0).distance(to: p) >= 0.5 }) ?? true {
                stroke.points.append(w)
                activeInk = stroke
                canvasChanged.send()
            }

        case .inkErase(let last, let base, var erased):
            erased += eraseInk(from: last, to: p)
            drag = .inkErase(last: p, base: base, erased: erased)
            canvasChanged.send()   // 没擦到东西时也要重画，橡皮擦的圆环才会跟着鼠标走

        case .buttonPress(let id, let startScreen, let startWorld, let base, var dragging):
            guard let obj = sketch[id], case .button = obj.definition else {
                pressedButton = nil
                drag = .none
                return
            }
            if !dragging {
                if startScreen.distance(to: p) >= 4 {
                    if !obj.locked {
                        dragging = true
                        pressedButton = nil
                        drag = .buttonPress(id: id, startScreen: startScreen, startWorld: startWorld, base: base, dragging: true)
                    } else {
                        let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(id), viewport: viewport)
                        pressedButton = rect.insetBy(dx: -4, dy: -4).contains(p) ? id : nil
                        canvasChanged.send()
                        return
                    }
                } else {
                    let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(id), viewport: viewport)
                    let nextPressed = rect.insetBy(dx: -4, dy: -4).contains(p) ? id : nil
                    if nextPressed != pressedButton { pressedButton = nextPressed; canvasChanged.send() }
                    return
                }
            }
            if dragging, let baseDef = base[id]?.definition {
                let d = viewport.toWorld(p) - startWorld
                var s = document.sketch
                s[id]?.definition = baseDef.translated(by: d)
                document.sketch = s
            }
        }
    }

    /// 选中的全是同一个立体图形和它上面的东西（顶点、棱上的点……）时，这个立体图形
    var deformableSolid: UUID? {
        let objs = selectedObjects
        let ids = Set(objs.compactMap { o -> UUID? in
            if case .solid = o.definition { return o.id }
            if case .solidVertex(let s, _) = o.definition { return s }
            return nil
        })
        guard ids.count == 1, let id = ids.first else { return nil }
        if objs.count == 1 { return id }
        let family = sketch.descendants(of: ids).union(ids)
        return objs.allSatisfy { family.contains($0.id) } ? id : nil
    }

    /// 所选的立体图形的参数
    var deformableSpec: SolidSpec? {
        if let id = deformableSolid, case .solid(let s)? = sketch[id]?.definition { return s }
        return nil
    }

    func coalesceKeyReset() { coalesceKey = nil }

    func reshapeSolid(_ id: UUID, _ r: SolidBuilder.Reshape, action: String) {
        guard case .solid(let spec)? = sketch[id]?.definition else { return }
        guard let new = SolidBuilder.reshaped(spec, r) else { status.message = "这样变底面会变凹，先把顶点拖开一点"; return }
        coalesceKey = nil
        editSolid(id, action: action) { $0 = new }
        coalesceKey = nil
    }

    /// 快速变形的选项（右键和属性里用）
    func reshapeOptions(_ id: UUID) -> [(title: String, shape: SolidBuilder.Reshape)] {
        guard case .solid(let spec)? = sketch[id]?.definition, spec.kind != .sphere else { return [] }
        var out: [(String, SolidBuilder.Reshape)] = []
        let names = solidBaseNames(id), n = SolidBuilder.basePoints(spec).count
        let poly = [.cuboid, .prism, .pyramid].contains(spec.kind)
        if poly, n == 4 {
            // 选中了底面（或上底对应）的一个顶点：就移动它；否则移动 C
            var i = 2
            if selection.count == 1, case .solidVertex(_, let k)? = selectedObjects.first?.definition, k < 4 || spec.kind != .pyramid { i = k % 4 }
            out.append(("底面变成平行四边形（移动 \(i < names.count ? names[i] : "")）", .parallelogram(i)))
            let ab = names.count > 1 ? names[0] + names[1] : ""
            out += [("底面变成矩形（保留 \(ab)）", .rectangle), ("底面变成正方形（保留 \(ab)）", .square)]
        }
        if poly, spec.base != nil {
            out.append((spec.kind == .cuboid ? "恢复成长方体的底面" : "恢复成正多边形底面", .original))
        }
        let upright = spec.kind == .pyramid ? SolidBuilder.feet(spec)[0].at : .zero
        if spec.shift.distance(to: upright) > 1e-9 { out.append((spec.kind == .pyramid ? "顶点移到底面中心正上方" : "变直", .upright)) }
        return out
    }

    func solidHandles(of id: UUID) -> [(handle: SolidHandle, at: Vec2)] {
        guard case .solid(let spec)? = sketch[id]?.definition else { return [] }
        return SolidBuilder.handles(spec)
    }

    /// 看得见的拖动把手：只选中立体图形（或它的一个顶点）时才有
    func visibleSolidHandles() -> [(id: UUID, handle: SolidHandle, at: Vec2)] {
        guard tool == .select, let id = deformableSolid, let o = sketch[id], !o.locked, !o.hidden || showHidden else { return [] }
        return solidHandles(of: id).map { (id, $0.handle, $0.at) }
    }

    private func solidHandle(at p: CGPoint) -> (UUID, SolidHandle, Vec2)? {
        visibleSolidHandles().filter { viewport.toScreen($0.at).distance(to: p) <= 8 }
            .min { viewport.toScreen($0.at).distance(to: p) < viewport.toScreen($1.at).distance(to: p) }.map { ($0.id, $0.handle, $0.at) }
    }

    /// 选中的图片的四个角（锁定的不能改）
    func imageCorners() -> [(id: UUID, point: CGPoint, opposite: Vec2)] {
        selectedObjects.flatMap { o -> [(id: UUID, point: CGPoint, opposite: Vec2)] in
            guard case .image(let s) = o.definition, !o.locked else { return [] }
            let a = s.lo, b = s.hi
            return [(a, b), (b, a), (Vec2(a.x, b.y), Vec2(b.x, a.y)), (Vec2(b.x, a.y), Vec2(a.x, b.y))].map { (o.id, viewport.toScreen($0.0), $0.1) }
        }
    }

    /// 图片宽度（保持比例）
    func setImageWidth(_ id: UUID, _ text: String) {
        guard case .image(var s)? = sketch[id]?.definition, let e = try? ExprParser.parse(text),
              let v = try? e.evaluate(EvalContext(variables: solved.variables)), v.isFinite, v > 0 else { return }
        s.height *= v / s.width
        s.width = v
        edit([id], action: "图片大小", coalesce: true) { $0.definition = .image(s) }
    }

    /// 选中的坐标轴的端点（有限延伸时）
    func axisHandles() -> [(id: UUID, handle: AxesPlan.Handle)] {
        selectedObjects.flatMap { o -> [(id: UUID, handle: AxesPlan.Handle)] in
            guard case .axes(let spec) = o.definition, !o.locked,
                  let plan = AxesPlan.make(spec, style: o.style, viewport: viewport) else { return [] }
            return plan.handles.map { (o.id, $0) }
        }
    }

    private func axisHandle(at p: CGPoint) -> (UUID, AxesPlan.Handle)? {
        axisHandles().filter { $0.handle.point.distance(to: p) <= 9 }
            .min { $0.handle.point.distance(to: p) < $1.handle.point.distance(to: p) }.map { ($0.id, $0.handle) }
    }

    /// 端点吸附到半个刻度（按住暂停吸附键不吸附），两端至少隔一个像素级的距离
    private func dragAxisEnd(_ id: UUID, axis: Int, upper: Bool, to p: CGPoint) {
        guard case .axes(var spec)? = sketch[id]?.definition else { return }
        let w = viewport.toWorld(p)
        var v = axis == 0 ? w.x : w.y
        if !snapPaused {
            let half = AxesLayout.step(spec, scale: viewport.scale) / 2
            v = (v / half).rounded() * half
        }
        let gap = 20 / viewport.scale
        switch (axis, upper) {
        case (0, false): spec.xMin = min(v, spec.xMax - gap)
        case (0, true): spec.xMax = max(v, spec.xMin + gap)
        case (_, false): spec.yMin = min(v, spec.yMax - gap)
        case (_, true): spec.yMax = max(v, spec.yMin + gap)
        }
        document.sketch[id]?.definition = .axes(spec)
    }

    /// 切换有限 / 无限；改成有限时范围取当前画面里合适的一段
    func setAxisFinite(_ id: UUID, axis: Int, _ on: Bool) {
        guard case .axes(var spec)? = sketch[id]?.definition else { return }
        if on {
            let step = AxesLayout.step(spec, scale: viewport.scale)
            let lo = viewport.worldMin, hi = viewport.worldMax
            let (a, b) = axis == 0 ? (lo.x, hi.x) : (lo.y, hi.y)
            // 两头各留出一点，最后一个刻度外再伸出半格
            let m = (b - a) * 0.08
            var r = ((a + m) / step).rounded(.up) * step - step / 2, t = ((b - m) / step).rounded(.down) * step + step / 2
            if r >= t { (r, t) = (a, b) }
            if axis == 0 { (spec.xMin, spec.xMax) = (r, t) } else { (spec.yMin, spec.yMax) = (r, t) }
        }
        if axis == 0 { spec.xFinite = on } else { spec.yFinite = on }
        edit([id], action: on ? "坐标轴有限延伸" : "坐标轴无限延伸") { $0.definition = .axes(spec) }
    }

    /// 修改坐标轴范围的一端；不合理（两端颠倒、算不出来）时返回 false
    @discardableResult
    func setAxisBound(_ id: UUID, axis: Int, upper: Bool, _ text: String) -> Bool {
        guard case .axes(var spec)? = sketch[id]?.definition, let e = try? ExprParser.parse(text),
              let v = try? e.evaluate(EvalContext(variables: solved.variables)), v.isFinite else { return false }
        switch (axis, upper) {
        case (0, false): spec.xMin = v
        case (0, true): spec.xMax = v
        case (_, false): spec.yMin = v
        case (_, true): spec.yMax = v
        }
        guard spec.xMin < spec.xMax, spec.yMin < spec.yMax else { return false }
        edit([id], action: "坐标轴范围", coalesce: true) { $0.definition = .axes(spec) }
        return true
    }

    // MARK: 底色

    func setBackground(_ c: RGBA) {
        let old = document.sketch
        guard c != old.background else { return }
        document.sketch.background = c
        // 连续拖动取色器只记一步
        if coalesceKey == "background", Date().timeIntervalSince(coalesceTime) < 1.5 {
            coalesceTime = Date()
            return
        }
        registerUndo(from: old, action: "画布底色")
        coalesceKey = "background"; coalesceTime = Date()
    }

    func mouseUp(at p: CGPoint) {
        pendingExtend = nil
        defer {
            if !heldAnimations.isEmpty {
                let ids = heldAnimations.filter { sketch.contains($0) }
                heldAnimations = []
                if !ids.isEmpty {
                    if animationStart == nil { animationStart = document.sketch }
                    animating = ids
                    updateTimer()
                }
            }
        }
        if animating.isEmpty { endContinuousChange() }
        if rotating != nil, case .none = drag { finishDragRotation(); press = nil; return }
        if let id = deselectOnUp, press?.moved == false { selection.remove(id) }
        if let id = selectOnlyOnUp, press?.moved == false { selection = [id] }
        deselectOnUp = nil
        selectOnlyOnUp = nil
        press = nil
        switch drag {
        case .objects(_, let base, _, _):
            if let (id, t) = attach, document.sketch.contains(id),
               t.curves.allSatisfy({ document.sketch.contains($0) }) {
                var s = document.sketch
                s[id]?.definition = t.definition
                s.sortTopologically()
                document.sketch = s
                registerUndo(from: base, action: "附着点")
                let name = s[id]?.name ?? ""
                let names = t.curves.compactMap { s[$0]?.name }.joined(separator: " 与 ")
                status.message = t.curves.count == 2
                    ? "\(name) 现在是 \(names) 的交点；可在右侧“变为自由点”解除"
                    : "\(name) 已附着到 \(names)，只能沿它移动；可在右侧“变为自由点”解除"
            } else {
                registerUndo(from: base, action: "移动")
            }
        case .label(_, _, _, let base): registerUndo(from: base, action: "移动标注")
        case .slider(_, let base): registerUndo(from: base, action: "调整滑块")
        case .imageCorner(_, _, let base): registerUndo(from: base, action: "缩放图片")
        case .solidHandle(_, _, _, let base):
            status.smartHint = nil
            if document.sketch != base { registerUndo(from: base, action: "改变立体图形") }
        case .axisEnd(_, _, _, let base): registerUndo(from: base, action: "调整坐标轴范围")
        case .inverse(_, _, let base, _): registerUndo(from: base, action: "移动")
        case .extend(_, _, _, let base, let made):
            if let m = made, document.sketch.contains(m.point) {
                registerUndo(from: base, action: "延长线段")
                selection = [m.point]
            } else {
                status.message = nil
            }
        case .inkDraw:
            if var stroke = activeInk {
                activeInk = nil
                let w = viewport.toWorld(p)
                if stroke.points.last.map({ viewport.toScreen($0).distance(to: p) >= 0.5 }) ?? true {
                    stroke.points.append(w)
                }
                let tol = 0.6 / max(viewport.scale, 1e-9)
                var pts = InkSpec.simplify(stroke.points, tolerance: tol)
                if pts.count == 2, pts[0].distance(to: pts[1]) <= tol {
                    pts = [pts[0]]
                }
                if !pts.isEmpty {
                    let spec = InkSpec(points: pts, highlighter: stroke.highlighter)
                    perform(stroke.highlighter ? "荧光笔批注" : "手写批注") {
                        $0.add(.ink(spec), style: stroke.style, label: LabelSpec(visible: false))
                    }
                }
            }
        case .inkErase(_, let base, let erased):
            if erased > 0 { registerUndo(from: base, action: "擦除手写批注") }
        case .buttonPress(let id, _, _, let base, let dragging):
            pressedButton = nil
            if dragging {
                registerUndo(from: base, action: "移动按钮")
            } else if let obj = sketch[id] {
                let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(id), viewport: viewport)
                if rect.insetBy(dx: -4, dy: -4).contains(p) {
                    drag = .none
                    triggerButton(id)
                }
            }
        default: break
        }
        drag = .none
        attach = nil
        marquee = nil
        guides = (nil, nil)
        lastSnapKey = nil
        refreshSmart()
        objectWillChange.send()
    }

    func mouseMoved(to p: CGPoint?) {
        mouseScreen = p
        guard let p else {
            hover = nil
            status.coordinate = nil
            smart = nil
            status.smartHint = nil
            return
        }
        status.coordinate = viewport.toWorld(p)
        let kinds = tool.hoverKinds
        var h: UUID?
        if kinds?.isEmpty != true {
            h = hitTest(p, kinds: kinds)
            if h == nil && tool == .select { h = hitLabel(p) }
        }
        if h != hover { hover = h }
        updateFillPreview(at: p)
        updateTrimPreview(at: p)
        refreshSmart()
        if !pending.isEmpty { objectWillChange.send() }   // 刷新构造预览
        if tool == .ink && prefs.inkMode == .eraser { canvasChanged.send() }
    }

    /// 框选：框内的点 / 文本，所有父对象都被选中的对象，以及整个落在框里的图形。
    /// 最后一条用于没有父对象的图形（函数图像、参数曲线、方程画的圆锥曲线、立体图形、滑块），
    /// 和父对象被隐藏的图形。
    func objects(in rect: CGRect) -> Set<UUID> {
        let vp = viewport, g = geometry
        let lo = vp.toWorld(CGPoint(x: rect.minX, y: rect.minY)), hi = vp.toWorld(CGPoint(x: rect.maxX, y: rect.maxY))
        var result = Set<UUID>()
        for obj in sketch.objects where !obj.hidden || showHidden {
            if case .axisLine = obj.definition { continue }
            if obj.kind == .ink && !showInk { continue }
            guard let geo = g[obj.id] else { continue }
            if case .axes = geo {
                if case .axes(let spec) = obj.definition, let plan = AxesPlan.make(spec, style: obj.style, viewport: vp),
                   Self.encloses(rect, axes: plan, canvas: CGRect(origin: .zero, size: vp.size)) { result.insert(obj.id) }
                continue
            }
            if case .slider(let sg) = geo {
                let (p0, len) = SketchRenderer.sliderTrack(sg, vp)
                if rect.contains(p0), rect.contains(CGPoint(x: p0.x + len, y: p0.y)) { result.insert(obj.id) }
                continue
            }
            if case .button = geo {
                let r = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(obj.id), viewport: vp)
                if rect.contains(r) { result.insert(obj.id) }
                continue
            }
            let byParents = !obj.parents.isEmpty && obj.kind != .point && obj.parents.allSatisfy(result.contains)
            if byParents || Marquee.encloses(geo, lo: lo, hi: hi, viewLo: vp.worldMin, viewHi: vp.worldMax) {
                result.insert(obj.id)
            }
        }
        return result
    }

    /// 框住坐标轴：有限的两条轴线都在框里；无限延伸的框不全，看得见的部分有一半以上在框里就算（和函数图像一样）
    private static func encloses(_ rect: CGRect, axes plan: AxesPlan, canvas: CGRect) -> Bool {
        // 极坐标纸按可见外圆框选，不要求框住伸出去的箭头、角度和轴名。
        if let (o, r) = plan.circles.last {
            let dx = max(0, canvas.minX - o.x, o.x - canvas.maxX)
            let dy = max(0, canvas.minY - o.y, o.y - canvas.maxY)
            guard hypot(dx, dy) < r else { return false }
            let w = sqrt(r * r - dy * dy), h = sqrt(r * r - dx * dx)
            let visible = CGRect(x: o.x - w, y: o.y - h, width: 2 * w, height: 2 * h).intersection(canvas)
            return !visible.isEmpty && rect.insetBy(dx: -5, dy: -5).contains(visible)
        }
        guard !plan.axes.isEmpty else { return false }
        if plan.frame != nil { return plan.axes.allSatisfy { rect.contains($0.a) && rect.contains($0.b) } }
        let box = LabelLayout.Box(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height)
        let total = plan.axes.reduce(0) { $0 + Double($1.a.distance(to: $1.b)) }
        return plan.axes.reduce(0) { $0 + box.length(of: $1.a.vec, $1.b.vec) } >= total * 0.5
    }

    var isDragging: Bool {
        if case .none = drag { return false }
        return true
    }

    // MARK: - 构造预览 / 框选框

    func drawOverlay(in ctx: CGContext) {
        let vp = viewport
        // 追踪痕迹
        for (id, pts) in traces where pts.count >= 2 {
            let color = sketch[id]?.style.color ?? .blue
            ctx.saveGState()
            ctx.setStrokeColor(color.withAlpha(0.55))
            ctx.setLineWidth(1.8)
            ctx.setLineJoin(.round)
            ctx.addLines(between: pts.map { vp.toScreen($0) })
            ctx.strokePath()
            ctx.restoreGState()
        }
        // 修剪：鼠标下面要删掉的那段（红色虚线）
        if tool == .trim, let pts = trimPreview, pts.count >= 2 {
            ctx.saveGState()
            ctx.addLines(between: pts.map { vp.toScreen($0) })
            ctx.setStrokeColor(RGBA(0.9, 0.2, 0.2).withAlpha(0.85))
            ctx.setLineWidth(3)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.strokePath()
            ctx.restoreGState()
        }
        // 填充工具：鼠标下面那块区域
        if tool == .fill, let loops = fillPreview {
            let path = CGMutablePath()
            for l in loops { path.addLines(between: l.map { vp.toScreen($0) }); path.closeSubpath() }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(SketchRenderer.accent.withAlpha(0.16))
            ctx.fillPath(using: .evenOdd)
            ctx.addPath(path)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.7))
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let r = marquee {
            ctx.setFillColor(SketchRenderer.accent.withAlpha(0.08))
            ctx.fill(r)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.6))
            ctx.setLineWidth(1)
            ctx.stroke(r)
        }
        if guides.x != nil || guides.y != nil {
            ctx.saveGState()
            ctx.setStrokeColor(RGBA(0.95, 0.35, 0.55).withAlpha(0.85))
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            if let x = guides.x {
                let sx = vp.toScreen(Vec2(x, 0)).x
                ctx.move(to: CGPoint(x: sx, y: 0)); ctx.addLine(to: CGPoint(x: sx, y: vp.size.height))
            }
            if let y = guides.y {
                let sy = vp.toScreen(Vec2(0, y)).y
                ctx.move(to: CGPoint(x: 0, y: sy)); ctx.addLine(to: CGPoint(x: vp.size.width, y: sy))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        for p in axisHandles().map(\.handle.point) + imageCorners().map(\.point) {
            let r = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
            ctx.setFillColor(.white)
            ctx.fillEllipse(in: r)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: r)
        }
        for h in visibleSolidHandles() {
            let p = vp.toScreen(h.at)
            let r = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            ctx.setFillColor(.white)
            ctx.fill(r)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(r)
        }
        if let (s, ids) = rotationPreview {
            var only = s
            for i in only.objects.indices where !ids.contains(only.objects[i].id) { only.objects[i].hidden = true }
            ctx.saveGState()
            ctx.setAlpha(0.6)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            SketchRenderer(sketch: only, geometry: Solver.solve(only).geometry, viewport: vp, selection: ids).draw(in: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        if let r = rotating, let c = geometry[r.center]?.asPoint {
            let q = vp.toScreen(c)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: q.x - 9, y: q.y - 9, width: 18, height: 18))
            if r.start != nil, let m = mouseScreen {
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.move(to: q); ctx.addLine(to: m); ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
        // 正在书写的手写批注预览
        if let stroke = activeInk {
            SketchRenderer.drawInk(points: stroke.points, highlighter: stroke.highlighter, style: stroke.style,
                                   viewport: vp, selected: false, hovered: false, in: ctx)
        }
        // 橡皮擦光标圆环
        if tool == .ink, prefs.inkMode == .eraser, showInk, let m = mouseScreen {
            let r: CGFloat = 9
            ctx.saveGState()
            ctx.setStrokeColor(RGBA(0.4, 0.4, 0.45, 0.85).cgColor)
            ctx.setFillColor(RGBA(1, 1, 1, 0.4).cgColor)
            ctx.setLineWidth(1.2)
            let rect = CGRect(x: m.x - r, y: m.y - r, width: 2 * r, height: 2 * r)
            ctx.fillEllipse(in: rect)
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()
        }
        if let r = smart { drawSmart(r, in: ctx) }
        if tool == .iterate, let draft = iterationDraft { drawIterationOverlay(draft, in: ctx) }
        guard !pending.isEmpty, let m = mouseScreen else { return }
        let mw = smart?.point ?? vp.toWorld(m)
        let g = geometry
        let pts = pending.compactMap { g[$0]?.asPoint }
        ctx.saveGState()
        ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.8))
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        func strokeLine(_ l: LineGeom) {
            if let (a, b) = l.clipped(to: vp.worldMin, vp.worldMax) {
                ctx.move(to: vp.toScreen(a)); ctx.addLine(to: vp.toScreen(b)); ctx.strokePath()
            }
        }
        switch tool {
        case .segment, .line, .ray, .vector:
            if let a = pts.first, a != mw {
                strokeLine(LineGeom(p: a, q: mw, kind: tool == .ray ? .ray : tool == .line ? .line : .segment))
            }
        case .circle:
            if let c = pts.first {
                let r = c.distance(to: mw) * vp.scale, sc = vp.toScreen(c)
                ctx.strokeEllipse(in: CGRect(x: sc.x - r, y: sc.y - r, width: 2 * r, height: 2 * r))
            }
        case .circle3:
            if pts.count == 2, let (c, r) = GeoMath.circumcircle(pts[0], pts[1], mw) {
                let sr = r * vp.scale, sc = vp.toScreen(c)
                ctx.strokeEllipse(in: CGRect(x: sc.x - sr, y: sc.y - sr, width: 2 * sr, height: 2 * sr))
            } else if let a = pts.first {
                strokeLine(LineGeom(p: a, q: mw, kind: .segment))
            }
        case .polygon, .angleBisector, .midpoint, .perpBisector:
            let all = (pts + [mw]).map { vp.toScreen($0) }
            ctx.addLines(between: all)
            ctx.strokePath()
        case .perpendicular, .parallel:
            if let lid = pending.first(where: { sketch[$0]?.kind == .line }), let l = g[lid]?.asLine {
                let d = tool == .perpendicular ? l.direction.normalized.perp : l.direction.normalized
                strokeLine(LineGeom(p: mw, q: mw + d, kind: .line))
            }
        default:
            break
        }
        ctx.restoreGState()
    }

    /// 智能吸附的预览：相关的线、吸到的位置、提示文字
    private func drawSmart(_ r: SmartSnap.Result, in ctx: CGContext) {
        let vp = viewport, color = RGBA(0.95, 0.35, 0.55)
        ctx.saveGState()
        ctx.setStrokeColor(color.withAlpha(0.85))
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        for l in r.guides {
            if let (a, b) = l.clipped(to: vp.worldMin, vp.worldMax) { ctx.move(to: vp.toScreen(a)); ctx.addLine(to: vp.toScreen(b)) }
        }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // 三角形的各个心
        for m in r.markers where m.point != r.point {
            let q = vp.toScreen(m.point), k: CGFloat = m.label.isEmpty ? 2 : 3.5
            ctx.setFillColor(m.label.isEmpty ? color.withAlpha(0.45) : CGColor.white)
            ctx.setLineWidth(1.4)
            let dot = CGRect(x: q.x - k, y: q.y - k, width: 2 * k, height: 2 * k)
            ctx.fillEllipse(in: dot)
            if !m.label.isEmpty {
                ctx.strokeEllipse(in: dot)
                NSAttributedString(string: m.label, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: color.nsColor])
                    .draw(at: CGPoint(x: q.x + 5, y: q.y - 14))
            }
        }
        let c = vp.toScreen(r.point)
        ctx.setFillColor(.white)
        ctx.fillEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        // 圆工具：先画出将要作的圆
        if makesCircle(r), case .center(let kind, let a, let b, _) = r.recipe, let pa = geometry[a]?.asPoint, let pb = geometry[b]?.asPoint {
            let R = (kind == .incenter ? LineGeom(p: pa, q: pb, kind: .line).distance(to: r.point) : pa.distance(to: r.point)) * vp.scale
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.strokeEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
        }
        ctx.restoreGState()
        let text = NSAttributedString(string: r.hint, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let size = text.size()
        var box = CGRect(x: c.x + 12, y: c.y + 12, width: size.width + 10, height: size.height + 4)
        if box.maxX > vp.size.width { box.origin.x = c.x - 12 - box.width }
        if box.maxY > vp.size.height { box.origin.y = c.y - 12 - box.height }
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.setFillColor(color.withAlpha(0.95))
        ctx.fillPath()
        text.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2))
    }

    // MARK: - 编辑操作

    // MARK: - 多边形的边

    /// 多边形的边：端点为相邻顶点的线段
    func edges(ofPolygon id: UUID) -> [UUID] {
        guard case .polygon(let pts)? = sketch[id]?.definition, pts.count >= 2 else { return [] }
        var pairs = Set<Set<UUID>>()
        for i in pts.indices { pairs.insert([pts[i], pts[(i + 1) % pts.count]]) }
        return sketch.objects.compactMap { o in
            if case .lineThrough(let a, let b, .segment) = o.definition, pairs.contains([a, b]) { return o.id }
            return nil
        }
    }

    /// 画布上需要高亮的对象：所选对象、构造中的输入、所选多边形的边
    var highlighted: Set<UUID> {
        var h = selection.union(pending).union(transformSources)
        if let d = iterationDraft {
            h.formUnion(d.sources)
            h.formUnion(d.currentTargets)
        }
        if let a = attach { h.formUnion(a.target.curves) }
        if let m = smart { h.formUnion(m.sources) }
        for o in selectedObjects where o.kind == .polygon { h.formUnion(edges(ofPolygon: o.id)) }
        return h
    }

    /// 用多边形工具画出的多边形：自身不描边，边由独立线段负责
    func hasOwnEdges(_ o: GeoObject) -> Bool {
        o.kind == .polygon && o.style.lineWidth <= 0 && !edges(ofPolygon: o.id).isEmpty
    }

    /// 修改样式时实际作用的对象：所选对象 + 所选多边形的边。
    /// stroke 为 true（线宽、线型）时，跳过自身不描边的多边形，只改它的边。
    func styleTargets(stroke: Bool) -> [UUID] {
        var out: [UUID] = []
        for o in selectedObjects {
            if o.kind == .polygon {
                if !(stroke && hasOwnEdges(o)) { out.append(o.id) }
                out += edges(ofPolygon: o.id)
            } else {
                out.append(o.id)
            }
        }
        var seen = Set<UUID>()
        return out.filter { seen.insert($0).inserted }
    }

    func styleBinding<T: Equatable>(_ kp: WritableKeyPath<Style, T>, fallback: T, action: String,
                                    stroke: Bool, coalesce: Bool = true) -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard let self, let id = self.styleTargets(stroke: stroke).first,
                      let o = self.sketch[id] else { return fallback }
                return o.style[keyPath: kp]
            },
            set: { [weak self] v in
                guard let self else { return }
                self.edit(Set(self.styleTargets(stroke: stroke)), action: action, coalesce: coalesce) {
                    $0.style[keyPath: kp] = v
                }
            }
        )
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        // 删除多边形时连同它的边一起删除
        var ids = selection
        for o in selectedObjects where hasOwnEdges(o) { ids.formUnion(edges(ofPolygon: o.id)) }
        if prefs.deleteKeepsChildren {
            let g = geometry
            var kept = 0
            perform("删除") { s in
                let n = s.descendants(of: ids).filter { s[$0]?.kind != .button }.count
                let gone = s.removeKeepingChildren(ids, geometry: g)
                kept = n - gone.subtracting(ids).count
            }
            if kept > 0 { status.message = "已删除；\(kept) 个子对象留在原处" }
        } else {
            perform("删除") { $0.remove(ids) }
        }
        selection = []
        pruneButtonRuntimeState()
    }

    func selectAll() {
        selection = Set(sketch.objects.filter {
            if case .axisLine = $0.definition { return false }
            if $0.kind == .ink && !showInk { return false }
            return !$0.hidden   // 坐标轴也选上
        }.map(\.id))
    }

    // MARK: - 手写批注

    var hasInk: Bool { sketch.objects.contains { $0.kind == .ink } }

    func toggleShowInk() {
        showInk.toggle()
        if !showInk {
            selection = selection.filter { sketch[$0]?.kind != .ink }
            if let h = hover, sketch[h]?.kind == .ink { hover = nil }
        }
    }

    func clearAllInk() {
        let ids = Set(sketch.objects.filter { $0.kind == .ink }.map(\.id))
        guard !ids.isEmpty else { status.message = "没有可清除的手写批注"; return }
        perform("清除所有手写批注") { $0.remove(ids) }
        selection.subtract(ids)
        status.message = "已清除全部手写批注（\(ids.count) 笔），⌘Z 撤销"
    }

    /// 橡皮擦拖过屏幕线段 a→b 时删除碰到的笔迹（整笔删除），返回本次删掉的笔数
    @discardableResult
    private func eraseInk(from a: CGPoint, to b: CGPoint) -> Int {
        let vp = viewport, g = geometry
        let sa = a.vec, sb = b.vec
        var hitIDs = Set<UUID>()
        for obj in sketch.objects where obj.kind == .ink && !obj.locked && (!obj.hidden || showHidden) {
            guard case .ink(let pts)? = g[obj.id], !pts.isEmpty else { continue }
            let hl: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
            let tol = max(8.0, SketchRenderer.inkStrokeWidth(obj.style, highlighter: hl) / 2 + 4.0)
            if Self.inkIntersectsSegment(pts, a: sa, b: sb, tolerance: tol, vp: vp) {
                hitIDs.insert(obj.id)
            }
        }
        guard !hitIDs.isEmpty else { return 0 }
        var s = document.sketch
        s.remove(hitIDs)
        document.sketch = s
        selection.subtract(hitIDs)
        return hitIDs.count
    }

    /// 屏幕点 p 到笔迹点列的最小距离（屏幕点）
    static func inkScreenDistance(_ pts: [Vec2], to p: CGPoint, _ vp: Viewport) -> Double? {
        guard !pts.isEmpty else { return nil }
        let sp = pts.map { vp.toScreen($0).vec }
        if sp.count == 1 { return sp[0].distance(to: p.vec) }
        var dmin = Double.infinity
        for i in 1..<sp.count {
            let e = LineGeom(p: sp[i - 1], q: sp[i], kind: .segment)
            dmin = min(dmin, e.distance(to: p.vec))
        }
        return dmin
    }

    /// 笔迹与屏幕线段 a–b 的距离是否在容差内
    static func inkIntersectsSegment(_ pts: [Vec2], a: Vec2, b: Vec2, tolerance: Double, vp: Viewport) -> Bool {
        let sp = pts.map { vp.toScreen($0).vec }
        if sp.count == 1 {
            let d = a.distance(to: b) < 1e-9 ? sp[0].distance(to: a) : LineGeom(p: a, q: b, kind: .segment).distance(to: sp[0])
            return d <= tolerance
        }
        for i in 1..<sp.count {
            if segmentDistance(a, b, sp[i - 1], sp[i]) <= tolerance { return true }
        }
        return false
    }

    /// 两条平面线段 ab 与 cd 之间的最短距离
    static func segmentDistance(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Double {
        let ab = LineGeom(p: a, q: b, kind: .segment)
        let cd = LineGeom(p: c, q: d, kind: .segment)
        if GeoMath.lineLine(ab, cd) != nil { return 0 }
        return min(ab.distance(to: c), ab.distance(to: d), cd.distance(to: a), cd.distance(to: b))
    }

    func nudge(by d: CGSize) {
        let handles = sketch.freeHandles(for: selection.filter { sketch[$0]?.locked == false })
        guard !handles.isEmpty else { return }
        let delta = Vec2(d.width, d.height) / sketch.view.scale
        edit(handles, action: "移动", coalesce: true) { $0.definition = $0.definition.translated(by: delta) }
    }

    func insertTemplate(_ t: SketchTemplate) {
        cancelSession()
        tool = .select
        // 只有坐标系的模板（坐标系、网格、极坐标系、数轴），画板上已经有坐标系：换掉原来坐标系的样子，不叠第二个
        if let spec = t.objects.compactMap({ o -> AxesSpec? in if case .axes(let s) = o.definition { return s }; return nil }).first,
           t.objects.allSatisfy({ if case .axes = $0.definition { return true }; if case .axisLine = $0.definition { return true }; return false }),
           let old = sketch.objects.first(where: { $0.kind == .axes }) {
            perform("插入模板") { s in
                guard case .axes(let o)? = s[old.id]?.definition else { return }
                var n = spec
                (n.xFinite, n.yFinite, n.xMin, n.xMax, n.yMin, n.yMax) = (o.xFinite, o.yFinite, o.xMin, o.xMax, o.yMin, o.yMax)
                s[old.id]?.definition = .axes(n)
                s[old.id]?.hidden = false
            }
            selection = [old.id]
            status.message = "已把坐标系换成“\(t.name)”"
            return
        }
        let wasEmpty = sketch.objects.isEmpty
        let hasAxes = t.objects.contains { $0.kind == .axes }
        var delta: Vec2?
        // 画板上已有内容时，把不含坐标轴的模板放到当前视图中央
        if !wasEmpty, !hasAxes {
            let ts = t.asSketch
            if let fit = SketchRenderer.fittingView(for: ts, geometry: Solver.evaluate(ts), size: viewSize) {
                delta = sketch.view.center - fit.center
            }
        }
        var newIds: [UUID] = []
        keepsOwnLabels = true
        defer { keepsOwnLabels = false }
        let finite = prefs.axesFinite
        perform("插入模板") { s in
            newIds = s.insert(t.objects)
            if finite {
                for id in newIds {
                    if case .axes(var spec)? = s[id]?.definition { (spec.xFinite, spec.yFinite) = (true, true); s[id]?.definition = .axes(spec) }
                }
            }
            if prefs.solidKeepsShape {
                for id in newIds { if case .solid(var spec)? = s[id]?.definition { spec.keepShape = true; s[id]?.definition = .solid(spec) } }
            }
            if wasEmpty, let v = t.view { s.view = v }
            if let delta {
                for id in s.freeHandles(for: Set(newIds)) {
                    if let d = s[id]?.definition { s[id]?.definition = d.translated(by: delta) }
                }
            }
        }
        selection = Set(newIds.filter { sketch[$0]?.kind != .axes })
    }

    // MARK: - 变换

    private func applyTransform(_ spec: TransformSpec) {
        let created = document.sketch.applyTransform(transformSources, spec)
        finishSession(tool.title, created: nil)
        selection = Set(created)
        transformSources = []
        status.message = created.isEmpty ? "没有可以变换的对象" : "已生成\(tool.title)后的图形（\(created.count) 个对象）"
    }

    /// 旋转 / 位似：输入角度或位似比后生成像。旋转可以不保留原图形、自动标出旋转角
    func commitTransformParam(rotate: Bool, sources: [UUID], center: UUID, value: String) {
        if rotate, !prefs.rotateKeepsOriginal {
            rotateInPlace(Set(sources), center: center, value: value)
        } else {
            let spec: TransformSpec = rotate ? .rotate(center: center, angle: value) : .dilate(center: center, factor: value)
            var created: [UUID] = []
            perform(rotate ? "旋转" : "位似") { s in
                created = s.applyTransform(Set(sources), spec)
                if rotate, prefs.rotateMarksAngle, !created.isEmpty { markRotation(Set(sources), spec, center: center, value: value, in: &s) }
            }
            selection = Set(created)
        }
        transformSources = []
        if rotate, tool == .rotate { tool = .select }
    }

    private func rotateInPlace(_ ids: Set<UUID>, center: UUID, value: String) {
        guard let c = geometry[center]?.asPoint, let e = try? ExprParser.parse(value),
              let deg = try? e.evaluate(EvalContext(variables: solved.variables)), deg.isFinite else { return }
        var left = Set<UUID>(), now = ids
        perform("旋转") { s in
            left = s.rotateInPlace(ids, about: c, radians: deg * .pi / 180)
            // 函数图像这类没有可动的点：作出转过之后的像，把原来的藏起来
            let images = left.filter { s[$0]?.kind == .function || s[$0]?.kind == .conic }
            let made = images.isEmpty ? [] : s.applyTransform(images, .rotate(center: center, angle: value))
            if !made.isEmpty {
                for id in images { s[id]?.hidden = true }
                now = ids.subtracting(images).union(made)
            }
        }
        selection = now
        status.message = "已旋转 \(AxesLayoutFormat.format(deg, decimals: 1))°"
    }

    /// 在中心处标出旋转角：取所选图形上的一个点和它的像
    private func markRotation(_ sources: Set<UUID>, _ spec: TransformSpec, center: UUID, value: String, in s: inout Sketch) {
        let g = geometry
        guard let c = g[center]?.asPoint else { return }
        let vars = solved.variables
        let number = (try? ExprParser.parse(value)).flatMap { try? $0.evaluate(EvalContext(variables: vars)) }
        if let n = number, abs(n) >= 180 || n == 0 { return }   // 角标记画不出平角以上的角
        let points = s.objects.filter { sources.contains($0.id) || s.ancestors(of: sources).contains($0.id) }
            .filter { $0.kind == .point && $0.id != center && (g[$0.id]?.asPoint?.distance(to: c) ?? 0) > 1e-9 }
        guard let a = points.first(where: { sources.contains($0.id) }) ?? points.first else { return }
        let def = Definition.transformed(source: a.id, transform: spec, kind: .point)
        let image = s.objects.first { $0.definition == def }?.id ?? {
            let used = Set(s.objects.map(\.name))
            var i = 1
            while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
            return s.add(def, name: "\(SmartSnap.helperPrefix)\(i)", label: LabelSpec(visible: false), hidden: true)
        }()
        let plain = Double(value.trimmingCharacters(in: .whitespaces)) != nil
        let text = plain ? "\(AxesLayoutFormat.format(abs(number ?? 0), decimals: 1))^\\circ" : "{{abs(\(value)):0}}^\\circ"
        s.add(.angleMark(a: a.id, vertex: center, c: image, radius: 24),
              label: LabelSpec(text: text, visible: true, offset: .zero, fontSize: 14, auto: prefs.labelAuto))
    }

    // MARK: 拖动旋转

    struct DragRotation: Equatable {
        var sources: Set<UUID>
        var center: UUID
        /// 按下时鼠标的方向；还没按下时为 nil
        var start: Double?
        var degrees = 0.0
    }
    @Published private(set) var rotating: DragRotation?

    func beginDragRotation(sources: [UUID], center: UUID) {
        tool = .select
        shownDegrees = 0
        rotating = DragRotation(sources: Set(sources), center: center)
        selection = Set(sources)
    }

    func cancelDragRotation() {
        rotating = nil
        status.smartHint = nil
    }

    private func direction(from center: UUID, to p: CGPoint) -> Double? {
        guard let c = geometry[center]?.asPoint else { return nil }
        let d = viewport.toWorld(p) - c
        return d.length * viewport.scale > 4 ? atan2(d.y, d.x) : nil
    }

    private func updateDragRotation(to p: CGPoint) {
        guard var r = rotating, let t = direction(from: r.center, to: p) else { return }
        guard let start = r.start else { r.start = t; rotating = r; return }
        var d = (t - start) * 180 / .pi - r.degrees
        d -= (d / 360).rounded() * 360                       // 连续转，可以超过一圈
        var deg = r.degrees + d
        r.degrees = deg
        rotating = r
        if !snapPaused {
            let near = (deg / 15).rounded() * 15
            if abs(near - deg) < 3 { deg = near }
        }
        shownDegrees = (deg * 10).rounded() / 10
        status.smartHint = "旋转 \(AxesLayoutFormat.format(shownDegrees, decimals: 1))°，松手确定（按住 \(prefs.pauseKey.name) 不吸附到 15° 的倍数，Esc 取消）"
    }
    private(set) var shownDegrees = 0.0

    private func finishDragRotation() {
        guard let r = rotating else { return }
        rotating = nil
        status.smartHint = nil
        guard r.start != nil, shownDegrees != 0 else { return }
        commitTransformParam(rotate: true, sources: Array(r.sources), center: r.center, value: AxesLayoutFormat.format(shownDegrees, decimals: 1))
    }

    /// 拖动旋转的预览：转过之后的图形
    var rotationPreview: (sketch: Sketch, ids: Set<UUID>)? {
        guard let r = rotating, r.start != nil, shownDegrees != 0 else { return nil }
        var s = sketch
        let ids = s.applyTransform(r.sources, .rotate(center: r.center, angle: "\(shownDegrees)"))
        return ids.isEmpty ? nil : (s, Set(ids))
    }

    // MARK: - n 等分点

    /// 所选的可以等分的对象：一条线段、圆弧、圆，或两个点
    var divideTarget: DivideTarget? {
        let objs = selectedObjects
        if objs.count == 2, objs.allSatisfy({ $0.kind == .point }) { return .points(objs[0].id, objs[1].id) }
        return objs.count == 1 ? divideTarget(of: objs[0]) : nil
    }

    func divideTarget(of o: GeoObject) -> DivideTarget? {
        switch geometry[o.id] {
        case .line(let l)? where l.kind.isFinite:
            if case .lineThrough(let a, let b, _) = o.definition { return .points(a, b) }
            return .curve(o.id)
        case .arc?, .circle?: return .curve(o.id)
        default: return nil
        }
    }

    func isCircle(_ t: DivideTarget) -> Bool {
        if case .curve(let id) = t, case .circle? = geometry[id] { return true }
        return false
    }

    /// only：只作第几个；nil 为全部
    func divide(_ t: DivideTarget, into n: Int, only: Int? = nil) {
        guard n >= 2, n <= 200 else { return }
        var defs: [Definition] = []
        switch t {
        case .points(let a, let b):
            defs = (1..<n).map { n == 2 ? .midpoint(a: a, b: b) : .divisionPoint(a: a, b: b, n: n, index: $0) }
        case .curve(let id):
            var from: UUID?
            switch sketch[id]?.definition {
            case .circle(_, let p)?: from = p
            case .circle3(let a, _, _)?: from = a
            default: break
            }
            // 圆：起点已经有点了就不重复作
            let first = isCircle(t) ? (from == nil ? 0 : 1) : 1
            defs = (first..<n).map { .curveDivision(curve: id, n: n, index: $0, from: from) }
        }
        if let k = only {
            defs = defs.filter {
                switch $0 {
                case .divisionPoint(_, _, _, let i), .curveDivision(_, _, let i, _): return i == k
                default: return k == 1
                }
            }
        }
        var ids: [UUID] = []
        perform("\(n) 等分点") { s in
            for d in defs { ids.append(s.objects.first { $0.definition == d && !$0.hidden }?.id ?? s.add(d)) }
        }
        selection = Set(ids)
        status.message = ids.isEmpty ? "没有第 \(only ?? 0) 个等分点" : "已作 \(ids.count) 个 \(n) 等分点"
    }

    // MARK: - 挖空填充

    /// 所选里能参与填充的封闭图形
    var closedSelection: [GeoObject] { Sketch.closedShapes(selectedObjects, geometry) }

    /// 所选线段围成的图形（已经选中的多边形不重复算）
    var loopSelection: [[UUID]] {
        let drawn = selectedObjects.compactMap { o -> Set<UUID>? in if case .polygon(let p) = o.definition { return Set(p) }; return nil }
        return Sketch.segmentLoops(selectedObjects, geometry).filter { !drawn.contains(Set($0)) }
    }
    var fillableCount: Int { closedSelection.count + loopSelection.count }

    /// 参加填充的图形；线段围成的先补成隐藏的多边形
    private func fillShapes(in s: inout Sketch) -> [GeoObject] {
        let ids = closedSelection.map(\.id) + loopSelection.map { loop in
            let edge = selectedObjects.first { if case .lineThrough(let a, let b, .segment) = $0.definition { return loop.contains(a) && loop.contains(b) }; return false }
            return s.polygonHelper(loop, style: Style(color: edge?.style.color ?? .ink, lineWidth: 1.5, fillOpacity: 0))
        }
        return Sketch.outerFirst(ids.compactMap { s[$0] }, Solver.evaluate(s))
    }

    /// 两个图形互相没有包含时，两个方向都可以挖：返回“大的 挖去 小的”“小的 挖去 大的”
    var fillHolesTitles: (String, String)? {
        guard fillableCount == 2 else { return nil }
        var s = sketch
        let shapes = fillShapes(in: &s), g = Solver.evaluate(s)
        guard shapes.count == 2, let a = g[shapes[0].id].flatMap(FillGeom.loop), let b = g[shapes[1].id].flatMap(FillGeom.loop) else { return nil }
        let rest = FillGeom(op: .difference, loops: [b, a]).area
        guard rest > 1e-3 * FillGeom(op: .intersection, loops: [b]).area else { return nil }
        let x = s.shapeName(shapes[0].id), y = s.shapeName(shapes[1].id)
        return ("挖空填充：\(x) 挖去 \(y)", "挖空填充：\(y) 挖去 \(x)")
    }

    /// 挖空：最大的图形里挖掉其余的（reversed：两个图形时反过来）；公共部分：全部图形重叠的地方。
    /// 挖空时去掉这些图形自己的填充，否则挖掉的地方还有颜色
    func fill(_ op: FillOp, reversed: Bool = false) {
        guard fillableCount >= 2 else {
            status.message = "先选中至少两个封闭图形（多边形、圆、椭圆、扇形、封闭的参数曲线，或首尾相接的线段）"
            return
        }
        var trial = sketch
        var order = fillShapes(in: &trial)
        if reversed { order.reverse() }
        let g = Solver.evaluate(trial)
        guard FillGeom(op: op, loops: order.compactMap { g[$0.id].flatMap(FillGeom.loop) }).area > 1e-9 else {
            status.message = op == .difference ? "挖完什么都不剩：\(trial.shapeName(order[0].id)) 整个被盖住了" : "这些图形没有公共部分"
            return
        }
        var id: UUID?
        var name = ""
        perform(op.title) { s in
            var shapes = fillShapes(in: &s)
            if reversed { shapes.reverse() }
            if op == .difference {
                for o in shapes { s[o.id]?.style.fillOpacity = 0 }
            }
            name = s.shapeName(shapes[0].id)
            id = s.add(.fillArea(op: op, shapes: shapes.map(\.id)), style: Style(color: shapes[0].style.color, lineWidth: 0, fillOpacity: 0.3),
                       label: LabelSpec(visible: false))
        }
        if let id { selection = [id] }
        status.message = op == .difference ? "已填充 \(name) 挖去其余图形后的部分；颜色和透明度在右侧或右键里改" : "已填充公共部分；颜色和透明度在右侧或右键里改"
    }

    // MARK: - 极坐标

    /// 定长线段。没给方向：和 GeoGebra 一样，终点在以起点为圆心、长度为半径的（隐藏）圆上，拖动时绕起点转动、长度不变；
    /// 给了方向（度，表达式）：终点用极坐标定在起点的这个方向上，长度、方向都固定（跟着起点走）
    func commitFixedSegment(start a: UUID, length: String, direction: String?) {
        var seg: UUID?
        let dir = direction?.trimmingCharacters(in: .whitespaces)
        perform("定长线段") { s in
            let b: UUID
            if let dir, !dir.isEmpty {
                b = s.add(.polarPoint(origin: a, r: length, angle: dir))
            } else {
                let c = s.add(.circleRadius(center: a, radius: length), hidden: true)
                b = s.add(.pointOnCircle(circle: c, angle: 0))
            }
            seg = s.add(.lineThrough(a: a, b: b, kind: .segment))
        }
        if let seg { selection = [seg] }
    }

    /// 改极坐标点的长度 / 方向（表达式）
    func editPolarPoint(_ id: UUID, r: String?, angle: String?) {
        guard r.map(evaluates) ?? true, angle.map(evaluates) ?? true else { return }
        edit([id], action: "修改极坐标", coalesce: true) { o in
            guard case .polarPoint(let origin, let r0, let a0) = o.definition else { return }
            o.definition = .polarPoint(origin: origin, r: r ?? r0, angle: angle ?? a0)
        }
    }

    /// 自由点相对原点的极坐标 (r, θ°)
    func polarCoordinates(of id: UUID) -> (r: Double, degrees: Double)? {
        guard let p = geometry[id]?.asPoint else { return nil }
        var deg = atan2(p.y, p.x) * 180 / .pi
        if deg < 0 { deg += 360 }
        return (p.length, deg)
    }

    /// 按极坐标把自由点放到 (r cos θ, r sin θ)
    func setPolar(_ id: UUID, r: Double, degrees: Double) {
        guard r.isFinite, degrees.isFinite, case .freePoint? = sketch[id]?.definition else { return }
        let a = degrees * .pi / 180
        edit([id], action: "极坐标", coalesce: true) { $0.definition = .freePoint(x: r * cos(a), y: r * sin(a)) }
    }

    // MARK: - 坐标系按钮

    /// 有坐标系就显示 / 隐藏它，没有就插入一个（顶栏的“坐标系”按钮）
    func toggleAxes() {
        if let ax = sketch.objects.first(where: { $0.kind == .axes }) {
            let hide = !ax.hidden
            perform(hide ? "隐藏坐标系" : "显示坐标系") { s in s[ax.id]?.hidden = hide }
            status.message = hide ? "坐标系已隐藏；再点一次显示" : "坐标系已显示"
        } else if let objs = try? ConstructionScript.parse("ax = axes()") {
            insertTemplate(SketchTemplate(name: "坐标系", category: "坐标系", objects: objs, view: nil))
            status.message = "已插入坐标系；网格、刻度、范围在右侧属性里改，再点一次隐藏"
        }
    }

    var hasVisibleAxes: Bool { sketch.objects.contains { $0.kind == .axes && !$0.hidden } }

    // MARK: - 定角：弧度、用已有的角

    /// 弧度写的角度换成度的表达式（存进构造的都是度）
    static func degreesExpression(_ text: String, radians: Bool) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        return radians ? "(\(t))*180/pi" : t
    }

    /// 反过来：认出 degreesExpression 写的弧度，重新打开时还原成弧度显示
    static func splitRadians(_ s: String) -> (text: String, radians: Bool) {
        let suffix = ")*180/pi"
        guard s.hasPrefix("("), s.hasSuffix(suffix), s.count > suffix.count + 1 else { return (s, false) }
        let inner = String(s.dropFirst().dropLast(suffix.count))
        // 括号要配对：(a)*(b)*180/pi 这种不是
        var depth = 0
        for c in inner { if c == "(" { depth += 1 } else if c == ")" { depth -= 1; if depth < 0 { return (s, false) } } }
        return depth == 0 ? (inner, true) : (s, false)
    }

    /// 画板里已有的角（角标记），定角时可以直接拿来用
    struct KnownAngle: Identifiable, Hashable {
        let a: UUID, vertex: UUID, c: UUID
        let title: String
        let degrees: Double
        var id: String { "\(a)-\(vertex)-\(c)" }
    }

    func knownAngles(excluding vertex: UUID? = nil) -> [KnownAngle] {
        var out: [KnownAngle] = []
        for o in sketch.objects.reversed() where !o.hidden {
            guard case .angleMark(let a, let v, let c, _) = o.definition, let pa = geometry[a]?.asPoint,
                  let pv = geometry[v]?.asPoint, let pc = geometry[c]?.asPoint else { continue }
            let u = pa - pv, w = pc - pv
            guard u.length > 0, w.length > 0 else { continue }
            let deg = atan2(abs(u.cross(w)), u.dot(w)) * 180 / .pi
            let names = [a, v, c].map { sketch[$0]?.name ?? "?" }
            out.append(KnownAngle(a: a, vertex: v, c: c, title: "∠" + names.joined(), degrees: deg))
            if out.count >= 8 { break }
        }
        return out
    }

    /// 定角：A 绕顶点 V 转过已有的 ∠PQR，原来的角变，新角跟着变
    func commitCopiedAngle(side a: UUID, vertex v: UUID, from k: KnownAngle, clockwise: Bool) {
        var mark: UUID?
        perform("作等角") { s in
            let want = (s[a]?.name ?? "A") + "'"
            let name = s.objects.contains { $0.name == want } ? s.nextName(for: .point) : want
            let a2 = s.add(.transformed(source: a, transform: .rotateByAngle(center: v, a: k.a, vertex: k.vertex, c: k.c, clockwise: clockwise), kind: .point),
                           name: name, style: Style.default(for: .freePoint(x: 0, y: 0)))
            let hasSide = s.objects.contains {
                if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([a, v]) }
                return false
            }
            if !hasSide { s.add(.lineThrough(a: v, b: a, kind: .segment)) }
            s.add(.lineThrough(a: v, b: a2, kind: .segment))
            mark = s.add(clockwise ? .angleMark(a: a2, vertex: v, c: a, radius: 20) : .angleMark(a: a, vertex: v, c: a2, radius: 20),
                         label: LabelSpec(visible: false, offset: .zero, fontSize: 14))
        }
        if let mark {
            setAngleValueShown(mark, true)
            selection = [mark]
        }
        status.message = "已作出等于 \(k.title) 的角；拖动 \(k.title) 的点，新角跟着变"
    }

    // MARK: - 定长线段 / 圆心半径 / 正多边形

    func commitValuePrompt(_ prompt: ValuePrompt, value: String) {
        switch prompt {
        case .setLength, .setAngle:
            commitFixedValue(prompt, value: value)
        case .angle(let a, let v):
            // 定角：A 绕顶点 V 旋转得到 A′，画出边 VA′ 和角标记（显示度数）
            var mark: UUID?
            perform("定角") { s in
                let want = (s[a]?.name ?? "A") + "'"
                let name = s.objects.contains { $0.name == want } ? s.nextName(for: .point) : want
                let a2 = s.add(.transformed(source: a, transform: .rotate(center: v, angle: value), kind: .point), name: name,
                               style: Style.default(for: .freePoint(x: 0, y: 0)))
                let hasSide = s.objects.contains {
                    if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([a, v]) }
                    return false
                }
                if !hasSide { s.add(.lineThrough(a: v, b: a, kind: .segment)) }
                s.add(.lineThrough(a: v, b: a2, kind: .segment))
                mark = s.add(.angleMark(a: a, vertex: v, c: a2, radius: 20), label: LabelSpec(visible: false, offset: .zero, fontSize: 14))
            }
            if let mark {
                setAngleValueShown(mark, true)
                selection = [mark]
            }
        case .radius(let c):
            var id: UUID?
            perform("圆（圆心 + 半径）") { s in id = s.add(.circleRadius(center: c, radius: value)) }
            if let id { selection = [id] }
        case .length(let a):
            commitFixedSegment(start: a, length: value, direction: nil)
        case .sides(let a, let b):
            guard let n = Int(value.trimmingCharacters(in: .whitespaces)), n >= 3, n <= 60 else { return }
            var poly: UUID?
            perform("正\(n)边形") { s in
                var pts = [a, b]
                for k in 2..<n { pts.append(s.add(.regularVertex(a: a, b: b, n: n, index: k))) }
                var polyStyle = Style.default(for: .polygon(points: pts))
                let edgeStyle = Style(color: polyStyle.color, lineWidth: polyStyle.lineWidth)
                for i in pts.indices {
                    let p = pts[i], q = pts[(i + 1) % n]
                    let exists = s.objects.contains {
                        if case .lineThrough(let x, let y, .segment) = $0.definition { return Set([x, y]) == Set([p, q]) }
                        return false
                    }
                    if !exists { s.add(.lineThrough(a: p, b: q, kind: .segment), style: edgeStyle) }
                }
                polyStyle.lineWidth = 0
                poly = s.add(.polygon(points: pts), style: polyStyle)
            }
            if let poly { selection = [poly] }
        }
    }

    // MARK: - 输入栏

    /// 输入过的内容（↑↓ 可以翻）
    @Published var inputHistory: [String] = []

    /// 执行输入栏里的构造脚本。成功返回 true（清空输入框）
    func runInput(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        let before = Set(sketch.objects.map(\.id))
        do {
            var objs = try ConstructionScript.apply(t, to: sketch.objects)
            var s = Sketch(objects: objs)
            s.ensureAxisLines()
            objs = s.objects
            keepsOwnLabels = true
            perform("输入") { $0.objects = objs }
            keepsOwnLabels = false
            let created = Set(objs.map(\.id)).subtracting(before)
            if !created.isEmpty { selection = created }
            if inputHistory.last != t { inputHistory.append(t) }
            let bad = ConstructionScript.problems(objs).filter { p in created.contains { sketch[$0].map { p.hasPrefix($0.name + "（") } ?? false } }
            status.message = bad.isEmpty
                ? (created.isEmpty ? "已重新定义" : "已创建 " + objs.filter { created.contains($0.id) }.map(\.name).joined(separator: "、"))
                : "已执行，但这些对象此刻作不出来：" + bad.joined(separator: "；")
            return true
        } catch let e as ScriptError {
            NSSound.beep()
            status.message = "输入有误：" + e.message
            return false
        } catch {
            return false
        }
    }

    // MARK: - 三角形的心

    func commitTriangleCenters(a: UUID, b: UUID, c: UUID, choice: Set<String>, aux: Bool) {
        var created: [UUID] = []
        perform("三角形的心") { s in
            let auxStyle = Style(color: .gray, lineWidth: 1, dash: .dashed)
            let small = Style(color: .gray, pointSize: 3)
            func name(_ want: String) -> String { s.objects.contains { $0.name == want } ? s.nextName(for: .point) : want }
            /// 已有的过两点的线（任意类型），没有就建一条隐藏直线
            func sideLine(_ p: UUID, _ q: UUID) -> UUID {
                if let l = s.objects.first(where: {
                    if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([p, q]) }
                    return false
                }) { return l.id }
                return s.add(.lineThrough(a: p, b: q, kind: .line), hidden: true)
            }
            // 三条边（缺的补上）
            for (p, q) in [(a, b), (b, c), (c, a)] {
                let exists = s.objects.contains {
                    if case .lineThrough(let x, let y, let k) = $0.definition { return k.isFinite && Set([x, y]) == Set([p, q]) }
                    return false
                }
                if !exists { s.add(.lineThrough(a: p, b: q, kind: .segment)) }
            }
            // 先建各个心，让它们拿到习惯的字母 O、I、G、H（辅助点之后再建）
            let kinds = TriangleCenterKind.allCases.filter { choice.contains($0.rawValue) }
            for kind in kinds {
                created.append(s.add(.triangleCenter(a: a, b: b, c: c, kind: kind), name: name(kind.letter)))
            }
            for kind in kinds {
                if aux {
                    switch kind {
                    case .circumcenter:
                        s.add(.perpendicularBisector(a: a, b: b), style: auxStyle)
                        s.add(.perpendicularBisector(a: b, b: c), style: auxStyle)
                        s.add(.perpendicularBisector(a: c, b: a), style: auxStyle)
                    case .incenter:
                        s.add(.angleBisector(a: b, vertex: a, c: c), style: auxStyle)
                        s.add(.angleBisector(a: a, vertex: b, c: c), style: auxStyle)
                        s.add(.angleBisector(a: a, vertex: c, c: b), style: auxStyle)
                    case .centroid:
                        for (v, p, q) in [(a, b, c), (b, c, a), (c, a, b)] {
                            let m = s.add(.midpoint(a: p, b: q), style: small)
                            s.add(.lineThrough(a: v, b: m, kind: .segment), style: auxStyle)
                        }
                    case .orthocenter:
                        for (v, p, q) in [(a, b, c), (b, c, a), (c, a, b)] {
                            let side = sideLine(p, q)
                            let h = s.add(.perpendicular(line: side, point: v), hidden: true)
                            let foot = s.add(.intersection(a: h, b: side, branch: 0), style: small)
                            s.add(.lineThrough(a: v, b: foot, kind: .segment), style: auxStyle)
                        }
                    }
                }
            }
            if choice.contains("circumcircle") { created.append(s.add(.circle3(a: a, b: b, c: c), style: Style(color: .blue, lineWidth: 1.5))) }
            if choice.contains("incircle") { created.append(s.add(.incircle(a: a, b: b, c: c), style: Style(color: .blue, lineWidth: 1.5))) }
        }
        selection = Set(created)
    }

    /// 所选的三角形：恰好选中三个不共线的点，或一个三角形
    var selectedTriangle: [UUID]? {
        var ids: [UUID]
        let objs = selectedObjects
        if objs.count == 3, objs.allSatisfy({ $0.kind == .point }) {
            ids = objs.map(\.id)
        } else if objs.count == 1, case .polygon(let p)? = objs.first?.definition, p.count == 3 {
            ids = p
        } else {
            return nil
        }
        let p = ids.compactMap { geometry[$0]?.asPoint }
        guard p.count == 3 else { return nil }
        let size = max(p[0].distance(to: p[1]), p[1].distance(to: p[2]), p[2].distance(to: p[0]))
        guard abs((p[1] - p[0]).cross(p[2] - p[0])) > 1e-6 * size * size else { return nil }
        ids.sort { (sketch[$0]?.name ?? "") < (sketch[$1]?.name ?? "") }
        return ids
    }

    /// 给所选的三角形标出各个心；不补边、不画辅助线。已有的不重复作
    func markCenters(_ kinds: [TriangleCenterKind], circumcircle: Bool = false, incircle: Bool = false) {
        guard let t = selectedTriangle else { status.message = "先选中三个不共线的点，或一个三角形"; return }
        let (a, b, c) = (t[0], t[1], t[2]), same = Set(t)
        var made: [UUID] = []
        perform(kinds.count == 1 ? kinds[0].title : "三角形的心") { s in
            for k in kinds {
                let exists = s.objects.first {
                    if case .triangleCenter(let x, let y, let z, let kk) = $0.definition { return kk == k && Set([x, y, z]) == same && !$0.hidden }
                    return false
                }
                if let exists { made.append(exists.id); continue }
                let taken = s.objects.contains { $0.name == k.letter }
                made.append(s.add(.triangleCenter(a: a, b: b, c: c, kind: k), name: taken ? s.nextName(for: .point) : k.letter))
            }
            if circumcircle { made.append(s.add(.circle3(a: a, b: b, c: c), style: Style(color: .blue, lineWidth: 1.5))) }
            if incircle { made.append(s.add(.incircle(a: a, b: b, c: c), style: Style(color: .blue, lineWidth: 1.5))) }
        }
        selection = Set(made)
    }

    // MARK: - 区域

    /// 区域的默认上下限：画面中心附近相邻的两个交点（或与 x 轴的交点）；没有就取画面中间一段
    func suggestedBounds(upper: UUID, lower: UUID?) -> (String, String) {
        let lo = viewport.worldMin.x, hi = viewport.worldMax.x, mid = (lo + hi) / 2
        let fallback = (AxesLayoutFormat.format((mid - (hi - lo) / 6).rounded()), AxesLayoutFormat.format((mid + (hi - lo) / 6).rounded()))
        guard let up = geometry[upper].flatMap(FunctionFeatures.evaluator) else { return fallback }
        let low = lower.flatMap { geometry[$0].flatMap(FunctionFeatures.evaluator) }
        func d(_ x: Double) -> Double? {
            guard let a = up(x) else { return nil }
            if let low { return low(x).map { a - $0 } }
            return a
        }
        var roots: [Double] = []
        let n = 3000
        var px = lo, pv = d(lo)
        for i in 1...n {
            let x = lo + (hi - lo) * Double(i) / Double(n)
            let v = d(x)
            if let a = pv, let b = v, a * b <= 0, a != b {
                var l = px, h = x, fl = a
                for _ in 0..<60 {
                    let m = (l + h) / 2
                    guard let fm = d(m) else { break }
                    if (fm < 0) == (fl < 0) { l = m; fl = fm } else { h = m }
                }
                roots.append((l + h) / 2)
            }
            px = x; pv = v
        }
        // 采样点恰好落在根上时，相邻两个区间会各报一次：去重
        var uniq: [Double] = []
        for r in roots where !uniq.contains(where: { abs($0 - r) < 1e-6 * max(1, hi - lo) }) { uniq.append(r) }
        roots = uniq
        guard roots.count >= 2 else { return fallback }
        var best = (roots[0], roots[1])
        for i in 0..<(roots.count - 1) where abs((roots[i] + roots[i + 1]) / 2 - mid) < abs((best.0 + best.1) / 2 - mid) {
            best = (roots[i], roots[i + 1])
        }
        let f = { (x: Double) in AxesLayoutFormat.format(x, decimals: 4) }
        return (f(best.0), f(best.1))
    }

    func commitRegion(upper: UUID, lower: UUID?, a: String, b: String) {
        var id: UUID?
        perform("区域") { s in id = s.add(.region(upper: upper, lower: lower, a: a, b: b)) }
        if let id { selection = [id] }
    }

    /// 表达式能用当前的滑块变量算出有限的值（边输入边生效时，半截的输入不应用）
    func evaluates(_ s: String) -> Bool {
        guard let e = try? ExprParser.parse(s), let v = try? e.evaluate(EvalContext(variables: solved.variables)) else { return false }
        return v.isFinite
    }

    func editRegionBounds(_ id: UUID, a: String, b: String) {
        guard evaluates(a), evaluates(b) else { return }
        edit([id], action: "修改区域范围", coalesce: true) { o in
            if case .region(let u, let l, _, _) = o.definition { o.definition = .region(upper: u, lower: l, a: a, b: b) }
        }
    }

    /// 线上 / 圆上 / 曲线上的点：输入 x（axis = 0）或 y（axis = 1），在所在的对象上找对应的、离当前位置最近的点
    @discardableResult
    func setPointCoordinate(_ id: UUID, axis: Int, value: Double) -> Bool {
        guard let def = sketch[id]?.definition, value.isFinite else { return false }
        let name = axis == 0 ? "横" : "纵"
        var newDef: Definition?
        switch def {
        case .pointOnLine(let l, let t):
            guard let lg = geometry[l]?.asLine else { return false }
            let d = lg.direction, p0 = axis == 0 ? lg.p.x : lg.p.y, dv = axis == 0 ? d.x : d.y
            guard abs(dv) > 1e-12 * max(1, d.length) else {
                status.message = "这条线与\(axis == 0 ? "y" : "x") 轴平行，\(name)坐标不能改"
                return false
            }
            let nt = (value - p0) / dv
            if !lg.contains(parameter: nt) { status.message = "线上没有\(name)坐标为 \(AxesLayoutFormat.format(value)) 的点" }
            newDef = .pointOnLine(line: l, t: lg.clamp(nt.isFinite ? nt : t))
        case .pointOnCircle(let c, let angle):
            var center = Vec2(0, 0), r = 0.0
            var arc: ArcGeom?
            switch geometry[c] {
            case .circle(let cc, let rr)?: center = cc; r = rr
            case .arc(let a)?: center = a.center; r = a.radius; arc = a
            default: return false
            }
            let k = (value - (axis == 0 ? center.x : center.y)) / r
            guard abs(k) <= 1 + 1e-12 else {
                status.message = "圆上没有\(name)坐标为 \(AxesLayoutFormat.format(value)) 的点"
                return false
            }
            let base = axis == 0 ? acos(min(1, max(-1, k))) : asin(min(1, max(-1, k)))
            let candidates = axis == 0 ? [base, -base] : [base, .pi - base]
            func dist(_ a: Double) -> Double {
                let d = (a - angle).truncatingRemainder(dividingBy: 2 * .pi)
                return min(abs(d), 2 * .pi - abs(d))
            }
            var best = candidates.min { dist($0) < dist($1) }!
            if let arc { best = arc.clamp(angle: best) }
            newDef = .pointOnCircle(circle: c, angle: best)
        case .pointOnCurve(let c, let t):
            guard let geo = geometry[c] else { return false }
            if axis == 0, case .function(let f) = geo, f.isGraph {
                newDef = .pointOnCurve(curve: c, t: f.clamp(value))
            } else if let nt = GeoMath.curveParameter(geo, axis: axis, value: value, near: t) {
                newDef = .pointOnCurve(curve: c, t: nt)
            } else {
                status.message = "曲线上没有\(name)坐标为 \(AxesLayoutFormat.format(value)) 的点"
                return false
            }
        default:
            return false
        }
        guard let newDef else { return false }
        edit([id], action: "修改坐标", coalesce: true) { $0.definition = newDef }
        return true
    }

    /// 区域的定积分与面积
    func regionIntegrals(upper: UUID, lower: UUID?, a: Double, b: Double) -> (signed: Double, area: Double)? {
        guard let up = geometry[upper].flatMap(FunctionFeatures.evaluator) else { return nil }
        var low: ((Double) -> Double?)?
        if let lower {
            guard let e = geometry[lower].flatMap(FunctionFeatures.evaluator) else { return nil }
            low = e
        }
        return FunctionFeatures.integrals(upper: up, lower: low, a: a, b: b)
    }

    /// 定长线段 / 圆心半径的圆：修改长度（半径）
    func editRadius(_ circle: UUID, _ value: String) {
        guard evaluates(value) else { return }
        edit([circle], action: "修改长度", coalesce: true) { o in
            if case .circleRadius(let c, _) = o.definition { o.definition = .circleRadius(center: c, radius: value) }
        }
    }

    /// 定长线段 AB 的那个隐藏圆（B 在以 A 为圆心的 circleRadius 上）
    func fixedLengthCircle(of segment: GeoObject) -> UUID? {
        guard case .lineThrough(let a, let b, .segment) = segment.definition else { return nil }
        for (start, end) in [(a, b), (b, a)] {
            if case .pointOnCircle(let c, _)? = sketch[end]?.definition,
               case .circleRadius(let center, _)? = sketch[c]?.definition, center == start { return c }
        }
        return nil
    }

    /// 修改旋转角 / 位似比
    func editTransformValue(_ id: UUID, _ value: String) {
        guard evaluates(value) else { return }
        edit([id], action: "修改变换参数", coalesce: true) { o in
            guard case .transformed(let src, let t, let k) = o.definition else { return }
            switch t {
            case .rotate(let c, _): o.definition = .transformed(source: src, transform: .rotate(center: c, angle: value), kind: k)
            case .dilate(let c, _): o.definition = .transformed(source: src, transform: .dilate(center: c, factor: value), kind: k)
            default: break
            }
        }
    }

    // MARK: - 滑块与动画

    static let reservedNames: Set<String> = ["x", "y", "t", "e", "pi", "theta"]

    /// 滑块名是否可用（会作为变量名出现在表达式里）
    func sliderNameProblem(_ name: String, excluding id: UUID? = nil) -> String? {
        guard let first = name.first, first.isLetter,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return "名字需以字母开头，只能含字母、数字和下划线" }
        if Self.reservedNames.contains(name) { return "“\(name)”是保留字（x、y、t、e、pi）" }
        if (try? ExprParser.parse(name + "(1)")).map({ if case .call = $0 { return true }; return false }) == true {
            return "“\(name)”是函数名"
        }
        if sketch.objects.contains(where: { $0.name == name && $0.id != id }) { return "名字“\(name)”已被使用" }
        return nil
    }

    @discardableResult
    private func addSliderObject(to s: inout Sketch, at w: Vec2, name: String, min lo: Double, max hi: Double, step: Double, value: Double) -> UUID {
        s.add(.slider(value: value, min: lo, max: hi, step: step, x: w.x, y: w.y), name: name,
              label: LabelSpec(visible: false))
    }

    func insertSlider(at w: Vec2, name: String, min lo: Double, max hi: Double, step: Double, value: Double) {
        var newId: UUID?
        perform("参数滑块") { s in
            newId = addSliderObject(to: &s, at: w, name: name, min: lo, max: hi, step: step, value: value)
        }
        if let newId { selection = [newId] }
        tool = .select
    }

    /// 为曲线表达式中缺少的参数批量创建滑块（范围 -5~5，初值 1，排布在画布可见区域左上角一列且避开已有滑块）。
    /// 整个创建过程合并为一次可撤销操作，且不切换工具以免关闭曲线输入面板。
    @discardableResult
    func insertParameterSliders(_ names: [String], expressions: [String] = [], min lo: Double = -5, max hi: Double = 5, step: Double = 0.1, value: Double = 1) -> [UUID] {
        var valid: [String] = []
        var seen: Set<String> = []
        for name in names {
            guard !seen.contains(name), sliderNameProblem(name) == nil else { continue }
            seen.insert(name)
            valid.append(name)
        }
        guard !valid.isEmpty else { return [] }
        let positions = nextSliderPositions(count: valid.count)
        var created: [UUID] = []
        let action = valid.count == 1 ? "参数滑块 \(valid[0])" : "参数滑块（\(valid.count) 个）"
        perform(action) { s in
            for (name, pos) in zip(valid, positions) {
                let v = value == 1 ? CurveAssistant.suggestedValue(for: name, in: expressions) : value
                created.append(addSliderObject(to: &s, at: pos, name: name, min: lo, max: hi, step: step, value: v))
            }
        }
        return created
    }

    /// 在画布可见区域左上角一列寻找不与已有滑块重叠的位置（世界坐标）
    func nextSliderPositions(count: Int) -> [Vec2] {
        guard count > 0 else { return [] }
        let vp = viewport
        let width = max(vp.size.width, 320)
        let height = max(vp.size.height, 240)
        let trackWidth = CGFloat(SliderGeom.screenLength)
        func sliderRect(at p: CGPoint) -> CGRect {
            CGRect(x: p.x - 10, y: p.y - 14, width: trackWidth + 20, height: 44)
        }
        var occupied: [CGRect] = sketch.objects.compactMap { obj in
            guard case .slider(_, _, _, _, let px, let py) = obj.definition else { return nil }
            return sliderRect(at: vp.toScreen(Vec2(px, py)))
        }
        let leftMargin: CGFloat = 24
        let topMargin: CGFloat = 48
        let bottomMargin: CGFloat = 32
        let rowPitch: CGFloat = 46
        let colPitch: CGFloat = trackWidth + 36
        let maxRows = max(1, Int((height - topMargin - bottomMargin) / rowPitch) + 1)

        var result: [Vec2] = []
        var slot = 0
        for _ in 0..<count {
            var chosen = CGPoint(x: leftMargin, y: height - topMargin)
            var found = false
            while slot < 200 {
                let col = slot / maxRows
                let row = slot % maxRows
                let candidate = CGPoint(
                    x: min(leftMargin + CGFloat(col) * colPitch, max(leftMargin, width - trackWidth - 16)),
                    y: height - topMargin - CGFloat(row) * rowPitch
                )
                let rect = sliderRect(at: candidate)
                slot += 1
                if !occupied.contains(where: { $0.intersects(rect) }) {
                    chosen = candidate
                    occupied.append(rect)
                    found = true
                    break
                }
            }
            if !found {
                let fallback = CGPoint(x: leftMargin, y: max(bottomMargin, height - topMargin - CGFloat(result.count) * rowPitch))
                occupied.append(sliderRect(at: fallback))
                chosen = fallback
            }
            result.append(vp.toWorld(chosen))
        }
        return result
    }

    func defaultSliderName() -> String { sketch.nextName(for: .slider) }

    private func setSliderValue(_ id: UUID, screenX x: CGFloat) {
        guard case .slider(_, let lo, let hi, let st, let px, let py)? = sketch[id]?.definition,
              case .slider(let sg)? = geometry[id] else { return }
        let (p0, len) = SketchRenderer.sliderTrack(sg, viewport)
        let frac = Double(min(max((x - p0.x) / len, 0), 1))
        var v = lo + frac * (hi - lo)
        if st > 0 { v = lo + ((v - lo) / st).rounded() * st }
        v = (v * 1e9).rounded() / 1e9
        var s = document.sketch
        s[id]?.definition = .slider(value: v, min: lo, max: hi, step: st, x: px, y: py)
        setSketchContinuously(s)
    }

    func sliderBinding(_ id: UUID, _ which: WritableKeyPath<SliderFields, Double>, action: String) -> Binding<Double> {
        Binding(
            get: { [weak self] in SliderFields(self?.sketch[id]?.definition)?[keyPath: which] ?? 0 },
            set: { [weak self] v in
                self?.edit([id], action: action, coalesce: true) { o in
                    guard var f = SliderFields(o.definition) else { return }
                    f[keyPath: which] = v
                    if f.max < f.min { f.max = f.min }
                    f.value = Swift.min(Swift.max(f.value, f.min), f.max)
                    o.definition = .slider(value: f.value, min: f.min, max: f.max, step: f.step, x: f.x, y: f.y)
                }
            }
        )
    }

    /// 能否播放动画：滑块，以及线上 / 圆上 / 曲线上 / 棱上的点
    func canAnimate(_ o: GeoObject) -> Bool {
        switch o.definition {
        case .slider, .pointOnLine, .pointOnCircle, .pointOnCurve, .solidEdgePoint, .solidSurfacePoint: return true
        default: return false
        }
    }

    static let animationAction = "动画"

    func toggleAnimation(_ id: UUID) {
        if animating.contains(id) {
            animating.remove(id)
            animationStates[id] = nil
            if animating.isEmpty { finishPlayback() }
        } else {
            startAnimations([id])
        }
    }

    /// 开始播放（已经在播的不受影响）
    func startAnimations(_ ids: Set<UUID>) {
        let ids = ids.filter { id in sketch[id].map(canAnimate) ?? false }
        guard !ids.isEmpty else { return }
        if timelineOrigin == nil { setTimelineStart() }
        if animationStart == nil { animationStart = document.sketch }
        for id in ids where !animating.contains(id) && animationStates[id] == nil { animationStates[id] = Animator.State() }
        animating.formUnion(ids)
        pausedAnimations.subtract(ids)
        updateTimer()
    }

    /// 控制条“暂停”：停在现在的位置（记一步撤销），记住哪些在播，“继续”时接着播
    func pauseAnimations() {
        guard !animating.isEmpty else { return }
        pausedAnimations = animating
        animating = []
        finishPlayback()   // 每个动画的状态（往返的方向）留着，“继续”时接着走
    }

    func resumeAnimations() {
        let ids = pausedAnimations.filter { sketch.contains($0) }
        pausedAnimations = []
        startAnimations(ids)
    }

    /// 全部停止（不再记得暂停的）
    func stopAllAnimations() {
        pausedAnimations = []
        animating = []
        animationStates = [:]
        activeMoves = []
        activeSeries = []
        finishPlayback()
        timeline.time = timelineTime
    }

    /// 打开文件时：设了“自动播放”的对象开始动
    func startAutoplay() {
        startAnimations(Set(sketch.objects.filter { $0.animation?.autoplay == true }.map(\.id)))
    }

    /// 单步：暂停时往前走一帧（1/30 秒）
    func stepAnimations() {
        let ids = animating.isEmpty ? pausedAnimations : animating
        guard !ids.isEmpty else { return }
        let wasPlaying = !animating.isEmpty
        if !wasPlaying {
            if animationStart == nil { animationStart = document.sketch }
            for id in ids where animationStates[id] == nil { animationStates[id] = Animator.State() }
        }
        advance(ids, dt: 1.0 / 30)
        if !wasPlaying {
            finishPlayback()
            pausedAnimations = ids.filter { sketch.contains($0) }
        }
    }

    /// 播放停下：停掉时钟，把这段动画记成一步撤销
    private func finishPlayback() {
        updateTimer()
        if let start = animationStart {
            animationStart = nil
            if start.objects != document.sketch.objects {
                undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(start, action: Self.animationAction) } }
                undoManager?.setActionName(Self.animationAction)
            }
        }
    }

    private var hasRunningPlayback: Bool { !animating.isEmpty || !activeMoves.isEmpty }

    private func updateTimer() {
        if !hasRunningPlayback {
            animationTimer?.invalidate()
            animationTimer = nil
            animationClock?(false)
            endContinuousChange()
        } else if let clock = animationClock {
            lastTick = Date()
            clock(true)
        } else if animationTimer == nil {
            lastTick = Date()
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.animationFrame() }
            }
            RunLoop.main.add(t, forMode: .common)
            animationTimer = t
        }
    }

    /// 动画的一帧（屏幕刷新或定时器调用）：按实际经过的时间走，一帧算得慢时自动少走几帧
    func animationFrame() {
        guard hasRunningPlayback else { animationClock?(false); return }
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(lastTick))
        lastTick = now
        advancePlayback(dt: dt)
    }

    /// 现在的位置作为时间轴的开头（第一次播放时自动记）
    func setTimelineStart() {
        var o: [UUID: Definition] = [:]
        for obj in sketch.objects where canAnimate(obj) { o[obj.id] = obj.definition }
        timelineOrigin = o
        timelineTime = 0
        timeline.time = 0
        // 长度不在这里算：算长度要另开一个编辑器走一遍动画，它开始播放时也会来这里（会无限递归）。由控制台按需算
        for id in Array(animationStates.keys) where !animating.contains(id) { animationStates[id] = nil }
    }

    /// 回到开头时的画板（能动的对象换回开头的位置）
    var sketchAtTimelineStart: Sketch {
        var s = sketch
        for (id, d) in timelineOrigin ?? [:] where s.contains(id) { s[id]?.definition = d }
        return s
    }

    /// 时间轴的长度：播放一遍（每个动画转一圈或走一个来回，以最慢的为准）。按需算，结果缓存
    @discardableResult
    func refreshTimelineLength() -> Double {
        let ids = Set(motionObjects.map(\.id))
        let base = sketchAtTimelineStart
        let key = ids.sorted { $0.uuidString < $1.uuidString }.map { id in
            "\(id)\(String(describing: base[id]?.definition))\(String(describing: base[id]?.animation))"
        }.joined() + "\(sketch.view)\(viewSize)"
        if key != timelineLengthKey {
            timelineLengthKey = key
            var o = AnimationPlayback.Options()
            o.objects = ids
            let n = ids.isEmpty ? 0 : AnimationPlayback.naturalDuration(base, size: viewSize, options: o)
            if timeline.length != n { timeline.length = n }
        }
        return timeline.length
    }

    /// 开始拖进度条：在播的先停住
    func beginScrub() {
        guard !scrubbing else { return }
        scrubbing = true
        scrubHeld = animating
        if !animating.isEmpty {
            animating = []
            animationTimer?.invalidate(); animationTimer = nil
            animationClock?(false)
        }
        if animationStart == nil { animationStart = document.sketch }
    }

    /// 拖完：在播的接着播，没在播的记一步撤销
    func endScrub() {
        guard scrubbing else { return }
        scrubbing = false
        let ids = scrubHeld.filter { sketch.contains($0) && animationStates[$0] != nil }
        scrubHeld = []
        if ids.isEmpty { finishPlayback() } else { animating = ids; updateTimer() }
    }

    /// 跳到时间轴上的 t 秒：从开头按 ×1 的速度重新走到 t（每次都一样，和播放时一致）
    func seekTimeline(_ t: Double) {
        let standalone = !scrubbing
        if standalone { beginScrub() }
        defer { if standalone { endScrub() } }
        if timelineOrigin == nil { setTimelineStart() }
        let ids = Set(motionObjects.map(\.id)).union(scrubHeld)
        let t = max(0, t)
        var o = AnimationPlayback.Options()
        o.objects = ids
        let p = AnimationPlayback.player(sketchAtTimelineStart, size: viewSize, ids: ids, options: o)
        let dt = 1.0 / 30
        var x = 0.0
        while x + dt <= t + 1e-9, !p.animating.isEmpty { p.recordingStep(dt: dt); x += dt }
        if t - x > 1e-6, !p.animating.isEmpty { p.recordingStep(dt: t - x) }
        var s = document.sketch
        for id in ids { if let d = p.sketch[id]?.definition { s[id]?.definition = d } }
        animationStates = p.playbackStates
        scrubHeld = scrubHeld.intersection(p.animating)     // 只播一次、已经播完的不再接着播
        p.stopAllAnimations()
        timelineTime = t
        timeline.time = t
        setSketchContinuously(s)
    }

    /// 每个动画现在的状态（时间轴跳转时交给真正的画板）
    var playbackStates: [UUID: Animator.State] { animationStates }

    /// 录视频时推进一帧（AnimationRecorder）
    func recordingStep(dt: Double) {
        guard hasRunningPlayback else { return }
        advancePlayback(dt: dt)
    }

    /// 让这些对象走 dt 秒。路径上的点按屏幕上的距离匀速（见 Animator）
    private func advance(_ ids: Set<UUID>, dt: Double) {
        inAnimationFrame = true
        defer { inAnimationFrame = false }
        timelineTime += dt * animationRate
        let now = Date()
        if now.timeIntervalSince(timelinePublished) > 1.0 / 15 { timelinePublished = now; timeline.time = timelineTime }
        var s = document.sketch
        let vp = viewport
        let view = Animator.View(lo: vp.worldMin, hi: vp.worldMax, scale: vp.scale)
        let g = geometry
        var probe = PositionProbe(sketch: s, result: solved)
        var finished: [UUID] = []
        for id in ids {
            guard let o = s[id], canAnimate(o) else { finished.append(id); continue }
            let spec = o.animation ?? AnimationSpec()
            guard let r = Animator.range(o.definition, spec: spec, geometry: g, view: view) else { finished.append(id); continue }
            var rate: Double?
            if !Animator.isSlider(o.definition), let t = Animator.parameter(o.definition) {
                rate = probe.rate(o.definition, at: min(max(t, r.lo), r.hi), span: r.hi - r.lo).map { $0 * vp.scale }
            }
            let step = Animator.step(o.definition, spec: spec, state: animationStates[id] ?? Animator.State(), range: r,
                                     rate: rate, dt: dt, multiplier: animationRate)
            s[id]?.definition = step.definition
            animationStates[id] = step.state
            if step.finished { finished.append(id) }
        }
        for id in finished { animating.remove(id); animationStates[id] = nil }
        setSketchContinuously(s)
        recordTraces()
    }

    /// 动画设置的绑定（属性栏用）
    func animationBinding<T>(_ id: UUID, _ kp: WritableKeyPath<AnimationSpec, T>, action: String = "动画设置") -> Binding<T> {
        Binding(
            get: { [weak self] in (self?.sketch[id]?.animation ?? AnimationSpec())[keyPath: kp] },
            set: { [weak self] v in
                self?.edit([id], action: action, coalesce: true) { o in
                    var a = o.animation ?? AnimationSpec()
                    a[keyPath: kp] = v
                    o.animation = a
                }
            }
        )
    }

    // MARK: 运动控制台

    /// 控制台里列出的对象：加进来的（存在文件里），以及正在播 / 暂停着的
    var motionObjects: [GeoObject] {
        sketch.objects.filter { canAnimate($0) && ($0.animation != nil || animating.contains($0.id) || pausedAnimations.contains($0.id)) }
    }

    /// 所选对象里能动的
    var animatableSelection: [GeoObject] { selectedObjects.filter(canAnimate) }

    /// 加进运动控制台（并打开它）
    func addToMotionConsole(_ ids: [UUID]) {
        let ids = ids.filter { id in sketch[id].map(canAnimate) ?? false }
        showMotionConsole = true
        guard ids.contains(where: { sketch[$0]?.animation == nil }) else { return }
        perform("加入运动控制台") { s in for id in ids where s[id]?.animation == nil { s[id]?.animation = AnimationSpec() } }
    }

    func removeFromMotionConsole(_ id: UUID) {
        if animating.contains(id) { toggleAnimation(id) }
        pausedAnimations.remove(id)
        perform("移出运动控制台") { $0[id]?.animation = nil }
    }

    /// 控制台的“全部播放”：有暂停的接着播，否则控制台里的全部开始
    func playAllMotion() {
        if !pausedAnimations.isEmpty { resumeAnimations() } else { startAnimations(Set(motionObjects.map(\.id))) }
    }

    /// 方向的名字（圆上说逆时针 / 顺时针）
    func directionTitle(_ d: AnimationSpec.Direction, around: Bool) -> String {
        guard around else { return d.title }
        switch d {
        case .bounce: return "来回摆动"
        case .forward: return "逆时针"
        case .backward: return "顺时针"
        }
    }

    /// 是不是闭合的路径（圆、椭圆……）：方向的说法不同
    func animatesAround(_ o: GeoObject) -> Bool {
        let vp = viewport
        return Animator.range(o.definition, spec: AnimationSpec(), geometry: geometry,
                              view: Animator.View(lo: vp.worldMin, hi: vp.worldMax, scale: vp.scale))?.closed ?? false
    }

    // MARK: - 追踪

    func toggleTrace(_ id: UUID) {
        if traced.contains(id) { traced.remove(id); traces[id] = nil } else { traced.insert(id); traces[id] = [] }
        recordTraces()
        objectWillChange.send()
    }

    func clearTraces() {
        for id in traces.keys { traces[id] = [] }
        recordTraces()
        objectWillChange.send()
    }

    private func recordTraces() {
        guard !traced.isEmpty else { return }
        let g = geometry
        let minStep = 0.5 / sketch.view.scale
        for id in traced {
            guard let p = g[id]?.asPoint else { continue }
            if let last = traces[id]?.last, last.distance(to: p) < minStep { continue }
            traces[id, default: []].append(p)
            if traces[id]!.count > 20000 { traces[id]!.removeFirst(5000) }
        }
    }

    // MARK: - 函数图像

    func closeCurveInput() {
        curveInput = nil
        curvePreview = nil
        if tool == .function { tool = .select }
    }

    /// 画布实际显示的画板：曲线输入面板打开时，把正在输入的曲线放进去（新建的加一个临时对象，编辑的替换定义）
    var display: (sketch: Sketch, geometry: [UUID: Geometry], preview: UUID?) {
        guard let def = curvePreview else { return (sketch, geometry, nil) }
        if let cached = displayCache, cached.revision == document.revision, cached.definition == def {
            return (cached.sketch, cached.geometry, cached.preview)
        }
        var s = sketch
        let pid: UUID
        if let id = curveInput?.editing, s.contains(id) {
            s[id]?.definition = def
            pid = id
        } else {
            pid = s.add(def)
        }
        let g = Solver.solve(s).geometry
        displayCache = (document.revision, def, s, g, pid)
        return (s, g, pid)
    }
    private var displayCache: (revision: Int, definition: Definition, sketch: Sketch, geometry: [UUID: Geometry], preview: UUID)?

    func commitFunction(edit id: UUID?, definition def: Definition, label: String?) {
        if let id {
            edit([id], action: "修改函数") { o in
                o.definition = def
                if let label { o.label.text = label }
            }
        } else {
            var newId: UUID?
            perform("函数图像") { s in
                newId = s.add(def, label: LabelSpec(text: label, visible: label != nil, offset: Vec2(6, 6), fontSize: 16))
            }
            if let newId { selection = [newId] }
            tool = .select
        }
    }

    // MARK: - 立体图形

    func insertSolid(_ kind: SolidKind, at w: Vec2) {
        var spec = SolidSpec(kind: kind, origin: w)
        if kind == .cuboid { spec.width = 3; spec.depth = 3; spec.height = 3 }
        spec.keepShape = prefs.solidKeepsShape
        var newId: UUID?
        perform("插入\(kind.title)") { s in newId = s.addSolid(spec) }
        if let newId { selection = [newId] }
        tool = .select
    }

    /// 修改立体图形参数（同时增删顶点），连续拖动滑块只记一步撤销
    func editSolid(_ id: UUID, action: String, _ body: (inout SolidSpec) -> Void) {
        let old = document.sketch
        var s = old
        guard case .solid(var spec)? = s[id]?.definition else { return }
        let before = spec
        body(&spec)
        if let b = spec.base, b.count != spec.clampedSides { spec.base = nil }   // 改了边数：回到正多边形
        if spec.shift == before.shift, SolidBuilder.basePoints(spec) != SolidBuilder.basePoints(before) { spec.shift = SolidBuilder.refoot(before, spec) }
        s[id]?.definition = .solid(spec)
        s.syncSolidVertices(id)
        guard s != old else { return }
        document.sketch = s
        selection = selection.filter { s.contains($0) }
        let key = action + id.uuidString
        if key == coalesceKey, Date().timeIntervalSince(coalesceTime) < 1.5 {
            coalesceTime = Date()
            return
        }
        registerUndo(from: old, action: action)
        coalesceKey = key
        coalesceTime = Date()
    }

    /// 底面各顶点现在的名字
    func solidBaseNames(_ id: UUID) -> [String] {
        var out: [Int: String] = [:]
        for o in sketch.objects { if case .solidVertex(let s, let i) = o.definition, s == id { out[i] = o.name } }
        return out.keys.sorted().compactMap { out[$0] }
    }

    func solidBinding<T: Equatable>(_ id: UUID, _ kp: WritableKeyPath<SolidSpec, T>, fallback: T, action: String = "修改立体图形") -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard case .solid(let spec)? = self?.sketch[id]?.definition else { return fallback }
                return spec[keyPath: kp]
            },
            set: { [weak self] v in self?.editSolid(id, action: action) { $0[keyPath: kp] = v } }
        )
    }

    // MARK: - 度量

    struct Measurement: Identifiable {
        let id = UUID()
        let title: String
        let value: Double
        let unit: String
        /// 添加到画布时使用的动态文本
        let text: String
        /// 非数值的测量结果（例如截面形状）
        var display: String? = nil
        /// Giac 算出的精确值（LaTeX），优先于从小数猜的
        var symbolic: String? = nil

        /// 精确值（分数、e²、π/4、√2…）的 LaTeX；认不出来、或本来就是整数时为 nil。角度只认分数。
        var exact: String? {
            guard display == nil, value.isFinite, abs(value - value.rounded()) > 1e-9 else { return nil }
            return symbolic ?? ExactValue.latex(value, rationalOnly: unit == "°")
        }
    }

    /// 函数图像 y = f(x) 的导函数（符号求导，已化简）
    func derivative(of id: UUID) -> Result<Expr, Symbolic.DerivativeError> {
        guard case .function(let src, _, _)? = sketch[id]?.definition else {
            return .failure(.init(description: "只有 y = f(x) 的函数图像能求导"))
        }
        do {
            return .success(try Symbolic.derivative(try ExprParser.parse(src)))
        } catch let e as Symbolic.DerivativeError {
            return .failure(e)
        } catch {
            return .failure(.init(description: "表达式无法解析"))
        }
    }

    /// 作出导函数的图像，标注 f'(x) = …
    func createDerivative(of id: UUID) {
        guard let obj = sketch[id], case .function(_, let lo, let hi) = obj.definition else { return }
        switch derivative(of: id) {
        case .failure(let e):
            status.message = e.description
        case .success(let d):
            var newId: UUID?
            let label = "\(obj.name)'(x)=" + d.latex
            perform("作导函数") { s in
                newId = s.add(.function(expr: d.latex, xMin: lo, xMax: hi),
                              style: Style(color: RGBA(0.92, 0.47, 0.12), lineWidth: 2),
                              label: LabelSpec(text: label, visible: true, offset: Vec2(6, 6), fontSize: 16))
            }
            if let newId { selection = [newId] }
            status.message = "已作出 \(obj.name)'(x) 的图像"
        }
    }

    func measurements(for obj: GeoObject) -> [Measurement] {
        let ctx = evalContext
        func n(_ id: UUID) -> String { sketch[id]?.name ?? "?" }
        func m(_ title: String, _ expr: String, unit: String = "", text: String) -> Measurement? {
            guard let e = try? ExprParser.parse(expr), let v = try? e.evaluate(ctx), v.isFinite else { return nil }
            return Measurement(title: title, value: v, unit: unit, text: text)
        }
        func fixed(_ title: String, _ v: Double, _ text: String) -> Measurement {
            // 能识别成精确值（1/3、e²−1、π/4…）就写精确值
            Measurement(title: title, value: v, unit: "", text: text + "=" + (ExactValue.latex(v) ?? AxesLayoutFormat.format(v, decimals: 3)))
        }
        let sp = space
        switch obj.definition {
        case .lineThrough(let a, let b, .vector):
            let v = "\\overrightarrow{\(n(a))\(n(b))}"
            var out = [m("模长", "len(\(n(a)),\(n(b)))", text: "|\(v)|={{len(\(n(a)),\(n(b)))}}")].compactMap { $0 }
            if let pa = geometry[a]?.asPoint, let pb = geometry[b]?.asPoint {
                let f = { (x: Double) in AxesLayoutFormat.format(x, decimals: 3) }
                let d = pb - pa
                out.append(Measurement(title: "坐标", value: .nan, unit: "",
                                       text: "\(v)=({{x(\(n(b)))-x(\(n(a)))}},{{y(\(n(b)))-y(\(n(a)))}})",
                                       display: "(\(f(d.x)), \(f(d.y)))"))
            }
            return out
        case .lineThrough(let a, let b, .segment):
            var out = [m("长度", "len(\(n(a)),\(n(b)))", text: "|\(n(a))\(n(b))|={{len(\(n(a)),\(n(b)))}}")].compactMap { $0 }
            if let pa = sp[a], let pb = sp[b], pa.solid == pb.solid {
                out.insert(contentsOf: [m("空间长度", "len3d(\(n(a)),\(n(b)))", text: "|\(n(a))\(n(b))|={{len3d(\(n(a)),\(n(b)))}}")].compactMap { $0 }, at: 0)
                out = out.map { $0.title == "长度" ? Measurement(title: "图上长度", value: $0.value, unit: "", text: $0.text) : $0 }
            }
            return out
        case .tangent:
            guard let l = geometry[obj.id]?.asLine else { return [] }
            var out: [Measurement] = []
            let d = l.direction
            let f = { (v: Double) in AxesLayoutFormat.format(v, decimals: 3) }
            if abs(d.x) > 1e-12 * d.length {
                let k = d.y / d.x, b = l.p.y - k * l.p.x
                out += [m("斜率 k", "slope(\(obj.name))", text: "k={{slope(\(obj.name)):3}}")].compactMap { $0 }
                let kx = abs(k) < 1e-9 ? "" : (abs(k - 1) < 1e-9 ? "" : abs(k + 1) < 1e-9 ? "-" : f(k)) + "x"
                var eq = "y=" + kx
                if kx.isEmpty { eq += f(b) } else if abs(b) > 1e-9 { eq += (b > 0 ? "+" : "") + f(b) }
                out.append(Measurement(title: "切线方程", value: .nan, unit: "", text: eq, display: eq))
            } else {
                out.append(Measurement(title: "切线方程", value: .nan, unit: "", text: "x=" + f(l.p.x), display: "x=" + f(l.p.x)))
            }
            out.append(Measurement(title: "切点", value: .nan, unit: "", text: "(\(f(l.p.x)),\(f(l.p.y)))",
                                   display: "(\(f(l.p.x)), \(f(l.p.y)))"))
            return out
        case .region(let u, let l, let sa, let sb):
            let vars = solved.variables
            func num(_ s: String) -> Double? { (try? ExprParser.parse(s)).flatMap { try? $0.evaluate(EvalContext(variables: vars)) } }
            guard let a = num(sa), let b = num(sb), let r = regionIntegrals(upper: u, lower: l, a: a, b: b) else { return [] }
            let fu = n(u), fl = l.map(n)
            let integrand = fl.map { "(\(fu)(x)-\($0)(x))" } ?? "\(fu)(x)"
            /// 上下限按输入原样写成 LaTeX（\sqrt{7}、e、\pi、\frac{\pi}{2}）；用了滑块变量时写数值，
            /// 因为这条标注的积分值是添加时算好的，写成变量名会和滑块变化后的值对不上
            func limit(_ src: String, _ v: Double) -> String {
                if let e = try? ExprParser.parse(src), e.variableNames.isEmpty { return e.latex }
                return AxesLayoutFormat.format(v, decimals: 3)
            }
            let lim = "_{\(limit(sa, a))}^{\(limit(sb, b))}"
            var integral = fixed("定积分", r.signed, "\\int\(lim)\(integrand)\\,dx")
            // Giac 能精确积出来就用它的结果（Si(π) 这类特殊函数也算）
            if !changingContinuously, case .function(let su, _, _)? = sketch[u]?.definition {
                var sl: String?? = .some(nil)
                if let l { if case .function(let e, _, _)? = sketch[l]?.definition { sl = .some(e) } else { sl = nil } }
                if let sl, let ex = CASExact.integral(upper: su, lower: sl, a: sa, b: sb, variables: vars, value: r.signed) {
                    integral = Measurement(title: "定积分", value: r.signed, unit: "", text: "\\int\(lim)\(integrand)\\,dx=" + ex, symbolic: ex)
                }
            }
            return [integral, fixed("面积", r.area, "S")]
        case .ellipse, .hyperbola, .parabola, .conicEquation:
            guard case .conic(let k)? = geometry[obj.id] else { return [] }
            if k.kind == .parabola {
                return [fixed("焦准距 p", 2 * k.a, "p"), fixed("离心率 e", 1, "e")]
            }
            return [fixed("a", k.a, "a"), fixed("b", k.b, "b"), fixed("c", k.c, "c"), fixed("离心率 e", k.eccentricity, "e")]
        case .arc(_, _, _, let sector):
            guard case .arc(let a)? = geometry[obj.id] else { return [] }
            var out = [fixed("半径", a.radius, "r"), fixed("弧长", a.length, "l"),
                       Measurement(title: "圆心角", value: a.sweep * 180 / .pi, unit: "°",
                                   text: "\\alpha=" + AxesLayoutFormat.format(a.sweep * 180 / .pi, decimals: 1) + "^\\circ")]
            if sector { out.append(fixed("扇形面积", a.sectorArea, "S")) }
            return out
        case .section(let a, let b, let c):
            guard let pa = sp[a], let pb = sp[b], let pc = sp[c],
                  case .solid(let spec)? = sketch[pa.solid]?.definition,
                  let sec = SolidBuilder.section(spec, plane: pa.p, pb.p, pc.p) else { return [] }
            var cr = Vec3(0, 0, 0)
            for i in sec.points.indices { cr = cr + sec.points[i].cross(sec.points[(i + 1) % sec.points.count]) }
            var per = 0.0
            for i in sec.points.indices { per += sec.points[i].distance(to: sec.points[(i + 1) % sec.points.count]) }
            var out = [fixed("截面面积（空间）", cr.length / 2, "S"), fixed("截面周长（空间）", per, "C")]
            if let shape = SolidBuilder.sectionShape(spec, plane: pa.p, pb.p, pc.p) {
                out.append(Measurement(title: "截面形状", value: .nan, unit: "", text: "截面形状：\(shape)", display: shape))
            }
            return out
        case .circle, .circle3, .circleRadius, .incircle, .compassCircle:
            let c = obj.name
            return [
                m("半径", "radius(\(c))", text: "r={{radius(\(c))}}"),
                m("周长", "perimeter(\(c))", text: "C={{perimeter(\(c))}}"),
                m("面积", "area(\(c))", text: "S={{area(\(c))}}"),
            ].compactMap { $0 }
        case .fillArea, .fillRegion:
            guard var a = m("面积", "area(\(obj.name))", text: "S={{area(\(obj.name))}}") else { return [] }
            // 填充工具：边界只有直线和圆时面积是精确算的，可以认 2π/3 − √3/2 这样两个无理数的形式
            // （候选多，拖动、播放动画时不认）
            if !changingContinuously, case .fill(let f)? = geometry[obj.id], f.exactArea != nil { a.symbolic = ExactValue.latexPiRoot(a.value) }
            return [a]
        case .polygon(let pts):
            let label = pts.map(n).joined()
            return [
                m("周长", "perimeter(\(obj.name))", text: "C_{\(label)}={{perimeter(\(obj.name))}}"),
                m("面积", "area(\(obj.name))", text: "S_{\(label)}={{area(\(obj.name))}}"),
            ].compactMap { $0 }
        case .angleMark(let a, let v, let c, _):
            if sp[a] != nil, sp[v] != nil, sp[c] != nil {
                return [m("空间角度", "angle3d(\(n(a)),\(n(v)),\(n(c)))", unit: "°",
                          text: "\\angle \(n(a))\(n(v))\(n(c))={{angle3d(\(n(a)),\(n(v)),\(n(c))):1}}^\\circ"),
                        m("图上角度", "angle(\(n(a)),\(n(v)),\(n(c)))", unit: "°",
                          text: "{{angle(\(n(a)),\(n(v)),\(n(c)))}}^\\circ")].compactMap { $0 }
            }
            return [m("角度", "angle(\(n(a)),\(n(v)),\(n(c)))", unit: "°",
                      text: "\\angle \(n(a))\(n(v))\(n(c))={{angle(\(n(a)),\(n(v)),\(n(c)))}}^\\circ")].compactMap { $0 }
        default:
            if obj.kind == .point {
                var out = [
                    m("x", "x(\(obj.name))", text: "\(obj.name)\\left({{x(\(obj.name))}},{{y(\(obj.name))}}\\right)"),
                    m("y", "y(\(obj.name))", text: "\(obj.name)\\left({{x(\(obj.name))}},{{y(\(obj.name))}}\\right)"),
                ].compactMap { $0 }
                // 函数的零点、极值点：Giac 解出精确值
                if !changingContinuously, case .functionPoint(let c, let kind, _) = obj.definition, case .function(let src, _, _)? = sketch[c]?.definition,
                   let p = geometry[obj.id]?.asPoint,
                   let ex = CASExact.functionPoint(expr: src, variables: solved.variables, kind: kind, near: p.x) {
                    out = out.map { var m = $0; m.symbolic = m.title == "x" ? ex.x : ex.y; return m }
                }
                return out
            }
            return []
        }
    }

    /// 两个点之间的距离（选中恰好两个点时）
    var twoPointDistance: Measurement? {
        let pts = selectedObjects.filter { $0.kind == .point }
        guard selection.count == 2, pts.count == 2 else { return nil }
        let (a, b) = (pts[0].name, pts[1].name)
        guard let e = try? ExprParser.parse("len(\(a),\(b))"), let v = try? e.evaluate(evalContext) else { return nil }
        return Measurement(title: "距离 \(a)\(b)", value: v, unit: "", text: "|\(a)\(b)|={{len(\(a),\(b))}}")
    }

    /// 把度量结果作为动态文本放到对象旁边
    func addMeasurementText(_ m: Measurement, near obj: GeoObject?) {
        let vp = viewport
        var w = vp.toWorld(CGPoint(x: vp.size.width / 2, y: vp.size.height / 2))
        if let obj, let geo = geometry[obj.id], let a = SketchRenderer.labelAnchor(geo, vp) {
            w = vp.toWorld(CGPoint(x: a.x + 14, y: a.y - 30))
        }
        var newId: UUID?
        perform("添加度量") { s in
            newId = s.add(.text(x: w.x, y: w.y), label: LabelSpec(text: m.text, offset: .zero, fontSize: 16))
        }
        if let newId { selection = [newId] }
    }

    /// 角标记：显示 / 隐藏角度数值
    func setAngleValueShown(_ id: UUID, _ shown: Bool) {
        guard let text = angleValueLabel(id) else { return }
        edit([id], action: shown ? "显示角度" : "隐藏角度") { o in
            if shown { o.label.text = text }
            o.label.visible = shown
        }
    }

    /// 角标记的度数标注；不是角标记时为 nil
    func angleValueLabel(_ id: UUID) -> String? {
        guard case .angleMark(let a, let v, let c, _)? = sketch[id]?.definition else { return nil }
        let n = { (x: UUID) in self.sketch[x]?.name ?? "?" }
        return "{{angle(\(n(a)),\(n(v)),\(n(c))):0}}^\\circ"
    }

    func makeTemplate(name: String, wholeSketch: Bool, category: String = "其他") -> SketchTemplate {
        var objs = wholeSketch ? sketch.objects : sketch.extract(selection)
        objs.removeAll { if case .axisLine = $0.definition { return true }; return false }
        return SketchTemplate(name: name, category: category, objects: objs, view: sketch.view)
    }

    /// 处理标注编辑器的结果
    func commitLabelEdit(_ req: LabelEditRequest, text: String, fontSize: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch req.target {
        case .newText(let w):
            guard !trimmed.isEmpty else { return }
            var newId: UUID?
            perform("新建文本") { s in
                newId = s.add(.text(x: w.x, y: w.y),
                              label: LabelSpec(text: trimmed, offset: .zero, fontSize: fontSize))
            }
            if let newId { selection = [newId] }
            tool = .select
        case .object(let id):
            guard let obj = sketch[id] else { return }
            if obj.kind == .text && trimmed.isEmpty {
                perform("删除文本") { $0.remove([id]) }
                return
            }
            edit([id], action: "编辑标注") {
                $0.label.text = trimmed.isEmpty ? nil : trimmed
                $0.label.fontSize = fontSize
                $0.label.visible = true
            }
        }
    }

    // MARK: - 属性绑定（检查器用）

    func binding<T: Equatable>(_ kp: WritableKeyPath<GeoObject, T>, fallback: T, action: String,
                               coalesce: Bool = true) -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard let self, let first = self.selectedObjects.first else { return fallback }
                return first[keyPath: kp]
            },
            set: { [weak self] v in
                guard let self else { return }
                self.edit(self.selection, action: action, coalesce: coalesce) { $0[keyPath: kp] = v }
            }
        )
    }

    func axesBinding<T: Equatable>(_ id: UUID, _ kp: WritableKeyPath<AxesSpec, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard case .axes(let spec)? = self?.sketch[id]?.definition else { return fallback }
                return spec[keyPath: kp]
            },
            set: { [weak self] v in
                self?.edit([id], action: "修改坐标轴", coalesce: true) { obj in
                    guard case .axes(var spec) = obj.definition else { return }
                    spec[keyPath: kp] = v
                    obj.definition = .axes(spec)
                }
            }
        )
    }

    // MARK: - 操作按钮

    /// 当前处于激活态的按钮（动画播放中 / 移动已到位待复原 / 系列执行中）
    var activeButtons: Set<UUID> {
        var result = Set<UUID>()
        let playing = animating.union(heldAnimations)
        let runningSeries = Set(activeSeries.map(\.rootButtonID))
        for o in sketch.objects {
            guard case .button(let spec) = o.definition else { continue }
            switch spec.action {
            case .toggle:
                break
            case .animate(let targets):
                if targets.contains(where: playing.contains) { result.insert(o.id) }
            case .move(_, _, _, let returnToOrigin):
                if returnToOrigin, moveOrigins[o.id] != nil { result.insert(o.id) }
            case .series:
                if runningSeries.contains(o.id) { result.insert(o.id) }
            }
        }
        return result
    }

    /// 删除对象后清理失效的按钮运行时状态
    func pruneButtonRuntimeState() {
        activeMoves.removeAll { !sketch.contains($0.buttonID) || !sketch.contains($0.pointID) }
        moveOrigins = moveOrigins.filter { sketch.contains($0.key) }
        activeSeries.removeAll { !sketch.contains($0.rootButtonID) }
        if let p = pressedButton, !sketch.contains(p) { pressedButton = nil }
        updateTimer()
    }

    /// 修改按钮参数（属性栏用）
    func editButton(_ id: UUID, action: String = "修改按钮", coalesce: Bool = false, _ body: (inout ButtonSpec) -> Void) {
        edit([id], action: action, coalesce: coalesce) { obj in
            guard case .button(var spec) = obj.definition else { return }
            body(&spec)
            obj.definition = .button(spec)
        }
    }

    /// 从按钮的目标列表中移除指定目标
    func removeButtonTarget(_ buttonID: UUID, targetID: UUID) {
        editButton(buttonID, action: "移除按钮目标", coalesce: false) { spec in
            spec.removeTargets([targetID])
        }
    }

    /// 执行一次操作按钮点击
    func triggerButton(_ id: UUID) {
        guard let obj = sketch[id], case .button(let spec) = obj.definition else { return }
        guard spec.isEnabled(in: sketch) else {
            status.message = "这个按钮的目标已全部删除"
            return
        }
        switch spec.action {
        case .toggle(let targets):
            let existing = targets.filter { sketch.contains($0) }
            guard !existing.isEmpty else { return }
            let willShow = existing.allSatisfy { sketch[$0]?.hidden == true }
            perform(willShow ? "显示对象" : "隐藏对象") { s in
                for t in existing { s[t]?.hidden = !willShow }
            }
            objectWillChange.send()

        case .animate(let targets):
            let valid = Set(targets.filter { tid in sketch[tid].map(canAnimate) ?? false })
            guard !valid.isEmpty else { return }
            if !animating.isDisjoint(with: valid) || !heldAnimations.isDisjoint(with: valid) {
                stopButtonAnimations(valid)
            } else {
                startButtonAnimations(valid)
            }
            objectWillChange.send()

        case .move:
            // 如果这个按钮正在移动中，再点一次停止
            if let idx = activeMoves.firstIndex(where: { $0.buttonID == id }) {
                let m = activeMoves.remove(at: idx)
                if let base = m.undoBase { registerUndo(from: base, action: "移动") }
                updateTimer()
                objectWillChange.send()
                return
            }
            _ = startMoveButton(id, recordUndo: true)

        case .series(let buttons, let simultaneous):
            // 如果该系列正在运行中，再点一次停止
            if let idx = activeSeries.firstIndex(where: { $0.rootButtonID == id }) {
                stopSeries(at: idx)
                return
            }
            runSeriesButton(id, buttons: buttons, simultaneous: simultaneous)
        }
    }

    /// 按钮触发的动画开始：复用 Animator / AnimationSpec，但不进撤销栈
    private func startButtonAnimations(_ ids: Set<UUID>) {
        let valid = ids.filter { id in sketch[id].map(canAnimate) ?? false }
        guard !valid.isEmpty else { return }
        if timelineOrigin == nil { setTimelineStart() }
        for id in valid where !animating.contains(id) && animationStates[id] == nil {
            animationStates[id] = Animator.State()
        }
        animating.formUnion(valid)
        pausedAnimations.subtract(valid)
        updateTimer()
    }

    /// 按钮触发的动画停止：不进撤销栈
    private func stopButtonAnimations(_ ids: Set<UUID>) {
        animating.subtract(ids)
        heldAnimations.subtract(ids)
        pausedAnimations.subtract(ids)
        for id in ids { animationStates[id] = nil }
        updateTimer()
    }

    /// 启动单个移动按钮；返回是否进入异步移动过程（false 表示瞬间完成或无效）
    @discardableResult
    private func startMoveButton(_ id: UUID, recordUndo: Bool) -> (startedAsync: Bool, changedSync: Bool) {
        guard let obj = sketch[id], case .button(let spec) = obj.definition,
              case .move(let pID?, let tID?, let duration, let returnToOrigin) = spec.action,
              case .freePoint(let px, let py)? = sketch[pID]?.definition,
              let targetPos = geometry[tID]?.asPoint else {
            return (false, false)
        }
        let from = Vec2(px, py)
        let returning: Bool
        let to: Vec2
        if returnToOrigin, let origin = moveOrigins[id] {
            returning = true
            to = origin
        } else {
            returning = false
            to = targetPos
        }
        // 先取消同一点上残留的移动，避免互相覆盖
        activeMoves.removeAll { $0.pointID == pID }
        if duration <= 1e-6 {
            let base = document.sketch
            var s = base
            s[pID]?.definition = .freePoint(x: to.x, y: to.y)
            document.sketch = s
            moveOrigins[id] = returning ? nil : (returnToOrigin ? from : nil)
            if recordUndo { registerUndo(from: base, action: "移动") }
            objectWillChange.send()
            return (false, s != base)
        }
        let move = ActiveMove(buttonID: id, pointID: pID, from: from, to: to,
                              duration: duration, elapsed: 0, returning: returning,
                              returnToOrigin: returnToOrigin, undoBase: recordUndo ? document.sketch : nil)
        activeMoves.append(move)
        updateTimer()
        objectWillChange.send()
        return (true, false)
    }

    /// 把系列按钮展开成按顺序排列的叶子按钮列表（防止循环引用死循环）
    private func flattenSeries(_ rootID: UUID, buttons: [UUID], visited: inout Set<UUID>) -> [UUID] {
        var out: [UUID] = []
        visited.insert(rootID)
        for bid in buttons {
            guard !visited.contains(bid), let o = sketch[bid], case .button(let spec) = o.definition else { continue }
            if case .series(let sub, _) = spec.action {
                out += flattenSeries(bid, buttons: sub, visited: &visited)
            } else {
                out.append(bid)
            }
        }
        return out
    }

    private func runSeriesButton(_ id: UUID, buttons: [UUID], simultaneous: Bool) {
        var visited = Set<UUID>()
        let flat = flattenSeries(id, buttons: buttons, visited: &visited)
        guard !flat.isEmpty else { return }
        lastSeriesExecuted = []
        let base = document.sketch

        if simultaneous {
            var waitingMoves = Set<UUID>()
            var waitingAnims = Set<UUID>()
            var didUndoable = false
            var executed: [UUID] = []
            for bid in flat {
                guard let o = sketch[bid], case .button(let spec) = o.definition, spec.isEnabled(in: sketch) else { continue }
                executed.append(bid)
                switch spec.action {
                case .toggle(let targets):
                    let existing = targets.filter { sketch.contains($0) }
                    if !existing.isEmpty {
                        let willShow = existing.allSatisfy { sketch[$0]?.hidden == true }
                        var s = document.sketch
                        for t in existing { s[t]?.hidden = !willShow }
                        if s != document.sketch { document.sketch = s; didUndoable = true }
                    }
                case .animate(let targets):
                    let valid = Set(targets.filter { tid in sketch[tid].map(canAnimate) ?? false })
                    if !valid.isEmpty {
                        if !animating.isDisjoint(with: valid) {
                            stopButtonAnimations(valid)
                        } else {
                            startButtonAnimations(valid)
                            waitingAnims.formUnion(valid)
                        }
                    }
                case .move:
                    let r = startMoveButton(bid, recordUndo: false)
                    if r.startedAsync { waitingMoves.insert(bid); didUndoable = true }
                    else if r.changedSync { didUndoable = true }
                case .series:
                    break
                }
            }
            lastSeriesExecuted = executed
            if waitingMoves.isEmpty && waitingAnims.isEmpty {
                if didUndoable { registerUndo(from: base, action: "系列按钮") }
                objectWillChange.send()
            } else {
                activeSeries.append(ActiveSeries(rootButtonID: id, queue: [],
                                                 waitingMoveButtons: waitingMoves,
                                                 waitingAnimTargets: waitingAnims,
                                                 undoBase: didUndoable ? base : nil,
                                                 didUndoableChange: didUndoable,
                                                 executedOrder: executed))
                objectWillChange.send()
            }
            return
        }

        // 依次执行
        let series = ActiveSeries(rootButtonID: id, queue: flat, undoBase: base)
        activeSeries.append(series)
        pumpSeries()
        objectWillChange.send()
    }

    private func stopSeries(at index: Int) {
        let s = activeSeries.remove(at: index)
        if !s.waitingMoveButtons.isEmpty {
            activeMoves.removeAll { s.waitingMoveButtons.contains($0.buttonID) }
        }
        if !s.waitingAnimTargets.isEmpty {
            stopButtonAnimations(s.waitingAnimTargets)
        }
        if s.didUndoableChange, let base = s.undoBase {
            registerUndo(from: base, action: "系列按钮")
        }
        updateTimer()
        objectWillChange.send()
    }

    /// 推进所有正在运行的系列按钮（同步步骤立刻连跑，遇到异步移动/动画则等待其完成）
    private func pumpSeries() {
        var i = 0
        while i < activeSeries.count {
            // 先检查等待中的移动和动画是否都已结束
            let runningMoveButtons = Set(activeMoves.map(\.buttonID))
            activeSeries[i].waitingMoveButtons.formIntersection(runningMoveButtons)
            activeSeries[i].waitingAnimTargets.formIntersection(animating)

            if !activeSeries[i].waitingMoveButtons.isEmpty || !activeSeries[i].waitingAnimTargets.isEmpty {
                i += 1
                continue
            }

            // 当前等待已完成，继续取出后续步骤执行
            var waiting = false
            while !activeSeries[i].queue.isEmpty {
                let bid = activeSeries[i].queue.removeFirst()
                guard let o = sketch[bid], case .button(let spec) = o.definition, spec.isEnabled(in: sketch) else { continue }
                activeSeries[i].executedOrder.append(bid)
                lastSeriesExecuted = activeSeries[i].executedOrder
                switch spec.action {
                case .toggle(let targets):
                    let existing = targets.filter { sketch.contains($0) }
                    if !existing.isEmpty {
                        let willShow = existing.allSatisfy { sketch[$0]?.hidden == true }
                        var s = document.sketch
                        for t in existing { s[t]?.hidden = !willShow }
                        if s != document.sketch {
                            document.sketch = s
                            activeSeries[i].didUndoableChange = true
                        }
                    }
                case .animate(let targets):
                    let valid = Set(targets.filter { tid in sketch[tid].map(canAnimate) ?? false })
                    if !valid.isEmpty {
                        if !animating.isDisjoint(with: valid) {
                            stopButtonAnimations(valid)
                        } else {
                            startButtonAnimations(valid)
                            activeSeries[i].waitingAnimTargets = valid
                            waiting = true
                        }
                    }
                case .move:
                    let r = startMoveButton(bid, recordUndo: false)
                    if r.startedAsync {
                        activeSeries[i].waitingMoveButtons = [bid]
                        activeSeries[i].didUndoableChange = true
                        waiting = true
                    } else if r.changedSync {
                        activeSeries[i].didUndoableChange = true
                    }
                case .series:
                    break
                }
                if waiting { break }
            }

            if !waiting && activeSeries[i].queue.isEmpty {
                let done = activeSeries.remove(at: i)
                lastSeriesExecuted = done.executedOrder
                if done.didUndoableChange, let base = done.undoBase {
                    registerUndo(from: base, action: "系列按钮")
                }
            } else {
                i += 1
            }
        }
    }

    /// 统一推进一帧（路径/滑块动画 + 按钮平滑移动 + 系列队列），屏幕刷新和测试共用
    func advancePlayback(dt: Double) {
        let dt = max(0, dt)
        if !animating.isEmpty {
            advance(animating, dt: dt)
            if animating.isEmpty && animationStart != nil {
                finishPlayback()
            }
        }
        if !activeMoves.isEmpty {
            inAnimationFrame = true
            var s = document.sketch
            var completed: [ActiveMove] = []
            var remaining: [ActiveMove] = []
            for var m in activeMoves {
                guard s.contains(m.pointID) else { continue }
                m.elapsed += dt
                let finished = m.duration <= 0 || m.elapsed + 1e-9 >= m.duration
                let raw = finished ? 1.0 : min(1.0, m.elapsed / m.duration)
                // smoothstep 缓动：起止柔和，结束时精确落到终点
                let u = finished ? 1.0 : raw * raw * (3 - 2 * raw)
                let pos = finished ? m.to : Vec2.lerp(m.from, m.to, u)
                s[m.pointID]?.definition = .freePoint(x: pos.x, y: pos.y)
                if finished {
                    completed.append(m)
                } else {
                    remaining.append(m)
                }
            }
            activeMoves = remaining
            setSketchContinuously(s)
            recordTraces()
            inAnimationFrame = false

            for m in completed {
                moveOrigins[m.buttonID] = m.returning ? nil : (m.returnToOrigin ? m.from : nil)
                if let base = m.undoBase {
                    registerUndo(from: base, action: "移动")
                }
            }
            if !completed.isEmpty {
                objectWillChange.send()
            }
        }
        if !activeSeries.isEmpty {
            pumpSeries()
        }
        if !hasRunningPlayback {
            updateTimer()
            objectWillChange.send()
        }
    }

    /// 为所选对象在画布可见区域左上方创建操作按钮
    @discardableResult
    func addButton(action: ButtonAction, title: String = "") -> UUID {
        let pos = suggestedButtonPosition(for: selection, action: action, title: title)
        let spec = ButtonSpec(x: pos.x, y: pos.y, title: title, action: action)
        var newID = UUID()
        perform("添加按钮") { s in
            newID = s.add(.button(spec), label: LabelSpec(visible: false))
        }
        let selectKey = SmartKey.pcKeyboard ? "Ctrl" : "⌘"
        status.message = "已添加操作按钮：单击执行，拖动挪位置，\(selectKey) 单击或框选可选中编辑"
        return newID
    }

    /// 新按钮默认放在所选对象包围盒的左上方、画布可见处，尽量避免与已有按钮重叠
    func suggestedButtonPosition(for ids: Set<UUID>, action: ButtonAction, title: String) -> Vec2 {
        let vp = viewport
        let tempSpec = ButtonSpec(x: 0, y: 0, title: title, action: action)
        let tempObj = GeoObject(name: "", definition: .button(tempSpec), label: LabelSpec(visible: false))
        let estRect = SketchRenderer.buttonRect(tempObj, sketch: sketch, active: false, viewport: vp)
        let bw = estRect.width, bh = estRect.height
        let margin: CGFloat = 16

        // 计算所选对象的屏幕包围盒
        var sub = sketch
        for i in sub.objects.indices where !ids.contains(sub.objects[i].id) {
            sub.objects[i].hidden = true
        }
        let renderer = SketchRenderer(sketch: sub, geometry: geometry, viewport: vp, showHidden: false, showInk: showInk, showButtons: true)
        var sx: CGFloat = margin
        var sy: CGFloat = max(bh + margin, vp.size.height - margin)
        if let box = renderer.contentBounds() {
            sx = box.minX
            sy = box.maxY + bh + 14
        }
        // 夹紧在画布可见区域内（屏幕坐标 y 向上，sy 是按钮上边缘）
        let maxX = max(margin, vp.size.width - bw - margin)
        let minY = min(vp.size.height - margin, bh + margin)
        let maxY = max(minY, vp.size.height - margin)
        sx = min(max(sx, margin), maxX)
        sy = min(max(sy, minY), maxY)

        // 避开已有按钮的完全重叠
        let existingRects = sketch.objects.filter { $0.kind == .button && !$0.hidden }.map {
            SketchRenderer.buttonRect($0, sketch: sketch, active: activeButtons.contains($0.id), viewport: vp)
        }
        for _ in 0..<12 {
            let cand = CGRect(x: sx, y: sy - bh, width: bw, height: bh)
            guard existingRects.contains(where: { $0.intersects(cand) }) else { break }
            if sy - (bh + 8) >= minY {
                sy -= bh + 8
            } else if sx + bw + 8 <= maxX {
                sx += bw + 8
                sy = maxY
            } else {
                break
            }
        }
        return vp.toWorld(CGPoint(x: sx, y: sy))
    }

    /// 恰好选中两个点且第一个是自由点时，返回 (自由点, 目标点)
    var moveButtonPair: (from: GeoObject, to: GeoObject)? {
        let objs = orderedSelectedObjects
        guard objs.count == 2, objs[0].kind == .point, objs[1].kind == .point,
              case .freePoint = objs[0].definition else { return nil }
        return (objs[0], objs[1])
    }

    // MARK: - 迭代工具与编辑

    /// 状态栏是否应显示“下一步”按钮（选原象点阶段且已选至少一个点）
    var canAdvanceIteration: Bool {
        tool == .iterate && iterationDraft?.phase == .pickingSources && !(iterationDraft?.sources.isEmpty ?? true)
    }

    /// 迭代工具当前状态栏提示
    private var iterationHint: String {
        guard let draft = iterationDraft else {
            return "依次选择原象点，选完按回车或点“下一步”"
        }
        func name(_ id: UUID) -> String { sketch[id]?.name ?? "?" }
        switch draft.phase {
        case .pickingSources:
            if draft.sources.isEmpty {
                return "依次选择原象点，选完按回车或点“下一步”"
            }
            let list = draft.sources.map(name).joined(separator: "、")
            return "已选原象点：\(list)（继续选，或按回车 / 点“下一步”）"
        case .pickingTargets:
            let idx = draft.currentTargets.count
            guard idx < draft.sources.count else { return "配对完成" }
            let srcName = name(draft.sources[idx])
            let groupPrefix = draft.completedTargetGroups.isEmpty ? "" : "第 \(draft.completedTargetGroups.count + 1) 组："
            return "\(groupPrefix)\(srcName) 的象点是？（\(idx + 1)/\(draft.sources.count)）"
        case .configuring:
            return "在弹窗里设置深度并点击“完成”，或点“再加一组对应”"
        }
    }

    /// 从已选中的点直接进入迭代（右键菜单“迭代…”用）
    func startIteration(sources: [UUID]) {
        let valid = sources.filter { sketch[$0]?.kind == .point }
        guard !valid.isEmpty else { return }
        tool = .iterate
        var draft = IterationDraft()
        draft.sources = valid
        draft.phase = .pickingTargets
        iterationDraft = draft
        pending = valid
        selection = []
        status.message = nil
        canvasChanged.send()
    }

    /// 迭代工具画布单击处理
    private func handleIterationClick(at p: CGPoint) {
        if var d = iterationDraft {
            // 清理已被删掉的点
            d.sources = d.sources.filter { sketch[$0]?.kind == .point }
            if d.sources.isEmpty { iterationDraft = nil } else { iterationDraft = d }
        }
        var draft = iterationDraft ?? IterationDraft()
        switch draft.phase {
        case .pickingSources:
            guard let id = hitTest(p, kinds: [.point]) else {
                status.message = "请单击画布上已有的点作为原象点"
                return
            }
            if draft.sources.contains(id) {
                status.message = "\(sketch[id]?.name ?? "该点") 已选为原象点"
                return
            }
            draft.sources.append(id)
            iterationDraft = draft
            pending = draft.sources
            status.message = nil
            canvasChanged.send()

        case .pickingTargets:
            let idx = draft.currentTargets.count
            guard idx < draft.sources.count else { return }
            let srcName = sketch[draft.sources[idx]]?.name ?? "?"
            guard let id = hitTest(p, kinds: [.point]) else {
                status.message = "请单击一个点作为 \(srcName) 的象点"
                return
            }
            draft.currentTargets.append(id)
            status.message = nil
            if draft.currentTargets.count == draft.sources.count {
                draft.completedTargetGroups.append(draft.currentTargets)
                draft.currentTargets = []
                draft.phase = .configuring
                iterationDraft = draft
                pending = draft.sources
                activeSheet = .iteration
            } else {
                iterationDraft = draft
                pending = draft.sources
            }
            canvasChanged.send()

        case .configuring:
            activeSheet = .iteration
        }
    }

    /// 选完原象点：按回车或点“下一步”进入象点配对
    @discardableResult
    func confirmIterationSources() -> Bool {
        guard tool == .iterate, var draft = iterationDraft, draft.phase == .pickingSources else { return false }
        draft.sources = draft.sources.filter { sketch[$0]?.kind == .point }
        guard !draft.sources.isEmpty else {
            status.message = "请先选择至少一个原象点"
            return false
        }
        draft.phase = .pickingTargets
        draft.currentTargets = []
        iterationDraft = draft
        pending = draft.sources
        status.message = nil
        canvasChanged.send()
        return true
    }

    /// 弹窗中点“再加一组对应”：回到象点配对阶段，为同一组原象点配下一组象点
    func addIterationGroup(depth: String, onlyLast: Bool) {
        guard var draft = iterationDraft else { return }
        draft.depth = depth
        draft.onlyLast = onlyLast
        draft.currentTargets = []
        draft.phase = .pickingTargets
        iterationDraft = draft
        activeSheet = nil
        status.message = nil
        canvasChanged.send()
    }

    /// 在创建弹窗中删掉已配好的某一组对应
    func removeIterationDraftGroup(at index: Int) {
        guard var draft = iterationDraft, draft.completedTargetGroups.count > 1,
              draft.completedTargetGroups.indices.contains(index) else { return }
        draft.completedTargetGroups.remove(at: index)
        iterationDraft = draft
        canvasChanged.send()
    }

    /// 弹窗中点“完成”：创建迭代对象
    func commitIterationDraft(depth: String, onlyLast: Bool) {
        guard let draft = iterationDraft, !draft.completedTargetGroups.isEmpty else {
            cancelIterationDraft()
            return
        }
        let cleaned = depth.trimmingCharacters(in: .whitespacesAndNewlines)
        let spec = IterationSpec(maps: draft.maps, depth: cleaned.isEmpty ? "3" : cleaned, onlyLast: onlyLast)
        activeSheet = nil
        iterationDraft = nil
        pending = []
        var createdID: UUID?
        perform("迭代") { s in
            createdID = s.add(.iteration(spec), label: LabelSpec(visible: false))
        }
        if let createdID {
            selection = [createdID]
            if case .iterationCopies(let ig)? = geometry[createdID], let notice = ig.truncationNotice {
                status.message = notice
            } else {
                status.message = "已创建迭代"
            }
        }
        if prefs.returnToSelect { tool = .select }
        canvasChanged.send()
    }

    /// 取消当前迭代创建流程
    func cancelIterationDraft() {
        iterationDraft = nil
        pending = []
        if case .iteration = activeSheet { activeSheet = nil }
        status.message = nil
        canvasChanged.send()
    }

    /// 迭代工具右键退回一步
    private func stepBackIteration() -> Bool {
        guard var draft = iterationDraft else { return false }
        switch draft.phase {
        case .pickingSources:
            guard !draft.sources.isEmpty else { iterationDraft = nil; pending = []; return false }
            draft.sources.removeLast()
            if draft.sources.isEmpty {
                iterationDraft = nil
                pending = []
            } else {
                iterationDraft = draft
                pending = draft.sources
            }
            status.message = "已退回上一步"
            canvasChanged.send()
            return true
        case .pickingTargets:
            if !draft.currentTargets.isEmpty {
                draft.currentTargets.removeLast()
                iterationDraft = draft
            } else if !draft.completedTargetGroups.isEmpty {
                draft.currentTargets = draft.completedTargetGroups.removeLast()
                if !draft.currentTargets.isEmpty { draft.currentTargets.removeLast() }
                iterationDraft = draft
            } else {
                draft.phase = .pickingSources
                iterationDraft = draft
            }
            status.message = "已退回上一步"
            canvasChanged.send()
            return true
        case .configuring:
            activeSheet = nil
            if !draft.completedTargetGroups.isEmpty {
                draft.currentTargets = draft.completedTargetGroups.removeLast()
                if !draft.currentTargets.isEmpty { draft.currentTargets.removeLast() }
            }
            draft.phase = .pickingTargets
            iterationDraft = draft
            status.message = "已退回上一步"
            canvasChanged.send()
            return true
        }
    }

    /// 校验迭代深度表达式（支持数字、滑块名和表达式，须 >= 0）
    func iterationDepthError(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "请输入深度（数字或滑块名）" }
        guard let e = try? ExprParser.parse(t) else { return "表达式不正确" }
        guard let v = try? e.evaluate(EvalContext(variables: solved.variables)), v.isFinite else {
            return "无法计算（滑块名字写对了吗？）"
        }
        guard v >= -1e-9 else { return "深度不能为负数" }
        return nil
    }

    /// 把一组对应格式化成“A→E, B→F …”
    func iterationMapSummary(_ pairs: [IterationPair]) -> String {
        pairs.map { "\(sketch[$0.source]?.name ?? "?")→\(sketch[$0.target]?.name ?? "?")" }.joined(separator: ", ")
    }

    /// 修改已有迭代对象并记撤销（若触发截断则在状态栏提示）
    func editIteration(_ id: UUID, action: String, coalesce: Bool = false, _ body: (inout IterationSpec) -> Void) {
        edit([id], action: action, coalesce: coalesce) { obj in
            guard case .iteration(var spec) = obj.definition else { return }
            body(&spec)
            obj.definition = .iteration(spec)
        }
        if case .iterationCopies(let ig)? = geometry[id], let notice = ig.truncationNotice {
            status.message = notice
        }
    }

    /// 绘制迭代工具配对时的虚线小箭头与高亮圈
    private func drawIterationOverlay(_ draft: IterationDraft, in ctx: CGContext) {
        let vp = viewport
        let g = geometry
        ctx.saveGState()

        func drawArrow(from a: Vec2, to b: Vec2, alpha: Double) {
            let sa = vp.toScreen(a), sb = vp.toScreen(b)
            let dx = sb.x - sa.x, dy = sb.y - sa.y
            let dist = hypot(dx, dy)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(alpha))
            ctx.setFillColor(SketchRenderer.accent.withAlpha(alpha))
            if dist < 4 {
                // 原象与象点重合（如谢尔宾斯基里的 A→A）：画一个虚线圆环标记自映射
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [3, 2.5])
                ctx.strokeEllipse(in: CGRect(x: sa.x - 10, y: sa.y - 10, width: 20, height: 20))
                return
            }
            let ux = dx / dist, uy = dy / dist
            let start = CGPoint(x: sa.x + ux * 6, y: sa.y + uy * 6)
            let tip = CGPoint(x: sb.x - ux * 6, y: sb.y - uy * 6)
            let arrowLen: CGFloat = min(9, max(5, dist * 0.25))
            let half: CGFloat = arrowLen * 0.45
            let base = CGPoint(x: tip.x - ux * arrowLen, y: tip.y - uy * arrowLen)
            let nx = -uy, ny = ux
            // 虚线箭杆
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.move(to: start)
            ctx.addLine(to: base)
            ctx.strokePath()
            // 实心小箭头
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.addLines(between: [
                tip,
                CGPoint(x: base.x + nx * half, y: base.y + ny * half),
                CGPoint(x: base.x - nx * half, y: base.y - ny * half),
            ])
            ctx.closePath()
            ctx.fillPath()
        }

        // 已配好的历史对应组（略淡）
        for group in draft.completedTargetGroups {
            for (s, t) in zip(draft.sources, group) {
                if let pa = g[s]?.asPoint, let pb = g[t]?.asPoint {
                    drawArrow(from: pa, to: pb, alpha: 0.45)
                }
            }
        }
        // 当前正在配的这一组（醒目）
        for (s, t) in zip(draft.sources, draft.currentTargets) {
            if let pa = g[s]?.asPoint, let pb = g[t]?.asPoint {
                drawArrow(from: pa, to: pb, alpha: 0.92)
            }
        }
        // 标出当前正在寻找象点的原象点，以及指向鼠标的淡虚线
        if draft.phase == .pickingTargets, draft.currentTargets.count < draft.sources.count,
           let cur = g[draft.sources[draft.currentTargets.count]]?.asPoint {
            let sc = vp.toScreen(cur)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.95))
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.strokeEllipse(in: CGRect(x: sc.x - 10, y: sc.y - 10, width: 20, height: 20))
            if let m = mouseScreen {
                ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.45))
                ctx.setLineWidth(1.2)
                ctx.setLineDash(phase: 0, lengths: [4, 4])
                ctx.move(to: sc)
                ctx.addLine(to: m)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// 命中检测：点在迭代副本的任一笔上即可选中该迭代对象（优先级略低于原图控制点）
    private func hitIteration(_ ig: IterationGeom, to p: CGPoint, vp: Viewport) -> (Int, Double)? {
        let copies = ig.visibleCopies
        guard !copies.isEmpty else { return nil }
        let byId = Dictionary(sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var best: (Int, Double)?
        func consider(_ pr: Int, _ dist: Double) {
            if best == nil || pr < best!.0 || (pr == best!.0 && dist < best!.1) {
                best = (pr, dist)
            }
        }
        for copy in copies {
            for item in copy.items {
                let st = byId[item.sourceID]?.style ?? Style(color: .ink)
                switch item.geometry {
                case .point(let w):
                    guard st.showDot else { continue }
                    let d = Double(vp.toScreen(w).distance(to: p))
                    if d <= st.pointSize + 5 { consider(1, d) }
                case .line(let l):
                    let d = vp.toScreen(l).distance(to: p.vec)
                    if d <= 6 { consider(1, d) }
                case .circle(let c, let r):
                    let d = abs(Double(vp.toScreen(c).distance(to: p)) - r * vp.scale)
                    if d <= 6 { consider(1, d) }
                case .polygon(let pts):
                    let sp = pts.map { vp.toScreen($0).vec }
                    var dmin = Double.infinity
                    for i in sp.indices {
                        let e = LineGeom(p: sp[i], q: sp[(i + 1) % sp.count], kind: .segment)
                        dmin = min(dmin, e.distance(to: p.vec))
                    }
                    if dmin <= 6 { consider(1, dmin) }
                    else if GeoMath.polygonContains(sp, p.vec) { consider(2, 0.5) }
                case .fill(let f):
                    if f.contains(vp.toWorld(p)) { consider(2, 1.5) }
                case .function(let f):
                    if let d = functionDistance(f, to: p, vp), d <= 6 { consider(1, d) }
                case .conic, .arc, .polyline:
                    if let d = curveScreenDistance(item.geometry, to: p, vp), d <= 6 { consider(1, d) }
                    else if case .arc(let a) = item.geometry, a.sector, a.contains(point: vp.toWorld(p)),
                            vp.toWorld(p).distance(to: a.center) <= a.radius {
                        consider(2, 0.5)
                    }
                case .angle(let a):
                    let c = vp.toScreen(a.vertex)
                    let d = Double(c.distance(to: p))
                    if d <= a.radius + 4 && d > 3 { consider(2, d) }
                case .solid(let sg):
                    var dmin = Double.infinity
                    for seg in sg.segments {
                        let e = LineGeom(p: vp.toScreen(seg.a).vec, q: vp.toScreen(seg.b).vec, kind: .segment)
                        dmin = min(dmin, e.distance(to: p.vec))
                    }
                    if dmin <= 6 { consider(1, dmin) }
                default:
                    break
                }
                if let b = best, b.0 == 1, b.1 < 1.0 { return b }
            }
        }
        return best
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
