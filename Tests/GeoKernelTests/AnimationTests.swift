import Foundation
import Testing
@testable import GeoKernel

/// 第 9 批：动画的一步怎么走
struct AnimationTests {
    let view = Animator.View(lo: Vec2(-10, -6), hi: Vec2(10, 6), scale: 50)

    func run(_ def: Definition, _ spec: AnimationSpec, _ range: Animator.Range, rate: Double? = 50, seconds: Double, dt: Double = 1.0 / 60)
        -> (def: Definition, finished: Bool, path: [Double]) {
        var d = def, st = Animator.State(), path: [Double] = []
        var t = 0.0
        while t < seconds {
            let r = Animator.step(d, spec: spec, state: st, range: range, rate: rate, dt: dt)
            d = r.definition; st = r.state; path.append(Animator.parameter(d)!)
            if r.finished { return (d, true, path) }
            t += dt
        }
        return (d, false, path)
    }

    @Test func circlesGoAroundCounterclockwiseByDefault() {
        let c = UUID()
        let r = Animator.range(.pointOnCircle(circle: c, angle: 0), spec: AnimationSpec(), geometry: [:], view: view)!
        #expect(r.closed)
        // 半径 2（屏幕上 100 点）：每弧度 100 点，中速每秒走 1 弧度
        let out = run(.pointOnCircle(circle: c, angle: 0), AnimationSpec(), r, rate: 100, seconds: 1)
        #expect(abs(out.path.last! - 1) < 0.05)
        #expect(zip(out.path, out.path.dropFirst()).allSatisfy { $1 > $0 })
    }

    @Test func onceStopsAfterOneTurnBackAtTheStart() {
        let c = UUID()
        let r = Animator.Range(lo: 0, hi: 2 * .pi, closed: true)
        let out = run(.pointOnCircle(circle: c, angle: 1), AnimationSpec(once: true), r, rate: 100, seconds: 20)
        #expect(out.finished)
        #expect(abs(Animator.parameter(out.def)! - 1) < 1e-9)
    }

    @Test func segmentsBounceAndOnceIsOneRoundTrip() {
        let l = UUID()
        let r = Animator.Range(lo: 0, hi: 1, closed: false)
        let out = run(.pointOnLine(line: l, t: 0.5), AnimationSpec(), r, rate: 200, seconds: 6)
        #expect(out.path.max()! > 0.99 && out.path.min()! < 0.01)   // 两头都到了
        let once = run(.pointOnLine(line: l, t: 0.5), AnimationSpec(once: true), r, rate: 200, seconds: 20)
        #expect(once.finished && abs(Animator.parameter(once.def)! - 0.5) < 1e-9)
        #expect(once.path.max()! > 0.99 && once.path.min()! < 0.01)
    }

    @Test func forwardWrapsAndBackwardGoesTheOtherWay() {
        let l = UUID()
        let r = Animator.Range(lo: 0, hi: 1, closed: false)
        let fwd = run(.pointOnLine(line: l, t: 0.9), AnimationSpec(direction: .forward), r, rate: 200, seconds: 0.5)
        #expect(fwd.path.contains { $0 < 0.2 })                      // 走到头从起点重来
        let back = run(.pointOnLine(line: l, t: 0.5), AnimationSpec(direction: .backward, once: true), r, rate: 200, seconds: 5)
        #expect(back.finished && Animator.parameter(back.def)! == 0)
    }

    /// 长短不同的线段，屏幕上一样快
    @Test func pathsMoveAtTheSameScreenSpeed() {
        let l = UUID()
        let r = Animator.Range(lo: 0, hi: 1, closed: false)
        // 长 400 点和 100 点的线段：1/4 秒都走 25 点
        let long = run(.pointOnLine(line: l, t: 0.2), AnimationSpec(), r, rate: 400, seconds: 0.25)
        let short = run(.pointOnLine(line: l, t: 0.2), AnimationSpec(), r, rate: 100, seconds: 0.25)
        let dl = (Animator.parameter(long.def)! - 0.2) * 400, ds = (Animator.parameter(short.def)! - 0.2) * 100
        #expect(abs(dl - ds) < 2 && abs(dl - 25) < 2)
    }

    @Test func slidersUseTheirRangeOrTheChosenPart() {
        let def = Definition.slider(value: 0, min: -5, max: 5, step: 0, x: 0, y: 0)
        let r = Animator.range(def, spec: AnimationSpec(from: 1, to: 2), geometry: [:], view: view)!
        #expect(r.lo == 1 && r.hi == 2)
        // 4 秒一趟（速度 2：2 秒），只在 1…2 之间
        let out = run(def, AnimationSpec(speed: 2, from: 1, to: 2), r, rate: nil, seconds: 3)
        #expect(out.path.allSatisfy { $0 >= 1 && $0 <= 2 })
    }

    @Test func linesMoveInsideTheVisiblePart() {
        let a = UUID()
        let g: [UUID: Geometry] = [a: .line(LineGeom(p: Vec2(0, 0), q: Vec2(1, 0), kind: .line))]
        let r = Animator.range(.pointOnLine(line: a, t: 0), spec: AnimationSpec(), geometry: g, view: view)!
        #expect(abs(r.lo + 10) < 1e-9 && abs(r.hi - 10) < 1e-9)
    }

    @Test func specsSurviveFilesAndScripts() throws {
        var s = Sketch()
        let k = s.add(.slider(value: 1, min: 0, max: 3, step: 0, x: 0, y: 0), name: "k")
        s[k]?.animation = AnimationSpec(direction: .forward, speed: 2.5, once: true, from: 0.5, to: 2, autoplay: true)
        let back = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s))
        #expect(back[k]?.animation == s[k]?.animation)
        let script = ConstructionScript.export(s.objects)
        #expect(script.contains("animDir=forward") && script.contains("autoplay"))
        let parsed = try ConstructionScript.parse(script)
        #expect(parsed.first?.animation == s[k]?.animation)
        // 旧文件没有这个字段
        let old = #"{"id":"\#(UUID().uuidString)","name":"P","definition":{"freePoint":{"x":0,"y":0}}}"#
        #expect(try JSONDecoder().decode(GeoObject.self, from: Data(old.utf8)).animation == nil)
    }
}

/// 拖动、动画时标签沿用上一帧的方向，不碰到东西就不换边
struct StickyLabelTests {
    @Test func previousDirectionIsKeptWhenFree() {
        let id = UUID()
        var r = LabelLayout.Request(id: id, anchor: Vec2(200, 200), size: Vec2(12, 14), gap: 4)
        let ob = LabelLayout.Obstacles(view: .init(x: 0, y: 0, w: 400, h: 400))
        var dirs: [UUID: Vec2] = [:]
        let fresh = LabelLayout.place([r], around: ob, directions: &dirs)[id]!
        r.previous = Vec2(-1, -1).normalized
        let sticky = LabelLayout.place([r], around: ob, directions: &dirs)[id]!
        #expect(sticky.x < 200 && sticky.y < 200 && fresh.x > 200)
        #expect(dirs[id] == Vec2(-1, -1).normalized)
        // 原来的方向被线挡住了：换边
        var blocked = ob
        blocked.segments = [.init(Vec2(150, 190), Vec2(194, 190))]
        let moved = LabelLayout.place([r], around: blocked, directions: &dirs)[id]!
        #expect(moved != sticky)
    }

    /// 换边时绕着点转过去，每帧转的角度有上限，不会一下跳到另一边
    @Test func labelTurnsSmoothlyWhenBlocked() {
        let id = UUID(), p = Vec2(200, 200)
        var ob = LabelLayout.Obstacles(view: .init(x: 0, y: 0, w: 400, h: 400))
        var r = LabelLayout.Request(id: id, anchor: p, size: Vec2(12, 14), gap: 4)
        r.frame = Vec2(1, 0)
        var dirs: [UUID: Vec2] = [:]
        _ = LabelLayout.place([r], around: ob, directions: &dirs)
        #expect(LabelLayout.rotate(dirs[id]!, by: r.frame!).dot(Vec2(1, 0)) > 0.99)   // 先在正外侧
        // 正外侧来了一条线：之后每帧最多转 maxTurn，直到躲开
        ob.segments = [.init(p + Vec2(4, 0), p + Vec2(80, 0))]
        var last = LabelLayout.rotate(dirs[id]!, by: r.frame!)
        for _ in 0..<40 {
            r.previous = dirs[id]
            _ = LabelLayout.place([r], around: ob, directions: &dirs)
            let now = LabelLayout.rotate(dirs[id]!, by: r.frame!)
            #expect(abs(LabelLayout.angle(from: last, to: now)) <= LabelLayout.maxTurn + 1e-9)
            last = now
        }
        #expect(abs(last.y) > 0.4)   // 最后躲到了线的上方或下方
    }

    /// 圆上的点转一圈：标签跟着转，一直在圆外，不会转进圆里再弹到另一边
    @Test func labelFollowsPointAroundCircle() {
        let id = UUID(), c = Vec2(200, 200), R = 80.0
        var ob = LabelLayout.Obstacles(view: .init(x: 0, y: 0, w: 400, h: 400))
        let n = 96
        for i in 0..<n {
            let a = Double(i) / Double(n) * 2 * .pi, b = Double(i + 1) / Double(n) * 2 * .pi
            ob.segments.append(.init(c + Vec2(cos(a), sin(a)) * R, c + Vec2(cos(b), sin(b)) * R))
        }
        var dirs: [UUID: Vec2] = [:]
        var lastAbs: Vec2?
        for k in 0...144 {
            let t = Double(k) / 144 * 2 * .pi
            let p = c + Vec2(cos(t), sin(t)) * R
            var r = LabelLayout.Request(id: id, anchor: p, size: Vec2(12, 14), gap: 4)
            r.frame = Vec2(cos(t), sin(t))
            r.previous = k == 0 ? nil : dirs[id]
            let o = LabelLayout.place([r], around: ob, directions: &dirs)[id]!
            let mid = o + Vec2(6, 7)
            #expect(mid.distance(to: c) > R + 3, "第 \(k) 步标签进了圆里")
            // 存的是相对法线的方向；换回绝对方向，每步转的角度不超过点转过的角度太多（不跳边）
            let abs = LabelLayout.rotate(dirs[id]!, by: r.frame!)
            if let l = lastAbs { #expect(l.dot(abs) > cos(.pi / 6), "第 \(k) 步标签跳了") }
            lastAbs = abs
            // 没有别的东西挡着：标签在法线外侧附近（不是斜贴着圆走）
            if k > 20 { #expect(abs.dot(r.frame!) > cos(.pi / 4), "第 \(k) 步标签偏到圆的切线方向了") }
        }
    }
}
