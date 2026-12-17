import Foundation
import Testing
@testable import GeoKernel

@Suite struct IterationTests {
    /// 构造正方形 ABCD 及其四边中点 E, F, G, H 与小正方形
    private func nestedSquareSketch(depth: String = "4", onlyLast: Bool = false) -> (Sketch, UUID, (a: UUID, b: UUID, c: UUID, d: UUID, e: UUID, f: UUID, g: UUID, h: UUID, outerPoly: UUID, innerPoly: UUID)) {
        var s = Sketch()
        let a = s.add(.freePoint(x: -4, y: -4), name: "A")
        let b = s.add(.freePoint(x: 4, y: -4), name: "B")
        let c = s.add(.freePoint(x: 4, y: 4), name: "C")
        let d = s.add(.freePoint(x: -4, y: 4), name: "D")
        let outerPoly = s.add(.polygon(points: [a, b, c, d]), name: "sq0")
        let e = s.add(.midpoint(a: a, b: b), name: "E")
        let f = s.add(.midpoint(a: b, b: c), name: "F")
        let g = s.add(.midpoint(a: c, b: d), name: "G")
        let h = s.add(.midpoint(a: d, b: a), name: "H")
        let innerPoly = s.add(.polygon(points: [e, f, g, h]), name: "sq1")
        let spec = IterationSpec(
            maps: [[
                IterationPair(source: a, target: e),
                IterationPair(source: b, target: f),
                IterationPair(source: c, target: g),
                IterationPair(source: d, target: h),
            ]],
            depth: depth,
            onlyLast: onlyLast
        )
        let iter = s.add(.iteration(spec), name: "it1", label: LabelSpec(visible: false))
        return (s, iter, (a, b, c, d, e, f, g, h, outerPoly, innerPoly))
    }

    /// 构造谢尔宾斯基三角形（三组对应）
    private func sierpinskiSketch(depth: String = "3", onlyLast: Bool = true) -> (Sketch, UUID, (a: UUID, b: UUID, c: UUID, d: UUID, e: UUID, f: UUID, tri: UUID)) {
        var s = Sketch()
        let a = s.add(.freePoint(x: 0, y: 0), name: "A")
        let b = s.add(.freePoint(x: 8, y: 0), name: "B")
        let c = s.add(.freePoint(x: 0, y: 8), name: "C")
        let tri = s.add(.polygon(points: [a, b, c]), name: "tri")
        let d = s.add(.midpoint(a: a, b: b), name: "D")
        let e = s.add(.midpoint(a: b, b: c), name: "E")
        let f = s.add(.midpoint(a: c, b: a), name: "F")
        let spec = IterationSpec(
            maps: [
                [IterationPair(source: a, target: a), IterationPair(source: b, target: d), IterationPair(source: c, target: f)],
                [IterationPair(source: a, target: d), IterationPair(source: b, target: b), IterationPair(source: c, target: e)],
                [IterationPair(source: a, target: f), IterationPair(source: b, target: e), IterationPair(source: c, target: c)],
            ],
            depth: depth,
            onlyLast: onlyLast
        )
        let iter = s.add(.iteration(spec), name: "sierp", label: LabelSpec(visible: false))
        return (s, iter, (a, b, c, d, e, f, tri))
    }

    @Test func nestedSquareCopiesAndLastLevelVertices() throws {
        let (s, iterID, ids) = nestedSquareSketch(depth: "4", onlyLast: false)
        let res = Solver.solve(s)
        guard case .iterationCopies(let ig)? = res.geometry[iterID] else {
            Issue.record("未得到 iterationCopies")
            return
        }
        #expect(ig.actualDepth == 4)
        #expect(!ig.truncated)
        #expect(ig.copies.count == 4)
        #expect(ig.visibleCopies.count == 4)

        // 检查第 4 层（最后一层）多边形顶点坐标：
        // 每层旋转 45° 且缩小 1/√2；第 4 层外多边形 sq0 为 (1,1),(-1,1),(-1,-1),(1,-1)，内多边形 sq1 为 (0,1),(-1,0),(0,-1),(1,0)
        let last = try #require(ig.copies.last)
        #expect(last.level == 4)
        let outerItem = try #require(last.items.first { $0.sourceID == ids.outerPoly })
        guard case .polygon(let outerPts) = outerItem.geometry else { Issue.record(); return }
        let expectedOuter = [Vec2(1, 1), Vec2(-1, 1), Vec2(-1, -1), Vec2(1, -1)]
        #expect(outerPts.count == 4)
        for (p, q) in zip(outerPts, expectedOuter) {
            #expect(p.distance(to: q) < 1e-9)
        }

        let innerItem = try #require(last.items.first { $0.sourceID == ids.innerPoly })
        guard case .polygon(let innerPts) = innerItem.geometry else { Issue.record(); return }
        let expectedInner = [Vec2(0, 1), Vec2(-1, 0), Vec2(0, -1), Vec2(1, 0)]
        for (p, q) in zip(innerPts, expectedInner) {
            #expect(p.distance(to: q) < 1e-9)
        }
    }

    @Test func sierpinskiTriangleCopyCountAndCorners() throws {
        let (s, iterID, ids) = sierpinskiSketch(depth: "3", onlyLast: true)
        let res = Solver.solve(s)
        guard case .iterationCopies(let ig)? = res.geometry[iterID] else {
            Issue.record("未得到 iterationCopies")
            return
        }
        #expect(ig.actualDepth == 3)
        #expect(!ig.truncated)
        // 累计 3 + 9 + 27 = 39 份；onlyLast 时可见份数为 3^3 = 27 份
        #expect(ig.copies.count == 39)
        #expect(ig.visibleCopies.count == 27)

        let lastTris: [[Vec2]] = ig.visibleCopies.compactMap { copy in
            guard let item = copy.items.first(where: { $0.sourceID == ids.tri }),
                  case .polygon(let pts) = item.geometry else { return nil }
            return pts
        }
        #expect(lastTris.count == 27)

        func hasTriangle(_ target: [Vec2]) -> Bool {
            lastTris.contains { pts in
                pts.count == target.count && zip(pts, target).allSatisfy { $0.distance(to: $1) < 1e-9 }
            }
        }
        // 三个角上的最末层小三角形（边长为 8 / 2^3 = 1）
        #expect(hasTriangle([Vec2(0, 0), Vec2(1, 0), Vec2(0, 1)]))
        #expect(hasTriangle([Vec2(7, 0), Vec2(8, 0), Vec2(7, 1)]))
        #expect(hasTriangle([Vec2(0, 7), Vec2(1, 7), Vec2(0, 8)]))
    }

    @Test func depthReferencesSliderAndFollowsRename() throws {
        var (s, iterID, _) = nestedSquareSketch(depth: "n", onlyLast: false)
        let sliderID = s.add(.slider(value: 2, min: 0, max: 10, step: 1, x: -5, y: 5), name: "n", label: LabelSpec(visible: false))
        s.sortTopologically()

        // 初始 n = 2
        if case .iterationCopies(let ig)? = Solver.solve(s).geometry[iterID] {
            #expect(ig.actualDepth == 2 && ig.copies.count == 2)
        } else {
            Issue.record("n=2 求解失败")
        }

        // 拖动滑块到 5
        s[sliderID]?.definition = .slider(value: 5, min: 0, max: 10, step: 1, x: -5, y: 5)
        if case .iterationCopies(let ig)? = Solver.solve(s).geometry[iterID] {
            #expect(ig.actualDepth == 5 && ig.copies.count == 5)
        } else {
            Issue.record("n=5 求解失败")
        }

        // 拖动滑块到 0（不迭代）
        s[sliderID]?.definition = .slider(value: 0, min: 0, max: 10, step: 1, x: -5, y: 5)
        if case .iterationCopies(let ig)? = Solver.solve(s).geometry[iterID] {
            #expect(ig.actualDepth == 0 && ig.copies.isEmpty)
        } else {
            Issue.record("n=0 求解失败")
        }

        // 滑块改名 n -> k，迭代深度表达式跟着变
        s.rename(sliderID, to: "k")
        if case .iteration(let spec)? = s[iterID]?.definition {
            #expect(spec.depth == "k")
        } else {
            Issue.record()
        }
    }

    @Test func truncationAtCopyAndDepthLimits() throws {
        // 3 组对应、请求深度 9：第 1..7 层累计 3279 份 <= 8000，第 8 层 +6561 = 9840 > 8000，截断到第 7 层
        let (s1, iter1, _) = sierpinskiSketch(depth: "9", onlyLast: false)
        guard case .iterationCopies(let ig1)? = Solver.solve(s1).geometry[iter1] else {
            Issue.record(); return
        }
        #expect(ig1.truncated)
        #expect(ig1.actualDepth == 7)
        #expect(ig1.copies.count == 3279)
        #expect(ig1.truncationNotice == "份数太多，已只算到第 7 层")

        // 单组对应、请求深度 15：超过最大深度 12，截断到第 12 层
        let (s2, iter2, _) = nestedSquareSketch(depth: "15", onlyLast: false)
        guard case .iterationCopies(let ig2)? = Solver.solve(s2).geometry[iter2] else {
            Issue.record(); return
        }
        #expect(ig2.truncated)
        #expect(ig2.actualDepth == IterationSpec.maxDepth)
        #expect(ig2.copies.count == IterationSpec.maxDepth)
    }

    @Test func scriptRoundTripSingleAndMultiGroup() throws {
        let script = """
        n = slider(4, 0, 10, 1, -5, 4)
        A = point(0, 0)
        B = point(8, 0)
        C = point(0, 8)
        tri = polygon(A, B, C)
        D = midpoint(A, B)
        E = midpoint(B, C)
        F = midpoint(C, A)
        it1 = iterate([A, B, C] -> [A, D, F], [A, B, C] -> [D, B, E], [A, B, C] -> [F, E, C], depth=n, onlyLast=true)
        it2 = iterate([A, B] -> [A, D], depth=3)
        """
        let objs = try ConstructionScript.parse(script)
        let exported = ConstructionScript.export(objs)
        let reparsed = try ConstructionScript.parse(exported)
        #expect(ConstructionScript.export(reparsed) == exported)
        #expect(exported.contains("it1 = iterate([A, B, C] -> [A, D, F], [A, B, C] -> [D, B, E], [A, B, C] -> [F, E, C], depth=n, onlyLast=true)"))
        #expect(exported.contains("it2 = iterate([A, B] -> [A, D], depth=3)"))

        let res = Solver.solve(Sketch(objects: reparsed))
        let it1Obj = try #require(reparsed.first { $0.name == "it1" })
        guard case .iterationCopies(let ig)? = res.geometry[it1Obj.id] else { Issue.record(); return }
        #expect(ig.actualDepth == 4)
        #expect(ig.visibleCopies.count == 81)
    }

    @Test func deletingSourceOrTargetCascadesToIteration() throws {
        var (s1, iter1, ids1) = nestedSquareSketch(depth: "3")
        let removed1 = s1.remove([ids1.a])
        #expect(removed1.contains(iter1))
        #expect(!s1.contains(iter1))

        var (s2, iter2, ids2) = nestedSquareSketch(depth: "3")
        let removed2 = s2.remove([ids2.e])
        #expect(removed2.contains(iter2))
        #expect(!s2.contains(iter2))
    }

    @Test func excludesFreeObjectsFromIterationSubgraph() throws {
        var (s, iterID, _) = nestedSquareSketch(depth: "2")
        let ax = s.add(.axes(AxesSpec()), label: LabelSpec(visible: false))
        let txt = s.add(.text(x: 0, y: 0), label: LabelSpec(text: "hi"))
        let ink = s.add(.ink(InkSpec(points: [Vec2(0, 0), Vec2(1, 1)])))
        let btn = s.add(.button(ButtonSpec(title: "测试", action: .toggle(targets: [iterID]))))
        let res = Solver.solve(s)
        guard case .iterationCopies(let ig)? = res.geometry[iterID] else { Issue.record(); return }
        let copiedIDs = Set(ig.copies.flatMap(\.items).map(\.sourceID))
        #expect(!copiedIDs.contains(ax))
        #expect(!copiedIDs.contains(txt))
        #expect(!copiedIDs.contains(ink))
        #expect(!copiedIDs.contains(btn))
        #expect(!copiedIDs.contains(iterID))
    }
}
