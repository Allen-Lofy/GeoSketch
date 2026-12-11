import Foundation
import Testing
@testable import GeoKernel

/// 连续变化（拖动、滑块、动画）时，交点跟着上一次的位置走，不会突然换成另一个交点
struct ContinuityTests {
    /// 一帧一帧地改，像拖动一样：每帧用上一帧（有定义时）的交点位置
    private func run(_ frames: [Sketch], points: [UUID]) -> [[UUID: Vec2]] {
        var memory: [UUID: Vec2] = [:]
        var out: [[UUID: Vec2]] = []
        for f in frames {
            let (r, _) = Solver.solve(f, following: memory)
            var seen: [UUID: Vec2] = [:]
            for id in points { if let p = r.geometry[id]?.asPoint { memory[id] = p; seen[id] = p } }
            out.append(seen)
        }
        return out
    }

    @Test func rootsBeforeItDisappearDoNotStealItsPlace() {
        // f(x) = (x − 3)(x² − k)：k 从 1 减到负数，−√k、√k 两个根消失，x = 3 这个交点应该一直在
        var s = Sketch()
        let k = s.add(.slider(value: 1, min: -2, max: 2, step: 0.1, x: 0, y: 5), name: "k")
        let axes = s.add(.axes(AxesSpec()))
        _ = s.ensureAxisLines()
        let xAxis = s.objects.first { if case .axisLine(_, 0) = $0.definition { return true }; return false }!.id
        let f = s.add(.function(expr: "(x-3)*(x^2-k)", xMin: nil, xMax: nil))
        let c = s.add(.intersection(a: f, b: xAxis, branch: 2))
        _ = axes
        #expect(Solver.evaluate(s)[c]?.asPoint.map { abs($0.x - 3) < 1e-6 } == true)

        let values = [1.0, 0.5, 0.1, -0.1, -0.5, 0.2, 1]
        let frames = values.map { v -> Sketch in
            var t = s
            t[k]?.definition = .slider(value: v, min: -2, max: 2, step: 0.1, x: 0, y: 5)
            return t
        }
        // 以前：k < 0 时只剩一个根，序号 2 没有了，交点消失
        #expect(Solver.evaluate(frames[3])[c]?.asPoint == nil)
        for (i, seen) in run(frames, points: [c]).enumerated() {
            #expect(seen[c].map { abs($0.x - 3) < 1e-6 && abs($0.y) < 1e-9 } == true, "第 \(i) 帧")
        }
    }

    @Test func intersectionComesBackOnTheSameSide() {
        // 两个半径 2 的圆，拖 B 从右边经过 A 到左边：中间两圆重合（没有交点），之后 C 应该还在上面
        var s = Sketch()
        let a = s.add(.freePoint(x: 0, y: 0), name: "A")
        let b = s.add(.freePoint(x: 2, y: 0), name: "B")
        let c1 = s.add(.circleRadius(center: a, radius: "2"))
        let c2 = s.add(.circleRadius(center: b, radius: "2"))
        let up = s.add(.intersection(a: c1, b: c2, branch: 0), name: "C")
        let down = s.add(.intersection(a: c1, b: c2, branch: 1), name: "D")
        #expect(Solver.evaluate(s)[up]!.asPoint!.y > 0)

        let xs = [2.0, 1, 0.3, 0, -0.3, -1, -2, -1, 1]
        let frames = xs.map { x -> Sketch in
            var t = s
            t[b]?.definition = .freePoint(x: x, y: 0)
            return t
        }
        // 以前：B 到了左边，C、D 对调
        #expect(Solver.evaluate(frames[5])[up]!.asPoint!.y < 0)
        for (i, seen) in run(frames, points: [up, down]).enumerated() where xs[i] != 0 {
            #expect(seen[up].map { $0.y > 0 } == true, "第 \(i) 帧 C")
            #expect(seen[down].map { $0.y < 0 } == true, "第 \(i) 帧 D")
        }
    }

    @Test func chosenBranchesAreReportedForWritingBack() {
        var s = Sketch()
        let a = s.add(.freePoint(x: 0, y: 0))
        let b = s.add(.freePoint(x: -1, y: 0))
        let c1 = s.add(.circleRadius(center: a, radius: "2"))
        let c2 = s.add(.circleRadius(center: b, radius: "2"))
        let p = s.add(.intersection(a: c1, b: c2, branch: 0))
        // 上一帧在上面；按序号 0 现在算在下面
        let (r, branches) = Solver.solve(s, following: [p: Vec2(-0.5, 1.9)])
        #expect(r.geometry[p]!.asPoint!.y > 0)
        #expect(branches == [p: 1])
        // 写回序号后，普通求解也得到同一个点
        s[p]?.definition = .intersection(a: c1, b: c2, branch: 1)
        #expect(Solver.evaluate(s)[p] == r.geometry[p])
    }

    @Test func withoutMemoryNothingChanges() {
        var s = Sketch()
        let a = s.add(.freePoint(x: 0, y: 0))
        let b = s.add(.freePoint(x: 1, y: 0))
        let c1 = s.add(.circleRadius(center: a, radius: "2"))
        let c2 = s.add(.circleRadius(center: b, radius: "2"))
        _ = s.add(.intersection(a: c1, b: c2, branch: 1))
        let (r, branches) = Solver.solve(s, following: [:])
        #expect(branches.isEmpty)
        #expect(r.geometry == Solver.evaluate(s))
    }

    @Test func pointWithoutPartnerDoesNotLandOnAnother() {
        // 两个交点，其中一个暂时没有：写回的序号不能和另一个重复
        var s = Sketch()
        let k = s.add(.slider(value: 1, min: -2, max: 2, step: 0.1, x: 0, y: 5), name: "k")
        _ = s.add(.axes(AxesSpec()))
        _ = s.ensureAxisLines()
        let xAxis = s.objects.first { if case .axisLine(_, 0) = $0.definition { return true }; return false }!.id
        let f = s.add(.function(expr: "(x-3)*(x^2-k)", xMin: nil, xMax: nil))
        let left = s.add(.intersection(a: f, b: xAxis, branch: 0))
        let three = s.add(.intersection(a: f, b: xAxis, branch: 2))
        var t = s
        t[k]?.definition = .slider(value: -1, min: -2, max: 2, step: 0.1, x: 0, y: 5)
        let memory = [left: Vec2(-1, 0), three: Vec2(3, 0)]
        let (r, branches) = Solver.solve(t, following: memory)
        #expect(r.geometry[left]?.asPoint == nil)
        #expect(r.geometry[three]!.asPoint!.x > 2.9)
        for (id, b) in branches { if case .intersection(let a, let c, _)? = t[id]?.definition { t[id]?.definition = .intersection(a: a, b: c, branch: b) } }
        let plain = Solver.evaluate(t)
        #expect(plain[left]?.asPoint == nil)   // 按写回的序号普通重算：不会叠到 x = 3 上
        #expect(plain[three]!.asPoint!.x > 2.9)
    }
}

/// 只作了其中一个交点时，别的交点也要记着
struct UndrawnIntersectionTests {
    @Test func drawnPointDoesNotStealAnotherIntersection() {
        // y = x³ − 3x 和水平线 y = c，只作最右边的交点 C。c 从 0 降到 −2.5：
        // c < −2 时最右边的交点（和中间的合并后）消失，只剩最左边的。C 应该消失，而不是跳到最左边
        var s = Sketch()
        let f = s.add(.function(expr: "x^3-3x", xMin: nil, xMax: nil))
        let p = s.add(.freePoint(x: -5, y: 0)), q = s.add(.freePoint(x: 5, y: 0))
        let l = s.add(.lineThrough(a: p, b: q, kind: .line))
        let right = s.add(.intersection(a: f, b: l, branch: 2))
        // 一帧一帧把水平线往下移（就像拖动）
        let frames = [0.0, -1, -1.5, -1.9, -2.1, -2.5, -1.5].map { y -> Sketch in
            var t = s
            t[p]?.definition = .freePoint(x: -5, y: y)
            t[q]?.definition = .freePoint(x: 5, y: y)
            return t
        }
        #expect(Solver.evaluate(frames[0])[right]!.asPoint!.x > 1.7)

        var memory = Continuity()
        var xs: [Double?] = []
        for f in frames {
            let r = Solver.solve(f, following: memory)
            memory = r.memory
            xs.append(r.result.geometry[right]?.asPoint?.x)
        }
        // 0 … −1.9：一直是最右边的交点（x > 1）
        for i in 0...3 { #expect(xs[i].map { $0 > 1 } == true, "第 \(i) 帧：\(String(describing: xs[i]))") }
        // −2.1、−2.5：自己的交点没了，C 没有定义，不会跳到最左边（x ≈ −2.1）
        #expect(xs[4] == nil && xs[5] == nil, "\(xs)")
        // 回到 −1.5：又出现在右边
        #expect(xs[6].map { $0 > 1 } == true)
    }
}

/// 切线也一样：过同一点的几条切线按切点的位置配对
struct TangentContinuityTests {
    @Test func tangentKeepsItsSideAfterPassingThroughTheCircle() {
        var s = Sketch()
        let o = s.add(.freePoint(x: 0, y: 0))
        let c = s.add(.circleRadius(center: o, radius: "1"))
        let p = s.add(.freePoint(x: 3, y: 0))
        let t0 = s.add(.tangent(curve: c, point: p, branch: 0))
        let t1 = s.add(.tangent(curve: c, point: p, branch: 1))
        let up = Solver.evaluate(s)[t0]!.asLine!.p.y > 0 ? t0 : t1
        let xs = [3.0, 1.5, 0.5, -1.5, -3, -1.5]
        let frames = xs.map { x -> Sketch in var t = s; t[p]?.definition = .freePoint(x: x, y: 0); return t }
        // 以前：P 到了左边，两条切线对调
        let flipped = Solver.evaluate(frames[4])[up]!.asLine!.p.y < 0
        var memory = Continuity()
        for (i, f) in frames.enumerated() {
            let r = Solver.solve(f, following: memory)
            memory = r.memory
            if xs[i] == 0.5 { #expect(r.result.geometry[up]?.asLine == nil); continue }   // 在圆内：没有切线
            #expect(r.result.geometry[up]?.asLine.map { $0.p.y > 0 } == true, "第 \(i) 帧")
        }
        #expect(flipped)   // 确认这个场景以前确实会对调
    }

    @Test func tangentSurvivesPassingExactlyOverTheCircle() {
        // 拖动时点会正好落在圆上（吸附）：这时只有一条切线，两条的位置合在一起。不能用这一帧的位置更新记忆
        var s = Sketch()
        let o = s.add(.freePoint(x: 0, y: 0))
        let c = s.add(.circleRadius(center: o, radius: "1"))
        let p = s.add(.freePoint(x: 3, y: 0))
        let t0 = s.add(.tangent(curve: c, point: p, branch: 0))
        let t1 = s.add(.tangent(curve: c, point: p, branch: 1))
        let up = Solver.evaluate(s)[t0]!.asLine!.p.y > 0 ? t0 : t1
        let down = up == t0 ? t1 : t0
        let xs = [3.0, 2, 1.3, 1.05, 1.0, 0.6, 0, -0.6, -1.0, -1.05, -1.3, -2, -3]
        var memory = Continuity()
        for x in xs {
            var f = s
            f[p]?.definition = .freePoint(x: x, y: 0)
            let r = Solver.solve(f, following: memory)
            memory = r.memory
            guard abs(x) > 1.01 else { continue }   // 在圆上、圆内：不看
            #expect(r.result.geometry[up]?.asLine.map { $0.p.y > 0 } == true, "x = \(x) 上")
            #expect(r.result.geometry[down]?.asLine.map { $0.p.y < 0 } == true, "x = \(x) 下")
        }
    }
}

/// 轨迹的自适应细分
struct LocusRefinementTests {
    @Test func sharpPeaksGetEnoughPoints() {
        // P 在 [−1, 1] 的线段上，过 P 的竖线和 y = 1/(x² + 0.01) 的交点：x = 0 处有一个很尖的峰
        var s = Sketch()
        let a = s.add(.freePoint(x: -1, y: 0)), b = s.add(.freePoint(x: 1, y: 0))
        let seg = s.add(.lineThrough(a: a, b: b, kind: .segment))
        let p = s.add(.pointOnLine(line: seg, t: 0.3))
        let v = s.add(.perpendicular(line: seg, point: p))
        let f = s.add(.function(expr: "1/(x^2+0.01)", xMin: nil, xMax: nil))
        let q = s.add(.intersection(a: v, b: f, branch: 0))
        let loc = s.add(.locus(tracer: q, driver: p, samples: 100))
        guard case .polyline(let runs)? = Solver.evaluate(s)[loc] else { Issue.record("没有轨迹"); return }
        #expect(runs.count == 1)
        let pts = runs[0]
        #expect(pts.count > 101)   // 峰附近加了点
        // 峰顶附近也连得上：相邻两点的距离不超过峰高的 1/50
        let longest = zip(pts, pts.dropFirst()).map { $0.distance(to: $1) }.max()!
        #expect(longest < 100.0 / 50)   // 以前（只有 100 个均匀的点）峰两侧一段长 12 以上
        #expect(pts.contains { abs($0.x) < 0.01 && $0.y > 95 })   // 峰顶 y = 100
    }
}
