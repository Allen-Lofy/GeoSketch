import Foundation
import Testing
@testable import GeoKernel

struct ImplicitCurveTests {
    typealias Runs = [[Vec2]]

    private func distance(_ p: Vec2, _ runs: Runs) -> Double {
        var best = Double.infinity
        for run in runs {
            for i in 1..<run.count {
                let segment = LineGeom(p: run[i - 1], q: run[i], kind: .segment)
                best = min(best, segment.distance(to: p))
            }
        }
        return best
    }

    /// 在所有允许的极坐标表示中取最小残差。原点的 θ 不唯一，另用直角坐标方程核对。
    private func gap(_ p: Vec2, _ f: ImplicitGeom, _ branches: [(Vec2) -> Double] = []) -> Double {
        let h = 1e-6
        func error(_ value: (Vec2) -> Double) -> Double {
            let v = abs(value(p))
            if v < 1e-12 { return 0 }
            let x = value(p + Vec2(h, 0)) - value(p - Vec2(h, 0))
            let y = value(p + Vec2(0, h)) - value(p - Vec2(0, h))
            return 2 * h * v / hypot(x, y)
        }
        if !f.polar { return error(f.value) }
        if p.length < 1e-9 { return 0 }
        return branches.map(error).filter(\.isFinite).min() ?? .infinity
    }

    @discardableResult
    private func check(_ equation: String, _ known: [Vec2], count: Int = 1, closed: Bool = true,
                       polar: Bool = false, extent: Vec2 = Vec2(12, 8), pixel: Double = 0.02) -> Runs {
        let f = ImplicitGeom(equation: equation, polar: polar)
        let runs = f.samples(in: -extent, extent, pixel: pixel)
        #expect(runs.count == count, "\(equation)")
        #expect(runs.allSatisfy { $0.count > 1 && ($0.first == $0.last) == closed }, "\(equation)")
        let branches = f.intersectionBranches
        let bad = runs.joined().first { !(gap($0, f, branches) < 0.05 * pixel) }
        #expect(bad == nil, "\(equation)")
        for p in known {
            #expect(distance(p, runs) < pixel * 0.6, "\(equation) 经过 \(p)")
        }
        return runs
    }

    @Test func conicsAndMultipleRoots() {
        check("x^2+y^2=4", [Vec2(2, 0), Vec2(0, -2), Vec2(1.2, 1.6)])
        check("x^2/4+y^2=1", [Vec2(-2, 0), Vec2(0, 1), Vec2(1.2, 0.8)])
        check("x^2-y^2=1", [Vec2(-1, 0), Vec2(1, 0), Vec2(5, sqrt(24))], count: 2, closed: false)
        for s in ["(x-y)^2=0", "x^2-2x*y+y^2=0"] {
            check(s, [.zero, Vec2(1, 1), Vec2(-5, -5)], closed: false)
        }
        check("(x^2+y^2-1)^2=0", [Vec2(-1, 0), Vec2(0.6, 0.8)])
        check("(x-0.111)^2+(y+0.71)^2=0.0036", [Vec2(0.171, -0.71), Vec2(0.111, -0.65)])
    }

    @Test func crossings() {
        check("y^2=x^2(x+1)", [.zero, Vec2(-1, 0), Vec2(3, -6), Vec2(1, sqrt(2))], closed: false)
        check("x^3+y^3=3x*y", [.zero, Vec2(1.5, 1.5), Vec2(2.0/3, 4.0/3)], closed: false)
        check("(x^2+y^2-1)^3=x^2y^3", [Vec2(0, 1), Vec2(0, -1), Vec2(1, 1), Vec2(-1, 0)])
        let known = [Vec2(-2, 0), Vec2(2, 0), Vec2(sqrt(1.5), sqrt(0.5)), .zero]
        let a = check("(x^2+y^2)^2=4(x^2-y^2)", known)
        let b = check("r^2=4cos(2theta)", known, polar: true)
        for p in b.joined() {
            #expect(abs(p.lengthSquared * p.lengthSquared - 4 * (p.x * p.x - p.y * p.y)) < 0.001)
        }
        #expect(a.joined().allSatisfy { distance($0, b) < 0.01 })
        #expect(b.joined().allSatisfy { distance($0, a) < 0.01 })
    }

    @Test func polarBranches() {
        check("r=cos(2θ)", [Vec2(1, 0), Vec2(0, 1), Vec2(-1, 0), Vec2(0, -1), .zero], polar: true)
        check(#"r=1-2\cos(\theta)"#, [Vec2(-3, 0), Vec2(-1, 0), Vec2(0, 1), .zero], polar: true)
        let spiral = (-8...8).map { i -> Vec2 in
            let t = Double(i) * .pi / 2
            return Vec2(cos(t), sin(t)) * t
        }
        check("r=theta", spiral, closed: false, polar: true, extent: Vec2(13, 13))
        check("r=2cos(theta)", [.zero, Vec2(2, 0), Vec2(1, 1)], polar: true)
        let f = ImplicitGeom(equation: "theta", polar: true)
        #expect(f.value(at: Vec2(-1, -0.0)) == .pi)
        let point = Vec2(0, 1)
        let rose = ImplicitGeom(equation: "r=cos(2θ)", polar: true)
        #expect(rose.value(at: point) == 2)
        let near = rose.closestPoint(to: Vec2(0, 1.05), within: 0.1)
        #expect((near?.distance(to: point) ?? .infinity) < 0.001)
    }

    @Test func poles() {
        let hyperbola = check("1/x=y", [Vec2(1, 1), Vec2(-2, -0.5)], count: 2, closed: false)
        #expect(distance(.zero, hyperbola) > 1.4)
        let tangent = check("tan(x)=y", [.zero, Vec2(.pi / 4, 1), Vec2(-2 * .pi, 0)], count: 9, closed: false)
        #expect(distance(Vec2(.pi / 2, 0), tangent) > 1)
        let line = check("x/y=1", [Vec2(1, 1), Vec2(-1, -1)], count: 2, closed: false)
        #expect(distance(Vec2(2, 0), line) > 1.4)
    }


    @Test func intersections() {
        let circle = Geometry.implicit(ImplicitGeom(equation: "x^2+y^2=4", polar: false))
        func verify(_ g: Geometry, _ known: [Vec2]) {
            for points in [GeoMath.intersections(circle, g), GeoMath.intersections(g, circle)] {
                let found = points.compactMap { $0 }
                #expect(found.count == known.count)
                for p in known { #expect(found.contains { $0.distance(to: p) < 1e-6 }) }
            }
        }
        verify(.line(LineGeom(p: Vec2(0, 1), q: Vec2(1, 1), kind: .line)), [Vec2(-sqrt(3), 1), Vec2(sqrt(3), 1)])
        verify(.line(LineGeom(p: .zero, q: Vec2(3, 0), kind: .segment)), [Vec2(2, 0)])
        verify(.circle(center: Vec2(2, 0), radius: 2), [Vec2(1, sqrt(3)), Vec2(1, -sqrt(3))])
        verify(.arc(ArcGeom(center: Vec2(2, 0), radius: 2, start: 0, sweep: .pi, sector: false)), [Vec2(1, sqrt(3))])
        verify(.conic(ConicGeom(kind: .ellipse, center: .zero, axis: Vec2(1, 0), a: 3, b: 1)),
               [-1.0, 1].flatMap { x in [-1.0, 1].map { y in Vec2(x * sqrt(27.0 / 8), y * sqrt(5.0 / 8)) } })
        verify(.function(FunctionGeom(form: .graph(.variable("x")), tMin: nil, tMax: nil)),
               [Vec2(sqrt(2), sqrt(2)), Vec2(-sqrt(2), -sqrt(2))])
        let rose = Geometry.implicit(ImplicitGeom(equation: "r=cos(2theta)", polar: true))
        let axis = Geometry.line(LineGeom(p: .zero, q: Vec2(0, 1), kind: .line))
        let found = GeoMath.intersections(axis, rose).compactMap { $0 }
        #expect(found.count == 3)
        for y in [-1.0, 0, 1] { #expect(found.contains { $0.distance(to: Vec2(0, y)) < 1e-6 }) }
    }

    @Test func scriptAndSliders() throws {
        let source = #"""
        k = implicit("x^2+y^2=4")
        h = implicit("r^2=4cos(2theta)", polar=true)
        """#
        let objects = try ConstructionScript.parse(source)
        let copy = try ConstructionScript.parse(ConstructionScript.export(objects))
        #expect(objects.map(\.definition) == copy.map(\.definition))
        #expect(objects.map(\.kind) == [.function, .function])
        #expect(Sketch(objects: objects).describe(objects[0]) == "隐函数曲线 x^2+y^2=4")
        #expect(ImplicitGeom.freeVariables("x^2+k*xy=a", polar: false) == ["k", "a"])
        #expect(ImplicitGeom.freeVariables(#"r^2=k\cos(2\theta)"#, polar: true) == ["k"])
        #expect(throws: ExprError.self) { try ImplicitGeom.parse("x=y=0", polar: false) }
        let a = GeoObject(name: "a", definition: .slider(value: 2, min: 0, max: 5, step: 1, x: 0, y: 0))
        let o = GeoObject(name: "k", definition: .implicit(equation: "x^2+y^2=a^2", polar: false))
        var s = Sketch(objects: [a, o])
        #expect(s.ancestors(of: [o.id]) == [a.id])
        #expect(s.descendants(of: [a.id]) == [o.id])
        var linked = Sketch(objects: [a, GeoObject(name: "g", definition: .implicit(equation: "ax+a(y)=1", polar: false))])
        linked.rename(a.id, to: "k_1")
        if case .implicit(let formula, _) = linked.objects[1].definition {
            #expect(ImplicitGeom.freeVariables(formula, polar: false) == ["k_1"])
        }
        let original = Solver.evaluate(s)[o.id]
        s.rename(a.id, to: "b")
        s[a.id]?.definition = .slider(value: 3, min: 0, max: 5, step: 1, x: 0, y: 0)
        let inserted = s.insert(s.extract([o.id]))
        guard case .implicit(let f) = original, case .implicit(let g)? = Solver.evaluate(s)[o.id],
              case .implicit(let h)? = Solver.evaluate(s)[inserted.last!] else {
            Issue.record("滑块改名或复制后方程未求解")
            return
        }
        #expect(f.value(at: Vec2(2, 0)) == 0)
        #expect(g.value(at: Vec2(2, 0)) == -5)
        #expect(h.value(at: Vec2(3, 0)) == 0)
        #expect(g.variables == ["b": 3] && h.variables != g.variables)
        let v = Vec2(5, 5)
        #expect(f.samples(in: -v, v, pixel: 0.02) != g.samples(in: -v, v, pixel: 0.02))
    }

    @Test func transforms() throws {
        let f = ImplicitGeom(equation: "x^2+y^2-1", polar: false)
        let image = Geometry.implicit(f).transformed(by: .translation(Vec2(1, 0)))
            .transformed(by: .rotation(about: .zero, radians: .pi / 2))
            .transformed(by: .homothety(center: .zero, factor: -2))
        guard case .implicit(let g) = image else { Issue.record("变换没有生成像"); return }
        #expect(abs(g.value(at: Vec2(0, -4))) < 1e-12)
        let q = try #require(g.closestPoint(to: Vec2(0, -4.1), within: 0.2))
        #expect(q.distance(to: Vec2(0, -4)) < 0.001)
        #expect(g.closestPoint(to: Vec2(0, -2), within: 1) == nil)
    }

    @Test func samplingBudget() {
        let hi = Vec2(12, 8)
        for s in ["x^2+2*y^2=5", "x^3+y^3=5*x*y", "sin(x*y)=0.5", "sin(x^2+y^2)=cos(x*y)"] {
            let f = ImplicitGeom(equation: s, polar: false)
            let start = Date()
            let runs = f.samples(in: -hi, hi, pixel: 0.02)
            let elapsed = Date().timeIntervalSince(start)
            print("print: 采样", s, elapsed * 1000, "毫秒")
            #expect(elapsed < (s.hasPrefix("sin") ? 5 : 0.15))
            #expect(runs == f.samples(in: -hi, hi, pixel: 0.02))
            if s.hasPrefix("sin") {
                let closed = runs.filter { $0.first == $0.last }.count
                if s.contains("0.5") {
                    // xy = π/6 + 2kπ 或 5π/6 + 2kπ，每一层两支。
                    var levels = [Double]()
                    for k in -16...16 {
                        let base = 2 * Double(k) * Double.pi
                        levels.append(base + Double.pi / 6)
                        levels.append(base + 5 * Double.pi / 6)
                    }
                    #expect(runs.count == 2 * levels.filter { abs($0) < 96 }.count)
                    #expect(closed == 0)
                } else {
                    // x² ± xy + y² = π/2 + 2kπ。最先与 y=±8 相切，再与 x=±12 相切。
                    var count = 0
                    for k in 0...48 {
                        let t = .pi / 2 + Double(k) * 2 * .pi
                        if t < 48 { count += 2 }
                        else if t < 108 { count += 4 }
                        else if t < 112 { count += 8 }
                        else if t < 304 { count += 4 }
                    }
                    #expect(runs.count == count)
                    #expect(closed == 16)
                }
                let p = s.contains("0.5") ? Vec2(1, .pi / 6) : Vec2(sqrt(.pi / 2), 0)
                #expect(distance(p, runs) < 0.02)
                #expect(runs.joined().allSatisfy { gap($0, f) < 0.001 })
            }
        }
    }
}
