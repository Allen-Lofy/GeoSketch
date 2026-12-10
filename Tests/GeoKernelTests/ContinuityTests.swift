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
