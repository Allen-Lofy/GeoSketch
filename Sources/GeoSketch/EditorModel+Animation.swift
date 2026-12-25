import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 滑块与动画

    /// 滑块名是否可用（会作为变量名出现在表达式里）
    func sliderNameProblem(_ name: String, excluding id: UUID? = nil) -> String? {
        guard let first = name.first, first.isLetter,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return "名字需以字母开头，只能含字母、数字和下划线" }
        if Self.reservedNames.contains(name) { return "“\(name)”是保留字（x、y、t、e、pi）" }
        if ExprParser.isBuiltinFunction(name) {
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
        let maxRows = max(1, Int(limited: (height - topMargin - bottomMargin) / rowPitch) + 1)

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

    func setSliderValue(_ id: UUID, screenX x: CGFloat) {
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

    func updateTimer() {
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

    // MARK: - 时间轴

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

    func recordTraces() {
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
}
