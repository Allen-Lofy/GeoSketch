import AppKit
import GeoKernel

/// 三维画板的运动控制台：视角转动、滑块、线上和棱上的点、展开图。Mac 和网页共用
extension SpaceEditorModel {
    var tracks: [SpaceTrack] { scene.tracks }
    var isPlaying: Bool { playing != nil }

    /// 还能加进来的（视角除外）；选中的排在前面
    var movable: [SpaceObject] {
        let s = scene, added = Set(s.motion.compactMap(\.target))
        let all = s.objects.filter { !added.contains($0.id) && s.canMove($0) }
        return all.filter { selection.contains($0.id) } + all.filter { !selection.contains($0.id) }
    }

    func trackName(_ t: SpaceTrack) -> String { t.target.map { object($0)?.name ?? "" } ?? "视角" }

    /// target 为 nil 时加视角转动
    func addTrack(_ target: UUID?) {
        guard !scene.motion.contains(where: { $0.target == target }) else { return }
        let slider = target.flatMap(object).map { $0.definition.kind == .slider } ?? false
        let net = target.flatMap(object)?.definition.isNet ?? false
        editTracks { $0.append(SpaceTrack(target: target, seconds: target == nil ? 8 : slider || net ? 3 : 4, mode: target == nil ? .loop : .bounce)) }
    }
    func removeTrack(_ t: SpaceTrack) { editTracks { $0.removeAll { $0.target == t.target } } }
    func editTrack(_ t: SpaceTrack, _ body: (inout SpaceTrack) -> Void) {
        editTracks { list in if let i = list.firstIndex(where: { $0.target == t.target }) { body(&list[i]) } }
    }
    private func editTracks(_ body: (inout [SpaceTrack]) -> Void) {
        let play = isPlaying
        stopMotion()
        perform("运动设置") { body(&$0.motion) }
        if play, !tracks.isEmpty { playMotion() }
    }

    func playMotion() {
        stopMotion()
        stopNet()
        cancelSession()
        if tracks.isEmpty { addTrack(nil) }
        playing = (scene, 0, Date())
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.motionTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        motionTimer = t
        objectWillChange.send()
    }

    private func motionTick() {
        guard var p = playing else { return }
        let now = Date()
        // 卡住（切走窗口）时不跳
        p.time += min(0.1, now.timeIntervalSince(p.last))
        p.last = now
        playing = p
        let done = p.scene.tracks.allSatisfy { $0.mode == .once } && p.time >= p.scene.motionLength
        show(p.scene.moved(to: done ? p.scene.motionLength : p.time, motionGeometry(p.scene)))
        if done { stopMotion() }
    }

    /// 从 playing 的样子求出来的几何。动的只是参数，每帧不重求
    private func motionGeometry(_ s: SpaceScene) -> [UUID: SpaceGeometry] {
        if motionBase?.scene != s.id || motionBase?.objects != s.objects { motionBase = (s.id, s.objects, SpaceSolver.solve(s)) }
        return motionBase!.geometry
    }

    /// 只换会动的部分：播放时缩放、平移照常
    private func show(_ s: SpaceScene) {
        updateScene { now in
            now.objects = s.objects
            guard s.tracks.contains(where: { $0.target == nil }) else { return }
            var v = s.view
            v.scale = now.view.scale
            v.center = now.view.center
            now.view = v
        }
    }

    /// 导出动画：还没加会动的东西时，让视角转一圈
    func exportAnimation() {
        if tracks.isEmpty { addTrack(nil) }
        activeSheet = .record
    }

    /// 停在现在的位置；撤销回到播放以前
    func stopMotion() {
        guard let p = playing else { return }
        motionTimer?.invalidate()
        motionTimer = nil
        playing = nil
        var old = board
        if let i = old.scenes.firstIndex(where: { $0.id == p.scene.id }), old.scenes[i].objects != p.scene.objects {
            old.scenes[i].objects = p.scene.objects
            registerUndo(from: old, action: "动画")
        }
        objectWillChange.send()
    }

    /// 把场景转回播放前的样子（“回到开头”）
    func rewindMotion() {
        guard let p = playing else { return }
        motionTimer?.invalidate()
        motionTimer = nil
        playing = nil
        show(p.scene)
        objectWillChange.send()
    }
}

/// 录制：每一帧由时间直接算出来
@MainActor
struct SpaceClip {
    let scene: SpaceScene, size: CGSize
    private let geometry: [UUID: SpaceGeometry]
    private let axes: SpaceAxesRange
    private let memory = SpaceRenderer.LabelMemory()

    init(_ editor: SpaceEditorModel) {
        scene = editor.playing?.scene ?? editor.scene
        size = editor.viewSize
        geometry = SpaceSolver.solve(scene)
        axes = scene.axesRange(geometry)
    }

    var length: Double { scene.motionLength }

    func draw(at time: Double, in ctx: CGContext) {
        let s = scene.moved(to: time, geometry)
        let g = s.objects == scene.objects ? geometry : SpaceSolver.solve(s)
        ctx.setFillColor(CGColor.white)
        ctx.fill(CGRect(origin: .zero, size: size))
        // 坐标轴的长度固定，不跟着动点伸缩
        var r = SpaceRenderer(scene: s, geometry: g, plan: SpacePlan.build(s, g, s.view, size, axes: axes), size: size)
        r.context = .of(s, geometry: g)
        r.forExport = true
        r.memory = memory
        r.draw(in: ctx)
    }
}
