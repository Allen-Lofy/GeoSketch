import Foundation
import Testing
@testable import GeoKernel

private func approx(_ a: Double, _ b: Double, tol: Double = 1e-6) -> Bool {
    abs(a - b) <= tol
}

private func approx(_ a: Vec3, _ b: Vec3, tol: Double = 1e-6) -> Bool {
    a.distance(to: b) <= tol
}

/// 构造棱长为 2、底面在 z = 0 的正方体，返回场景与八个顶点（A,B,C,D 为底面，A1,B1,C1,D1 为顶面）
private func cubeScene() -> (scene: SpaceScene, cube: SpaceObject, verts: [SpaceObject]) {
    let cube = SpaceObject(name: "c", definition: .solid(.init(kind: .cuboid, width: 2, depth: 2, height: 2)))
    // 课本的朝向：A(1,-1,0) 在前左，B(1,1,0) 前右，C(-1,1,0) 后右，D(-1,-1,0) 后左；A1…D1 在 z = 2
    let names = ["A", "B", "C", "D", "A1", "B1", "C1", "D1"]
    let verts = names.enumerated().map { i, n in
        SpaceObject(name: n, definition: .solidVertex(solid: cube.id, index: i))
    }
    return (SpaceScene(objects: [cube] + verts), cube, verts)
}

@Test func spaceFrameCubeEightVerticesAndOmittedZ() throws {
    var (scene, _, v) = cubeScene()
    // 以 A(0) 为原点，AB(1) 为 x 轴，AD(3) 为 y 轴，AA1(4) 为 z 轴
    let f4 = SpaceObject(name: "F", definition: .frame(origin: v[0].id, x: v[1].id, y: v[3].id, z: v[4].id))
    // 省略 z 点：ez = ex × ey
    let f3 = SpaceObject(name: "F3", definition: .frame(origin: v[0].id, x: v[1].id, y: v[3].id, z: nil))
    scene.objects += [f4, f3]
    let g = SpaceSolver.solve(scene)

    guard case .frame(let frame4)? = g[f4.id],
          case .frame(let frame3)? = g[f3.id] else {
        Issue.record("坐标系求解失败"); return
    }
    #expect(frame4.isRightHanded)
    #expect(frame3.isRightHanded)
    #expect(approx(frame4.lengths, Vec3(2, 2, 2)))
    #expect(approx(frame3.lengths, Vec3(2, 2, 2)))
    #expect(approx(frame4.ez, frame3.ez))

    let expected: [Vec3] = [
        Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 2, 0), Vec3(0, 2, 0),
        Vec3(0, 0, 2), Vec3(2, 0, 2), Vec3(2, 2, 2), Vec3(0, 2, 2),
    ]
    for (o, exp) in zip(v, expected) {
        let p = try #require(g[o.id]?.asPoint)
        #expect(approx(frame4.coordinates(of: p), exp))
        #expect(approx(frame3.coordinates(of: p), exp))
    }

    // 省略 z 时 lengths.z 取前两个距离的较大者
    let pO = Vec3(0, 0, 0), pX = Vec3(3, 0, 0), pY = Vec3(0, 5, 0)
    let fRect = try #require(SpaceFrame.make(origin: pO, x: pX, y: pY, z: nil))
    #expect(approx(fRect.lengths, Vec3(3, 5, 5)))
    #expect(approx(fRect.ez, Vec3(0, 0, 1)))
}

@Test func spaceFrameNonOrthogonalAndLeftHanded() throws {
    let o = Vec3(0, 0, 0), x = Vec3(2, 0, 0), yBad = Vec3(1, 1, 0), y = Vec3(0, 2, 0), zDown = Vec3(0, 0, -2)
    // 不垂直 -> nil 且 problem 给出清晰中文原因
    #expect(SpaceFrame.make(origin: o, x: x, y: yBad, z: nil) == nil)
    let msgOrtho = try #require(SpaceFrame.problem(origin: o, x: x, y: yBad, originName: "A", xName: "B", yName: "D"))
    #expect(msgOrtho.contains("AB") && msgOrtho.contains("AD") && msgOrtho.contains("不垂直"))

    // 两个点重合 -> nil 且 problem 提示重合
    #expect(SpaceFrame.make(origin: o, x: o, y: y, z: nil) == nil)
    let msgCoin = try #require(SpaceFrame.problem(origin: o, x: o, y: y, originName: "A", xName: "B", yName: "D"))
    #expect(msgCoin.contains("重合"))

    // 场景里不垂直时求值为 .undefined
    let pA = SpaceObject(name: "A", definition: .point(x: "0", y: "0", z: "0"))
    let pB = SpaceObject(name: "B", definition: .point(x: "2", y: "0", z: "0"))
    let pD = SpaceObject(name: "D", definition: .point(x: "1", y: "1", z: "0"))
    let badF = SpaceObject(name: "F", definition: .frame(origin: pA.id, x: pB.id, y: pD.id, z: nil))
    let g = SpaceSolver.solve(SpaceScene(objects: [pA, pB, pD, badF]))
    #expect(g[badF.id] == .undefined)

    // 左手系允许作，且 isRightHanded 为 false
    let left = try #require(SpaceFrame.make(origin: o, x: x, y: y, z: zDown))
    #expect(!left.isRightHanded)
    #expect(SpaceFrame.problem(origin: o, x: x, y: y, z: zDown) == nil)
    #expect(approx(left.coordinates(of: Vec3(1, 2, -3)), Vec3(1, 2, 3)))
}

@Test func neatDirectionBoundaries() throws {
    // 整数倍约简与符号规则（最后一个非零分量为正）
    #expect(approx(try #require(neatDirection(Vec3(0, 0, -5))), Vec3(0, 0, 1)))
    #expect(approx(try #require(neatDirection(Vec3(2, -4, 0))), Vec3(-1, 2, 0)))
    #expect(approx(try #require(neatDirection(Vec3(-3, 0, 0))), Vec3(1, 0, 0)))
    #expect(approx(try #require(neatDirection(Vec3(-2, -2, -2))), Vec3(1, 1, 1)))
    #expect(approx(try #require(neatDirection(Vec3(1.0 / 3, 1.0 / 4, -1.0 / 2))), Vec3(-4, -3, 6)))
    // 零向量与无理数比 / 分母超过 12 -> nil
    #expect(neatDirection(.zero) == nil)
    #expect(neatDirection(Vec3(1, sqrt(2.0), 0)) == nil)
    #expect(neatDirection(Vec3(1, Double.pi, 1)) == nil)
    #expect(neatDirection(Vec3(1, 1.0 / 13, 0)) == nil)
}

@Test func normalVectorPlanesAndSimplification() throws {
    var (scene, _, v) = cubeScene()
    // 1. 前面 ABB1A1（x = 1），法向量应为 (1, 0, 0)
    let side = SpaceObject(name: "pSide", definition: .polygon([v[0].id, v[1].id, v[5].id, v[4].id]))
    let nSide = SpaceObject(name: "n1", definition: .normalVector(plane: side.id, at: nil))
    // 2. 对角面 ACC1A1（x + y = 0），法向量应为 (1, 1, 0)
    let diag = SpaceObject(name: "pDiag", definition: .polygon([v[0].id, v[2].id, v[6].id, v[4].id]))
    let nDiag = SpaceObject(name: "n2", definition: .normalVector(plane: diag.id, at: v[0].id))
    // 3. 过三个中点的平面：AB 中点 M1(1,0,0)、AD 中点 M2(0,-1,0)、AA1 中点 M3(1,-1,1)，法向量 (-1, 1, 1)
    let m1 = SpaceObject(name: "M1", definition: .midpoint(a: v[0].id, b: v[1].id))
    let m2 = SpaceObject(name: "M2", definition: .midpoint(a: v[0].id, b: v[3].id))
    let m3 = SpaceObject(name: "M3", definition: .midpoint(a: v[0].id, b: v[4].id))
    let pMid = SpaceObject(name: "pMid", definition: .plane3(a: m1.id, b: m2.id, c: m3.id))
    let nMid = SpaceObject(name: "n3", definition: .normalVector(plane: pMid.id, at: nil))
    // 4. 无法取整（无理数法向）的平面：应输出长度为 2 的向量，最后非零分量为正
    let pIrr = SpaceObject(name: "pIrr", definition: .planePatch(.init(center: .zero, normal: Vec3(1, sqrt(2.0), -sqrt(3.0)))))
    let nIrr = SpaceObject(name: "n4", definition: .normalVector(plane: pIrr.id, at: nil))
    // 5. 取整后长度 > 4 的平面：法向 (3, 4, 0) 长度 5 > 4，应按长度 2 输出
    let pBig = SpaceObject(name: "pBig", definition: .planePatch(.init(center: .zero, normal: Vec3(-6, -8, 0))))
    let nBig = SpaceObject(name: "n5", definition: .normalVector(plane: pBig.id, at: nil))

    scene.objects += [side, nSide, diag, nDiag, m1, m2, m3, pMid, nMid, pIrr, nIrr, pBig, nBig]
    let g = SpaceSolver.solve(scene)

    guard case .line(let o1, let d1, .vector)? = g[nSide.id],
          case .line(let o2, let d2, .vector)? = g[nDiag.id],
          case .line(let o3, let d3, .vector)? = g[nMid.id],
          case .line(_, let d4, .vector)? = g[nIrr.id],
          case .line(_, let d5, .vector)? = g[nBig.id] else {
        Issue.record("法向量求解失败"); return
    }
    // 前面：起点为多边形中心 (1, 0, 1)
    #expect(approx(o1, Vec3(1, 0, 1)))
    #expect(approx(d1, Vec3(1, 0, 0)))
    // 对角面：起点在 A (1, -1, 0)，最后一个非零分量为正
    #expect(approx(o2, Vec3(1, -1, 0)))
    #expect(approx(d2, Vec3(1, 1, 0)))
    // 过三中点平面：起点在参考点（三中点平均）
    #expect(approx(o3, Vec3(2.0 / 3, -2.0 / 3, 1.0 / 3)))
    #expect(approx(d3, Vec3(-1, 1, 1)))
    // 无理数法向：长度 2，z > 0
    #expect(approx(d4.length, 2))
    #expect(d4.z > 0)
    // 整数法向长度 > 4：同方向长度 2
    #expect(approx(d5, Vec3(1.2, 1.6, 0)))
}

@Test func spaceVectorMeasures() throws {
    var (scene, _, v) = cubeScene()
    let f = SpaceObject(name: "F", definition: .frame(origin: v[0].id, x: v[1].id, y: v[3].id, z: v[4].id))
    let ab = SpaceObject(name: "ab", definition: .vector(a: v[0].id, b: v[1].id))       // (0, 2, 0)
    let ba = SpaceObject(name: "ba", definition: .vector(a: v[1].id, b: v[0].id))       // (0, -2, 0)
    let ac1 = SpaceObject(name: "ac1", definition: .segment(a: v[0].id, b: v[6].id))    // (-2, 2, 2)
    let ad = SpaceObject(name: "ad", definition: .segment(a: v[0].id, b: v[3].id))      // (-2, 0, 0)
    // 表达式点引用度量，确认 collectSpaceParents 拓扑排序正常
    let pExpr = SpaceObject(name: "Q", definition: .point(x: "x(C1, F)", y: "dot3(ab, ac1)", z: "norm3(ab)"))
    scene.objects += [f, ab, ba, ac1, ad, pExpr]
    let g = SpaceSolver.solve(scene)
    let ctx = EvalContext.of(scene, geometry: g)

    func eval(_ s: String) throws -> Double { try ExprParser.parse(s).evaluate(ctx) }

    // x(A, F) 与线段/向量分量
    #expect(approx(try eval("x(C1, F)"), 2))
    #expect(approx(try eval("y(C1, F)"), 2))
    #expect(approx(try eval("z(C1, F)"), 2))
    #expect(approx(try eval("x(A, F)"), 0))
    #expect(approx(try eval("x(ab)"), 0))
    #expect(approx(try eval("y(ab)"), 2))
    #expect(approx(try eval("x(ac1, F)"), 2))
    #expect(approx(try eval("z(ac1, F)"), 2))

    // dot3（带/不带坐标系）
    #expect(approx(try eval("dot3(ab, ac1)"), 4))
    #expect(approx(try eval("dot3(ab, ac1, F)"), 4))
    #expect(approx(try eval("dot3(ab, ad)"), 0))
    #expect(approx(try eval("dot3(ab, ba)"), -4))

    // angleVec：0…180° 有方向
    #expect(approx(try eval("angleVec(ab, ab)"), 0))
    #expect(approx(try eval("angleVec(ab, ad)"), 90))
    #expect(approx(try eval("angleVec(ab, ba)"), 180))
    let expectedDiagAngle = acos(1 / sqrt(3.0)) * 180 / .pi
    #expect(approx(try eval("angleVec(ab, ac1)"), expectedDiagAngle))
    #expect(approx(try eval("angleVec(ba, ac1)"), 180 - expectedDiagAngle))

    // norm3
    #expect(approx(try eval("norm3(ab)"), 2))
    #expect(approx(try eval("norm3(ac1)"), sqrt(12.0)))

    // 表达式点依赖求解结果
    let q = try #require(g[pExpr.id]?.asPoint)
    #expect(approx(q, Vec3(2, 4, 2)))
}

@Test func spaceVectorsFormattingHelpers() throws {
    #expect(SpaceVectors.coordinateText(Vec3(1, 0, 0.5), latex: true) == #"(1, 0, \frac{1}{2})"#)
    #expect(SpaceVectors.coordinateText(Vec3(1, 0, 0.5), latex: false) == "(1, 0, 1/2)")
    #expect(SpaceVectors.coordinateText(Vec3(sqrt(3.0), 0, 1), latex: true) == #"(\sqrt{3}, 0, 1)"#)
    #expect(SpaceVectors.coordinateText(Vec3(sqrt(3.0), 0, 1), latex: false) == "(√3, 0, 1)")
    #expect(SpaceVectors.coordinateText(Vec3(1.23456, 0, -0.12345), latex: true) == "(1.235, 0, -0.123)")

    #expect(SpaceVectors.dotSteps(Vec3(1, 2, 0), Vec3(0, 1, 2)) == #"1\times 0+2\times 1+0\times 2=2"#)
    #expect(SpaceVectors.dotSteps(Vec3(-1, 2, 0), Vec3(3, -1, 2)) == #"(-1)\times 3+2\times (-1)+0\times 2=-5"#)

    #expect(approx(try #require(SpaceVectors.cosine(Vec3(1, 0, 0), Vec3(-1, 0, 0))), -1))
    #expect(SpaceVectors.cosine(.zero, Vec3(1, 0, 0)) == nil)

    let steps = try #require(SpaceVectors.normalSteps(Vec3(1, 0, -1), Vec3(0, 2, 1)))
    #expect(steps.equations == #"\left\{\begin{matrix}x-z=0\\2y+z=0\end{matrix}\right."#)
    #expect(approx(steps.normal, Vec3(2, -1, 2)))
    // 共线向量返回 nil
    #expect(SpaceVectors.normalSteps(Vec3(1, 2, 3), Vec3(2, 4, 6)) == nil)
}

@Test func spaceFrameAndNormalScriptAndCodableRoundTrip() throws {
    let script = """
    scene("坐标系")
    view(preset=oblique)
    A = point3(0, 0, 0)
    B = point3(2, 0, 0)
    D = point3(0, 2, 0)
    A1 = point3(0, 0, 2)
    p1 = plane(A, B, D)
    F1 = frame3(A, B, D)
    F2 = frame3(A, B, D, A1)
    n1 = normalVector(p1)
    n2 = normalVector(p1, A)
    """
    let board1 = try ConstructionScript.parseSpace(script)
    let exported = ConstructionScript.export(board1)
    #expect(exported.contains("frame3(A, B, D)"))
    #expect(exported.contains("frame3(A, B, D, A1)"))
    #expect(exported.contains("normalVector(p1)"))
    #expect(exported.contains("normalVector(p1, A)"))
    let board2 = try ConstructionScript.parseSpace(exported)
    #expect(board2.scenes.count == 1)
    #expect(board2.scenes[0].objects.map(\.name) == board1.scenes[0].objects.map(\.name))
    #expect(board2.scenes[0].objects.map(\.definition.kind) == board1.scenes[0].objects.map(\.definition.kind))

    // Codable 往返
    let data = try JSONEncoder().encode(board1)
    let decoded = try JSONDecoder().decode(SpaceBoard.self, from: data)
    #expect(decoded == board1)
}

@Test func spacePlanFrameArrowsAndNoEdgeOverlap() throws {
    var (scene, cube, v) = cubeScene()
    scene.axes.showAxes = false
    let f = SpaceObject(name: "F", definition: .frame(origin: v[0].id, x: v[1].id, y: v[3].id, z: v[4].id))
    scene.objects.append(f)
    #expect(f.definition.kind == .axes)
    #expect(f.style == Style(color: .ink, lineWidth: 1.4))

    let g = SpaceSolver.solve(scene)
    let view = SpaceView(preset: .oblique)
    let size = CGSize(width: 800, height: 600)
    let plan = SpacePlan.build(scene, g, view, size)

    // 三个轴都有箭头和 x / y / z 轴名
    let frameArrows = plan.arrows.filter { $0.id == f.id }
    #expect(frameArrows.count == 3)
    #expect(frameArrows.compactMap(\.label) == ["x", "y", "z"])

    // 正方体棱长 2，轴长 2 + max(0.6, 0.5) = 2.6；[0, 2] 与棱重合，只画伸出来的 [2, 2.6] 一段
    let frameLines = plan.lines.filter { $0.id == f.id }
    #expect(frameLines.count == 3)
    let originScreen = view.project(Vec3(1, -1, 0), in: size).point
    for line in frameLines {
        guard case .axis(let i) = line.source else { Issue.record("期望 axis 源"); continue }
        let startPt: Vec3 = i == 0 ? Vec3(1, 1, 0) : i == 1 ? Vec3(-1, -1, 0) : Vec3(1, -1, 2)
        let tipPt: Vec3 = i == 0 ? Vec3(1, 1.6, 0) : i == 1 ? Vec3(-1.6, -1, 0) : Vec3(1, -1, 2.6)
        let startScreen = view.project(startPt, in: size).point
        let tipScreen = view.project(tipPt, in: size).point
        let firstSeg = try #require(line.segments.first)
        let lastSeg = try #require(line.segments.last)
        func dist2D(_ p: CGPoint, _ q: CGPoint) -> Double { hypot(p.x - q.x, p.y - q.y) }
        // 起点从棱的端点开始，而不是从原点重画
        #expect(dist2D(firstSeg.a, startScreen) < 1e-6)
        #expect(dist2D(firstSeg.a, originScreen) > 10)
        // 终点在轴尖端，并与箭头尖端重合
        #expect(dist2D(lastSeg.b, tipScreen) < 1e-6)
        #expect(dist2D(frameArrows[i].tip, tipScreen) < 1e-6)
    }

    // 确认正方体本身的 12 条棱仍完整保留
    #expect(plan.lines.filter { $0.id == cube.id }.count == 12)
}
