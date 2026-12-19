import Foundation
import Testing
@testable import GeoKernel

/// 用户反馈：椭圆上的定点 G、动直线 FG 和椭圆的另一个交点 H，I 是 F 关于 G、H 的调和共轭点。F 在直线 DE 上走时，
/// I 的轨迹是一条双曲线，以前断成好几截
@Suite struct HarmonicLocusTests {
    private func sketch(samples: String = "", f: Double = 0.3) throws -> Sketch {
        let f1 = Vec2(-8.125, -1.8889), f2 = Vec2(-1.9444, 0.0278), c = Vec2(-3.8194, 2.3194), g = Vec2(-3.0694, 2.2222)
        let k = ConicGeom.ellipse(f1: f1, f2: f2, through: c)!
        let t = stride(from: 0.0, to: 2 * .pi, by: 0.0005).min { k.point(at: $0)!.distance(to: g) < k.point(at: $1)!.distance(to: g) }!
        var s = Sketch(objects: try ConstructionScript.parse("""
        A = point(\(f1.x), \(f1.y))
        B = point(\(f2.x), \(f2.y))
        C = point(\(c.x), \(c.y))
        D = point(-5.2222, 5.125)
        E = point(-2.3889, -4.8889)
        c = ellipse(A, B, C)
        l = line(D, E)
        F = pointOnLine(l, \(f))
        G = pointOnCurve(c, \(t))
        m = line(F, G)
        H = intersection(m, c, 0)
        I = harmonic(G, H, F)
        L = locus(I, F\(samples))
        """))
        // H 取不是 G 的那一个
        let r = Solver.solve(s).geometry, i = s.objects.firstIndex { $0.name == "H" }!
        if r[s.objects[i].id]!.asPoint!.distance(to: r[id(s, "G")]!.asPoint!) < 1e-6 { s.objects[i].definition = s.objects[i].definition.withBranch(1) }
        return s
    }
    private func id(_ s: Sketch, _ name: String) -> UUID { s.objects.first { $0.name == name }!.id }
    private func runs(_ s: Sketch) -> [[Vec2]] {
        if case .polyline(let r)? = Solver.solve(s).geometry[id(s, "L")] { return r }
        return []
    }

    /// 每个点都在同一条二次曲线上，画面里没有缺口
    @Test func locusIsAWholeHyperbola() throws {
        for f in [0.3, 0.1, 0.9, -3] {
            let s = try sketch(f: f), all = runs(s)
            #expect(!all.isEmpty)
            // 图形周围的框里，折线的端点只能落在框外（或者首尾相接）
            let lo = Vec2(-14, -12), hi = Vec2(14, 12)
            func inside(_ p: Vec2) -> Bool { p.x > lo.x && p.x < hi.x && p.y > lo.y && p.y < hi.y }
            let ends = all.flatMap { [$0.first!, $0.last!] }.filter(inside)
            for p in ends { #expect(ends.filter { $0.distance(to: p) < 0.02 }.count == 2, "F 在 \(f) 时断在 \(p)") }
            for run in all { for (a, b) in zip(run, run.dropFirst()) where inside(a) && inside(b) { #expect(a.distance(to: b) < 1.5) } }   // 渐近线附近几乎是直的，段长一些没关系
            // 直接按定义算几个 I，都在画出来的轨迹上
            for t in [-20.0, -1, 0, 0.2, 0.25, 0.28, 0.35, 0.8, 1, 3] {
                var q = s
                for k in q.objects.indices where q.objects[k].name == "F" { q.objects[k].definition = Solver.withParameter(q.objects[k].definition, t) }
                let h = id(q, "H"), g = Solver.solve(q).geometry, other = g[id(q, "G")]!.asPoint!
                var at = g
                if g[h]?.asPoint.map({ $0.distance(to: other) < 1e-6 }) ?? true {
                    let i = q.objects.firstIndex { $0.id == h }!
                    q.objects[i].definition = q.objects[i].definition.withBranch(1 - (q.objects[i].definition.branchGroup?.branch ?? 0))
                    at = Solver.solve(q).geometry
                }
                guard let p = at[id(q, "I")]?.asPoint, inside(p) else { continue }
                let d = all.flatMap { zip($0, $0.dropFirst()).map { LineGeom(p: $0, q: $1, kind: .segment).distance(to: p) } }.min()!
                #expect(d < 0.03, "t = \(t) 时的点不在轨迹上，差 \(d)")
            }
        }
    }

    /// 拖动 F 经过直线和椭圆相切的位置：H 不会和 G 认反
    @Test func draggingThroughTangency() throws {
        var s = try sketch(f: 0.3), memory = Continuity()
        let h = id(s, "H"), g = id(s, "G"), f = s.objects.firstIndex { $0.name == "F" }!
        for step in 0...60 {
            let t = 0.3 - Double(step) * 0.005
            s.objects[f].definition = Solver.withParameter(s.objects[f].definition, t)
            let r = Solver.solve(s, following: memory)
            memory = r.memory
            for (i, k) in r.branches { if let j = s.objects.firstIndex(where: { $0.id == i }) { s.objects[j].definition = s.objects[j].definition.withBranch(k) } }
            let p = try #require(r.result.geometry[h]?.asPoint), q = try #require(r.result.geometry[g]?.asPoint)
            if abs(t - 0.265) > 0.01 { #expect(p.distance(to: q) > 1e-3, "t = \(t)") }
        }
    }

    /// 换成另一个交点后轨迹要重算，不能沿用旧的
    @Test func redefiningTheBranchRecomputes() throws {
        let good = try sketch(), i = good.objects.firstIndex { $0.name == "H" }!
        var bad = good
        bad.objects[i].definition = bad.objects[i].definition.withBranch(1 - good.objects[i].definition.branchGroup!.branch)
        let before = PreviousSolve(sketch: bad, result: Solver.solve(bad))
        let after = Solver.solve(good, reusing: before).geometry
        #expect(after[id(good, "L")] == Solver.solve(good).geometry[id(good, "L")])
        // 只动驱动点时仍然沿用
        let fresh = PreviousSolve(sketch: good, result: Solver.solve(good))
        var moved = good
        for k in moved.objects.indices where moved.objects[k].name == "F" { moved.objects[k].definition = Solver.withParameter(moved.objects[k].definition, 0.4) }
        #expect(Solver.solve(moved, reusing: fresh).geometry[id(good, "L")] == fresh.result.geometry[id(good, "L")])
    }

    @Test func commonPointsComeFromTheConstruction() throws {
        let s = try sketch(), objs = Dictionary(uniqueKeysWithValues: s.objects.map { ($0.id, $0) })
        #expect(Solver.commonPoints(id(s, "m"), id(s, "c"), in: objs) == [id(s, "G")])
        #expect(Solver.commonPoints(id(s, "l"), id(s, "c"), in: objs).isEmpty)
    }

    @Test func boundsAndClippingIgnoreInfinity() throws {
        let all = runs(try sketch())
        #expect(all.flatMap { $0 }.contains { $0.length > 500 })
        #expect(PolylineExtent.core(all).allSatisfy { $0.length < 200 })
        let cut = PolylineExtent.clip(all, lo: Vec2(-10, -10), hi: Vec2(10, 10))
        #expect(!cut.isEmpty && cut.flatMap { $0 }.allSatisfy { abs($0.x) <= 10 + 1e-9 && abs($0.y) <= 10 + 1e-9 })
        // 有界的轨迹一个点也不少
        let circle = [(0...100).map { Vec2(cos(Double($0)), sin(Double($0))) }]
        #expect(PolylineExtent.core(circle).count == 101)
    }
}
