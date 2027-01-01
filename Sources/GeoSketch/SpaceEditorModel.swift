import AppKit
import SwiftUI
import Combine
import GeoKernel

enum SpaceActiveSheet: Identifiable {
    case solid(at: Vec3)
    case presets
    case extrude(polygon: UUID)
    case threeViews
    case measurement([EditorModel.Measurement], at: CGPoint)
    case record
    /// 曲面、空间曲线的式子；edit 是正在改的对象
    case surface(edit: UUID?)

    var id: String {
        switch self {
        case .solid: return "solid"
        case .presets: return "presets"
        case .extrude: return "extrude"
        case .threeViews: return "threeViews"
        case .measurement: return "measurement"
        case .record: return "record"
        case .surface: return "surface"
        }
    }
}

/// 每个窗口一个。屏幕坐标原点在画布左下，鼠标事件和 SpacePlan 共用 viewSize。
@MainActor
final class SpaceEditorModel: ObservableObject {
    let document: SketchDocument
    var undoManager: UndoManager?
    let status = StatusModel()
    let canvasChanged = ObservableObjectPublisher()
    private var subscription: AnyCancellable?

    @Published var tool: SpaceTool = .select {
        didSet {
            guard tool != oldValue else { return }
            cancelSession()
            status.message = nil
            // 常用图形：直接打开选择窗口，不用先点画布
            if tool == .preset { tool = .select; activeSheet = .presets }
            if tool == .surface { tool = .select; activeSheet = .surface(edit: nil) }
            if tool == .threeViews { tool = .select; showThreeViews() }
        }
    }
    /// 按着鼠标时先只重画画布，松手再刷新面板：按下、松开各重建一次，点起来就顿两下
    var selection: Set<UUID> = [] {
        willSet {
            guard newValue != selection else { return }
            if pressing { canvasChanged.send(); refreshPanelsLater() } else { objectWillChange.send() }
        }
    }
    /// 只影响画布，面板用不到：不用 @Published，免得鼠标每划过一个对象就重建一次面板
    var hover: UUID? { willSet { if newValue != hover { canvasChanged.send() } } }
    var pending: [UUID] = [] {
        willSet {
            guard newValue != pending else { return }
            if pressing { canvasChanged.send(); refreshPanelsLater() } else { objectWillChange.send() }
        }
    }
    @Published var activeSheet: SpaceActiveSheet? { didSet { if activeSheet != nil { pressing = false } } }
    @Published var editRequest: LabelEditRequest? { didSet { if editRequest != nil { pressing = false } } }
    var viewSize = CGSize(width: 800, height: 600) {
        didSet { if viewSize != oldValue { canvasChanged.send() } }
    }
    var mouseScreen: CGPoint?
    var pressing = false
    var drag: Drag?
    var dragShift = false
    var moved = false
    var rotated = false
    /// 多步工具临时放下的点随场景一起显示，完成时与结果一次写入文档。
    var draft: [SpaceObject] = []
    var draftSteps: [Int] = []
    var sectionSolid: UUID?
    /// 偏好设置（测试时可以换成独立的一份）
    var settings = SettingsStore.shared
    /// 按住的修饰键（暂停吸附用）
    var modifiers: NSEvent.ModifierFlags = [] { didSet { if modifiers != oldValue { canvasChanged.send() } } }
    /// 拖动时的对齐参考线
    var dragGuides: [SpaceGeometry] = []
    var lastSnapKey: String?
    /// 吸住的位置和说明：画布上画一个圈，旁边写吸到了什么
    var snapMark: (point: Vec3, hint: String?)?
    let labelMemory = SpaceRenderer.LabelMemory()
    /// 正在播放展开的过程
    var netTimer: Timer?
    @Published var showMotion = false
    /// 正在播放：从哪个样子、什么时候开始的，已经走了几秒
    var playing: (scene: SpaceScene, time: Double, last: Date)?
    var motionTimer: Timer?
    var motionBase: (scene: UUID, objects: [SpaceObject], geometry: [UUID: SpaceGeometry])?
    var hint: String { tool.hint(step: pending.count) }
    var highlighted: Set<UUID> { selection.union(pending) }
    private var undoGroup: String?
    /// ⌘K：打开 / 关闭 AI 助手
    @Published var assistantRequest = 0
    /// 题目栏（ProblemBoard.swift）
    @Published var problemOpen: Bool?
    var selectedObjects: [SpaceObject] { scene.objects.filter { selection.contains($0.id) } }

    /// 斜二测，原点在画布中间偏下：只画正半轴时图形大多在上方
    nonisolated static var defaultView: SpaceView { .standard }
    /// 100% 时一个单位在屏幕上的长度。默认的立体棱长为 2，大约占画布的四分之一
    nonisolated static let baseScale = 70.0
    nonisolated static func freshScene(_ name: String = "场景 1") -> SpaceScene {
        SpaceScene(name: name, view: defaultView, axes: SpaceAxes(showGrid: true))
    }

    /// 面板（属性栏、工具栏……）跟着 objectWillChange 刷新，重建一次要几十毫秒，
    /// 所以转动、缩放、平移、拖动时不跟着每帧刷新：停下来或松手才刷新
    private var panelsDue: Date?
    static let panelDelay = 0.12
    /// 正在连续转动、缩放、平移视角：只重画画布和状态栏，面板停下后再刷新
    private var changingView = false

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
    func refreshPanels() { panelsDue = nil; objectWillChange.send() }

    private func documentWillChange() {
        canvasChanged.send()
        // 转动、缩放、平移视角：只有状态栏要马上跟着变
        if changingView { status.objectWillChange.send(); refreshPanelsLater(); return }
        if isDragging { refreshPanelsLater() } else { refreshPanels() }
    }

    init(document: SketchDocument) {
        self.document = document
        let initial = board
        if document.sketch.space != initial { document.sketch.space = initial }
        subscription = document.objectWillChange.sink { [weak self] _ in
            self?.documentWillChange()
        }
    }

    var sketch: Sketch { document.sketch }
    var board: SpaceBoard {
        guard var b = sketch.space, !b.scenes.isEmpty else { return SpaceBoard(scenes: [Self.freshScene()]) }
        if !b.scenes.indices.contains(b.current) { b.current = 0 }
        return b
    }
    var currentSceneIndex: Int { board.current }
    var scene: SpaceScene {
        let b = board
        var s = b.scenes[b.current]
        if !draft.isEmpty { s.objects += draft }
        return s
    }
    var view: SpaceView { scene.view }
    func object(_ id: UUID) -> SpaceObject? { scene.objects.first { $0.id == id } }

    // 视角和坐标轴不参与求解。直接比较值也能捕捉外部换文档、编辑滑块等修改。
    private var solvedObjects: [SpaceObject]?
    private var solved: [UUID: SpaceGeometry] = [:]
    private var cachedPlan: (scene: SpaceScene, size: CGSize, value: SpacePlan)?

    var geometry: [UUID: SpaceGeometry] {
        let s = scene
        if solvedObjects != s.objects {
            solved = SpaceSolver.solve(s)
            solvedObjects = s.objects
        }
        return solved
    }
    var evalContext: EvalContext { .of(scene, geometry: geometry) }
    var plan: SpacePlan { plan(for: viewSize) }
    func plan(for size: CGSize) -> SpacePlan {
        let s = scene
        if let c = cachedPlan, c.size == size, c.scene == s { return c.value }
        let value = SpacePlan.build(s, geometry, s.view, size)
        cachedPlan = (s, size, value)
        return value
    }

    // MARK: - 撤销和场景

    func registerUndo(from old: SpaceBoard, action: String) {
        guard old != board else { return }
        undoGroup = nil
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.restore(old, action: action) }
        }
        undoManager?.setActionName(action)
    }

    private func restore(_ target: SpaceBoard, action: String) {
        cancelSession()
        stopMotion()
        let current = board
        var b = target
        // 每个场景独立保留撤销时的视角，删除后恢复的场景沿用快照。
        for i in b.scenes.indices {
            if let live = current.scenes.first(where: { $0.id == b.scenes[i].id }) {
                b.scenes[i].view = live.view
                b.scenes[i].axes = live.axes
            }
        }
        document.sketch.space = b
        selection.formIntersection(scene.objects.map(\.id))
        registerUndo(from: current, action: action)
    }

    private func changeBoard(_ action: String, _ body: (inout SpaceBoard) -> Void) {
        stopMotion()
        let old = board
        var b = old
        body(&b)
        guard b != old else { return }
        if old.scenes[old.current].id != b.scenes[b.current].id {
            cancelSession()
            selection = []
        }
        document.sketch.space = b
        registerUndo(from: old, action: action)
    }

    func perform(_ action: String, _ body: (inout SpaceScene) -> Void) {
        changeBoard(action) { body(&$0.scenes[$0.current]) }
    }

    /// 换上改好的场景（AI 助手用）。同一组的几次修改合成一步撤销，中间用户自己改过或撤销过就另起一步；
    /// 视角、坐标轴和平时一样不记撤销
    func perform(_ action: String, group: String, scene: SpaceScene) {
        stopMotion()
        let old = board
        var b = old
        guard let i = b.scenes.firstIndex(where: { $0.id == scene.id }), b.scenes[i] != scene else { return }
        b.scenes[i] = scene
        let had = Set(old.scenes[i].objects.map(\.id)), gone = had.subtracting(scene.objects.map(\.id))
        // 画到一半的步骤用到了被删的对象
        if !gone.isEmpty, !pending.isEmpty || drag != nil { cancelSession() }
        document.sketch.space = b
        if i == b.current { selection.subtract(gone) }
        guard b.figuresOnly != old.figuresOnly else { return }
        if undoGroup != group { registerUndo(from: old, action: action) }
        undoGroup = group
    }

    func addScene(name: String? = nil) {
        changeBoard("新建场景") { b in
            var n = b.scenes.count + 1
            while b.scenes.contains(where: { $0.name == "场景 \(n)" }) { n += 1 }
            b.scenes.append(Self.freshScene(name ?? "场景 \(n)"))
            b.current = b.scenes.count - 1
        }
    }

    /// 别处拷来的场景，重名时改名
    func addScenes(_ scenes: [SpaceScene]) {
        changeBoard("粘贴场景") { b in
            for var s in scenes {
                // 默认的名字顺延编号，自己起的名字加“副本”
                let numbered = s.name.hasPrefix("场景 ")
                var n = 1
                while b.scenes.contains(where: { $0.name == s.name }) {
                    if numbered { s.name = "场景 \(n)"; n += 1 } else { s.name += " 副本" }
                }
                b.scenes.append(s)
            }
            b.current = b.scenes.count - 1
        }
    }

    func renameScene(_ index: Int, to name: String) {
        let s = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, board.scenes.indices.contains(index) else { return }
        changeBoard("重命名场景") { $0.scenes[index].name = s }
    }

    func duplicateScene(_ index: Int) {
        guard board.scenes.indices.contains(index) else { return }
        changeBoard("复制场景") { b in
            var s = b.scenes[index]
            // 引用仅在场景内解析，保留对象编号可完整保留依赖和表达式。
            s.id = UUID()
            s.name += " 副本"
            b.scenes.insert(s, at: index + 1)
            b.current = index + 1
        }
    }

    func deleteScene(_ index: Int) {
        guard board.scenes.count > 1, board.scenes.indices.contains(index) else { return }
        changeBoard("删除场景") { b in
            b.scenes.remove(at: index)
            b.current = index < b.current ? b.current - 1 : min(b.current, b.scenes.count - 1)
        }
    }

    func moveScene(_ from: Int, to: Int) {
        guard from != to, board.scenes.indices.contains(from), board.scenes.indices.contains(to) else { return }
        changeBoard("移动场景") { b in
            let id = b.scenes[b.current].id
            b.scenes.insert(b.scenes.remove(at: from), at: to)
            b.current = b.scenes.firstIndex { $0.id == id } ?? 0
        }
    }

    func selectScene(_ index: Int) {
        guard board.scenes.indices.contains(index) else { return }
        stopMotion()
        changeBoard("切换场景") { $0.current = index }
    }

    // MARK: - 视角（写入文档，不记撤销）

    func updateScene(_ body: (inout SpaceScene) -> Void) {
        var b = board
        body(&b.scenes[b.current])
        document.sketch.space = b
    }

    private func changeView(_ body: (inout SpaceView) -> Void) {
        changingView = true
        defer { changingView = false }
        updateScene { body(&$0.view) }
    }

    func setView(_ v: SpaceView) { updateScene { $0.view = v } }
    func setAxes(_ axes: SpaceAxes) { updateScene { $0.axes = axes } }
    func setPreset(_ preset: SpaceView.Preset) {
        playing?.scene.view.apply(preset)
        updateScene { $0.view.apply(preset) } }
    func setProjection(_ projection: SpaceView.Projection) { updateScene { $0.view.projection = projection } }
    func toggleAxes() { updateScene { $0.axes.showAxes.toggle() } }
    func toggleGrid() { updateScene { $0.axes.showGrid.toggle() } }
    /// 回到斜二测，图形放在画布中间；放不下时缩小
    func resetView() { setView(fitted(Self.defaultView, plane: (.zero, .unitX), enlarge: false)) }

    /// 适应画面（⌘0）：角度不变，图形正好放满，会放大也会缩小
    func zoomToFit() {
        var v = view
        // 标注、箭头的大小不随缩放变，透视时远近也有影响：来回算几次
        for _ in 0..<4 { v = fitted(v, plane: (v.center, v.screenNormal), enlarge: true) }
        setView(v)
    }

    /// 图形超出画布时缩放到看得全（打开 GeoGebra 文件时用）
    func zoomToFitIfOffscreen() {
        let big = CGSize(width: viewSize.width + 20000, height: viewSize.height + 20000)
        guard viewSize.width > 10, let r = SpaceExportCore.contentRect(SpacePlan.build(scene, geometry, view, big), size: big),
              !CGRect(x: 10000, y: 10000, width: viewSize.width, height: viewSize.height).contains(r) else { return }
        zoomToFit()
    }

    private func fitted(_ start: SpaceView, plane: (Vec3, Vec3), enlarge: Bool) -> SpaceView {
        var v = start
        guard scene.objects.contains(where: { !$0.hidden && $0.definition.kind != .text && $0.definition.kind != .slider }) else { return enlarge ? Self.defaultView : v }
        // 在一张大画布上排一遍，得到没被裁掉的范围
        let big = CGSize(width: viewSize.width + 20000, height: viewSize.height + 20000)
        if let r = SpaceExportCore.contentRect(SpacePlan.build(scene, geometry, v, big), size: big) {
            let k = min(enlarge ? .infinity : 1, viewSize.width / r.width, viewSize.height / r.height)
            if let c = v.unproject(CGPoint(x: r.midX, y: r.midY), in: big, onPlane: plane.0, normal: plane.1) { v.center = c }
            v.scale = min(5000, max(2, v.scale * k))
        }
        return v
    }

    func rotate(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        var v = view
        if playing != nil {
            // 边转边改角度
            playing!.scene.view.yaw += dx * 0.5
            playing!.scene.view.pitch = settings.value.constrainedPitch(playing!.scene.view.pitch + dy * 0.5)
        }
        if v.preset == .oblique { status.message = "已切换到自由视角" }
        // 内核为斜二测保存了沿同一视线开始旋转所需的角度，写入角度会清除预设。
        v.yaw += dx * 0.5
        v.pitch = settings.value.constrainedPitch(v.pitch + dy * 0.5)
        changeView { $0 = v }
    }

    func pan(byScreen d: CGSize) {
        let v = view
        let p = CGPoint(x: viewSize.width / 2 - d.width, y: viewSize.height / 2 - d.height)
        if let center = v.unproject(p, in: viewSize, onPlane: v.center, normal: v.screenNormal) {
            changeView { $0.center = center }
        }
    }

    func zoom(by factor: Double, around point: CGPoint? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        var v = view
        let scale = min(5000, max(2, v.scale * factor))
        if let point, let anchor = v.unproject(point, in: viewSize, onPlane: v.center, normal: v.screenNormal) {
            v.center = anchor + (v.center - anchor) * (v.scale / scale)
        }
        v.scale = scale
        changeView { $0 = v }
    }

    /// 放大 / 缩小一档，档位和二维画板一样
    func zoomStep(_ up: Bool, around p: CGPoint? = nil) {
        let cur = view.scale / Self.baseScale * 100, next = EditorModel.nextZoom(cur, up: up)
        if up ? next > cur : next < cur { zoom(by: next / cur, around: p) }
    }

    func scroll(deltaY: Double, at p: CGPoint) { zoom(by: exp(deltaY * 0.01), around: p) }
}

extension SpaceBoard {
    /// 不带视角和坐标轴：这两样不参与撤销
    var figuresOnly: SpaceBoard {
        var b = self
        for i in b.scenes.indices { b.scenes[i].view = .standard; b.scenes[i].axes = SpaceAxes() }
        return b
    }
}
