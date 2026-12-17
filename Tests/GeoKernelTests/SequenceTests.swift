import Foundation
import Testing
@testable import GeoKernel

@Suite struct SequenceTests {
    @Test func explicitTermsAndPartialSums() throws {
        var s = Sketch()
        let spec = SequenceSpec(mode: .explicit, expr: "1/n", startIndex: 1, count: "5", plotStyle: .points, showPartialSums: true)
        let id = s.add(.sequence(spec), name: "a")
        let res = Solver.solve(s)
        guard case .sequence(let seq)? = res.geometry[id] else {
            Issue.record("未能解出数列几何")
            return
        }
        #expect(seq.terms.count == 5)
        #expect(abs((seq.term(at: 1) ?? 0) - 1.0) < 1e-12)
        #expect(abs((seq.term(at: 2) ?? 0) - 0.5) < 1e-12)
        #expect(abs((seq.term(at: 4) ?? 0) - 0.25) < 1e-12)
        #expect(abs((seq.term(at: 5) ?? 0) - 0.2) < 1e-12)
        // 前 5 项和：1 + 1/2 + 1/3 + 1/4 + 1/5 = 137/60
        #expect(abs((seq.partialSum(at: 5) ?? 0) - (137.0 / 60.0)) < 1e-12)
        #expect(seq.term(at: 0) == nil)
        #expect(seq.term(at: 6) == nil)
        #expect(!seq.truncated)
    }

    @Test func recursiveWithNAndStartZero() throws {
        var s = Sketch()
        // a_0 = 1, a_{n+1} = a_n + n + 1 -> a_0=1, a_1=2, a_2=4, a_3=7, a_4=11
        let spec = SequenceSpec(mode: .recursive, expr: "a + n + 1", first: "1", startIndex: 0, count: "5")
        let id = s.add(.sequence(spec), name: "a")
        let res = Solver.solve(s)
        guard case .sequence(let seq)? = res.geometry[id] else {
            Issue.record("未能解出递推数列")
            return
        }
        #expect(seq.terms.map(\.n) == [0, 1, 2, 3, 4])
        #expect(seq.terms.map(\.value) == [1, 2, 4, 7, 11])
        #expect(seq.terms.map(\.partialSum) == [1, 3, 7, 14, 25])
    }

    @Test func sliderReferencesAndCountLimit() throws {
        var s = Sketch()
        let qID = s.add(.slider(value: 0.5, min: 0.1, max: 2, step: 0.1, x: 0, y: 0), name: "q")
        let kID = s.add(.slider(value: 6.7, min: 1, max: 3000, step: 1, x: 0, y: -1), name: "k")
        let spec = SequenceSpec(mode: .recursive, expr: "q*a", first: "4*q", startIndex: 1, count: "k")
        let id = s.add(.sequence(spec), name: "b")

        var res = Solver.solve(s)
        guard case .sequence(let seq1)? = res.geometry[id] else {
            Issue.record("未能解出引用滑块的递推数列")
            return
        }
        // k = 6.7 向下取整为 6；首项 4*0.5 = 2，公比 0.5
        #expect(seq1.terms.count == 6)
        #expect(abs((seq1.term(at: 1) ?? 0) - 2.0) < 1e-12)
        #expect(abs((seq1.term(at: 4) ?? 0) - 0.25) < 1e-12)
        #expect(!seq1.truncated)

        // 超过上限 2000 时截断到 2000 并标记 truncated
        s[kID]?.definition = .slider(value: 2500, min: 1, max: 3000, step: 1, x: 0, y: -1)
        s[qID]?.definition = .slider(value: 1, min: 0.1, max: 2, step: 0.1, x: 0, y: 0)
        res = Solver.solve(s)
        guard case .sequence(let seq2)? = res.geometry[id] else {
            Issue.record("截断测试求解失败")
            return
        }
        #expect(seq2.requestedCount == 2500)
        #expect(seq2.terms.count == SequenceSpec.maxCount)
        #expect(seq2.truncated)
    }

    @Test func limitBandAndN0Detection() throws {
        var s = Sketch()
        let eID = s.add(.slider(value: 0.1, min: 0.01, max: 1, step: 0.01, x: 0, y: 0), name: "eps")
        // a_n = 1/n, N = 20, L = 0, eps = 0.1 -> n=10 时 0.1 不严格小于 0.1，从 n=11 起全部 < 0.1
        let spec = SequenceSpec(
            mode: .explicit, expr: "1/n", startIndex: 1, count: "20",
            showLimit: true, limitExpr: "0", epsExpr: "eps"
        )
        let id = s.add(.sequence(spec), name: "a")
        let res1 = Solver.solve(s)
        guard case .sequence(let seq1)? = res1.geometry[id], let band1 = seq1.limitBand else {
            Issue.record("未计算出极限带")
            return
        }
        #expect(band1.limit == 0)
        #expect(abs(band1.epsilon - 0.1) < 1e-12)
        #expect(band1.n0 == 11)

        // 缩小 eps 到 0.02（1/20 = 0.05 > 0.02），已算出的 20 项中尚未落入带内 -> n0 == nil
        s[eID]?.definition = .slider(value: 0.02, min: 0.01, max: 1, step: 0.01, x: 0, y: 0)
        let res2 = Solver.solve(s)
        guard case .sequence(let seq2)? = res2.geometry[id], let band2 = seq2.limitBand else {
            Issue.record("二次极限带求解失败")
            return
        }
        #expect(band2.n0 == nil)

        // 交错数列 (-1)^n / n，L = 0，eps = 0.25 -> |a_4| = 0.25 不满足，n >= 5 全满足
        let altSpec = SequenceSpec(
            mode: .explicit, expr: "(-1)^n / n", startIndex: 1, count: "10",
            showLimit: true, limitExpr: "0", epsExpr: "0.25"
        )
        let altID = s.add(.sequence(altSpec), name: "c")
        let res3 = Solver.solve(s)
        guard case .sequence(let seq3)? = res3.geometry[altID] else {
            Issue.record("交错数列求解失败")
            return
        }
        #expect(seq3.limitBand?.n0 == 5)
    }

    @Test func cobwebVerticesAndFunction() throws {
        var s = Sketch()
        // a_1 = 1, a_{n+1} = a/2 + 1 -> 1, 1.5, 1.75, 1.875
        let spec = SequenceSpec(
            mode: .recursive, expr: "a/2 + 1", first: "1", startIndex: 1, count: "4", plotStyle: .cobweb
        )
        let id = s.add(.sequence(spec), name: "b")
        let res = Solver.solve(s)
        guard case .sequence(let seq)? = res.geometry[id] else {
            Issue.record("蛛网图求解失败")
            return
        }
        #expect(seq.cobwebFunc != nil)
        #expect(abs((seq.cobwebFunc?.point(at: 1)?.y ?? 0) - 1.5) < 1e-12)
        // 顶点序列：(1,0) -> (1,1.5) -> (1.5,1.5) -> (1.5,1.75) -> (1.75,1.75) -> (1.75,1.875) -> (1.875,1.875)
        let expected: [Vec2] = [
            Vec2(1, 0),
            Vec2(1, 1.5), Vec2(1.5, 1.5),
            Vec2(1.5, 1.75), Vec2(1.75, 1.75),
            Vec2(1.75, 1.875), Vec2(1.875, 1.875),
        ]
        #expect(seq.cobwebPoints.count == expected.count)
        for (p, q) in zip(seq.cobwebPoints, expected) {
            #expect(p.distance(to: q) < 1e-12)
        }

        // 递推含 n 时，蛛网图的 g(x) 把 n 视为常数 1
        let withN = SequenceSpec(
            mode: .recursive, expr: "a/2 + n", first: "0", startIndex: 1, count: "3", plotStyle: .cobweb
        )
        let id2 = s.add(.sequence(withN), name: "d")
        let res2 = Solver.solve(s)
        guard case .sequence(let seq2)? = res2.geometry[id2] else {
            Issue.record("含 n 蛛网图求解失败")
            return
        }
        #expect(abs((seq2.cobwebFunc?.point(at: 2)?.y ?? 0) - 2.0) < 1e-12)
        // x_1=0, x_2=0/2+1=1, x_3=1/2+1=1.5
        #expect(seq2.cobwebPoints.count == 5)
        #expect(seq2.cobwebPoints[1].distance(to: Vec2(0, 1)) < 1e-12)
        #expect(seq2.cobwebPoints[3].distance(to: Vec2(1, 1.5)) < 1e-12)
    }

    @Test func expressionEvaluationAndDynamicText() throws {
        var s = Sketch()
        let kID = s.add(.slider(value: 3, min: 1, max: 10, step: 1, x: 0, y: 0), name: "k")
        let aSpec = SequenceSpec(mode: .explicit, expr: "2*n - 1", startIndex: 1, count: "10") // 1,3,5,7,9,...; S_n = n^2
        let bSpec = SequenceSpec(mode: .recursive, expr: "2*a", first: "1", startIndex: 1, count: "6") // 1,2,4,8,16,32; S_5 = 31
        _ = s.add(.sequence(aSpec), name: "a")
        let bID = s.add(.sequence(bSpec), name: "b")
        // 另一个对象在表达式中引用 a(5) 作为圆半径
        let oID = s.add(.freePoint(x: 0, y: 0), name: "O")
        let cID = s.add(.circleRadius(center: oID, radius: "a(5)"), name: "c1")
        let res = Solver.solve(s)
        let ctx = EvalContext.of(s, result: res)

        #expect(try ExprParser.parse("a(5)").evaluate(ctx) == 9)
        #expect(try ExprParser.parse("S_a(5)").evaluate(ctx) == 25)
        #expect(try ExprParser.parse("S_{a}(5)").evaluate(ctx) == 25)
        #expect(try ExprParser.parse("S(5)").evaluate(ctx) == 25) // 默认取数列 a 的和
        #expect(try ExprParser.parse("b(4)").evaluate(ctx) == 8)
        #expect(try ExprParser.parse("S_b(5)").evaluate(ctx) == 31)
        #expect(try ExprParser.parse("a(k) + b(k)").evaluate(ctx) == 5 + 4) // k = 3
        #expect(try ExprParser.parse("a(5)^2").evaluate(ctx) == 81)
        #expect(try ExprParser.parse("2a(5)").evaluate(ctx) == 18)

        // 动态文本替换
        #expect(DynamicText.substitute("a_5={{a(5)}}, S_5={{S_a(5)}}, b_4={{b(4)}}", context: ctx) == "a_5=9, S_5=25, b_4=8")
        // 超出范围显示 ?
        #expect(DynamicText.substitute("{{a(99)}}", context: ctx) == "?")
        // 圆半径引用了 a(5) = 9
        #expect(res.geometry[cID]?.asCircle?.radius == 9)

        // 改名同步：把 b 改名为 u，动态文本中的 {{b(4)}} 与 {{S_b(5)}} 同步更新
        let tID = s.add(.text(x: 0, y: 0), name: "T1", label: LabelSpec(text: "{{b(4)}}+{{S_b(5)}}"))
        s.rename(bID, to: "u")
        #expect(s[tID]?.label.text == "{{u(4)}}+{{S_u(5)}}")

        // 滑块隐式乘法回归：a(x-h)^2 仍然是 a * (x-h)^2（而不是 (a*(x-h))^2）
        let quadCtx = EvalContext(variables: ["a": 2, "x": 5, "h": 1])
        #expect(try ExprParser.parse("a(x-h)^2").evaluate(quadCtx) == 32)
        // 符号求导对 a(x-h)^2 依然正常
        let deriv = try Symbolic.derivative(try ExprParser.parse("a(x-h)^2"), "x")
        #expect(abs(try deriv.evaluate(quadCtx) - 16) < 1e-12)
        _ = kID
    }

    @Test func scriptRoundTripAndMissingParameters() throws {
        let script = """
        k = slider(15, 1, 50, 1, -4, 3)
        e = slider(0.2, 0.05, 1, 0.05, -4, 2)
        a = sequence("1/n", N=20, style=polyline, sums=true, limit="0", eps="e")
        b = sequence(recursive="a/2+1", first="1", start=0, N=k, style=cobweb)
        c = sequence("(-1)^n/n", N=12, style=numberLine)
        d = sequence("n^2", N=10, style=bars)
        """
        let objs = try ConstructionScript.parse(script)
        #expect(objs.count == 6)

        let exported = ConstructionScript.export(objs)
        let reparsed = try ConstructionScript.parse(exported)
        #expect(reparsed.count == objs.count)
        for (o1, o2) in zip(objs, reparsed) {
            #expect(o1.name == o2.name)
            #expect(o1.definition == o2.definition)
        }

        // 缺少参数检查：通项排除 n，递推排除 n 和 a
        let mExplicit = CurveAssistant.missingParameters(
            expressions: ["k*n + b"],
            independentVariables: ["n"],
            existingVariables: [],
            existingObjectNames: []
        )
        #expect(mExplicit == ["k", "b"])

        let mRecursive = CurveAssistant.missingParameters(
            expressions: ["q*a + d*n"],
            independentVariables: ["n", "a"],
            existingVariables: [],
            existingObjectNames: []
        )
        #expect(mRecursive == ["q", "d"])

        // 高阶递推脚本往返：斐波那契与新写法 a_n
        let fibScript = """
        f = sequence(recursive="a_n+a_{n-1}", first="1, 1", N=15)
        b = sequence(recursive="b_n/2+1", first="1", N=10, style=cobweb)
        """
        let fibObjs = try ConstructionScript.parse(fibScript)
        #expect(fibObjs.count == 2)
        let fibExported = ConstructionScript.export(fibObjs)
        let fibReparsed = try ConstructionScript.parse(fibExported)
        for (o1, o2) in zip(fibObjs, fibReparsed) {
            #expect(o1.name == o2.name)
            #expect(o1.definition == o2.definition)
        }

        // 缺少参数检查：a_n、a_{n-1}、b_n 不会被误判为滑块，多首项里的滑块名 p、q 能识别出来
        let recSpec = SequenceSpec(mode: .recursive, expr: "k*a_n + a_{n-1}", first: "p, q", count: "10")
        #expect(recSpec.missingParameters(name: "a", existingVariables: [], existingObjectNames: []) == ["k", "p", "q"])
        let bRecSpec = SequenceSpec(mode: .recursive, expr: "k*b_n + b_{n-1}", first: "1, 1", count: "10")
        #expect(bRecSpec.missingParameters(name: "b", existingVariables: [], existingObjectNames: []) == ["k"])
    }

    @Test func fibonacciAndHigherOrderRecurrences() throws {
        var s = Sketch()
        // 1. 斐波那契前 10 项：a_1 = 1, a_2 = 1, a_{n+1} = a_n + a_{n-1}
        let fibSpec = SequenceSpec(mode: .recursive, expr: "a_n + a_{n-1}", first: "1, 1", startIndex: 1, count: "10")
        let fibID = s.add(.sequence(fibSpec), name: "f")

        // 2. 二阶线性递推：a_{n+1} = 2a_n − a_{n−1} + 1（含全角减号 −、中文逗号、带花括号 a_{n}）
        // a_1=1, a_2=2 -> a_3=4, a_4=7, a_5=11, a_6=16
        let linSpec = SequenceSpec(mode: .recursive, expr: "2a_{n} − a_{n−1} + 1", first: "1，2", startIndex: 1, count: "6")
        let linID = s.add(.sequence(linSpec), name: "a")

        // 3. 起始项号 start = 0 的二阶递推：a_0 = 0, a_1 = 1 -> 0, 1, 1, 2, 3, 5
        let zeroStart = SequenceSpec(mode: .recursive, expr: "a_n + a_{n-1}", first: "0, 1", startIndex: 0, count: "6")
        let zID = s.add(.sequence(zeroStart), name: "z")

        // 4. 三阶递推（Tribonacci）：a_1=1, a_2=1, a_3=2 -> 1, 1, 2, 4, 7, 13
        let triSpec = SequenceSpec(mode: .recursive, expr: "a_n + a_{n-1} + a_{n-2}", first: "1, 1, 2", startIndex: 1, count: "6")
        let triID = s.add(.sequence(triSpec), name: "t")

        let res = Solver.solve(s)
        guard case .sequence(let fib)? = res.geometry[fibID],
              case .sequence(let lin)? = res.geometry[linID],
              case .sequence(let zSeq)? = res.geometry[zID],
              case .sequence(let tri)? = res.geometry[triID] else {
            Issue.record("高阶递推求解失败")
            return
        }
        #expect(fib.terms.map(\.n) == Array(1...10))
        #expect(fib.terms.map(\.value) == [1, 1, 2, 3, 5, 8, 13, 21, 34, 55])
        #expect(lin.terms.map(\.value) == [1, 2, 4, 7, 11, 16])
        #expect(zSeq.terms.map(\.n) == [0, 1, 2, 3, 4, 5])
        #expect(zSeq.terms.map(\.value) == [0, 1, 1, 2, 3, 5])
        #expect(tri.terms.map(\.value) == [1, 1, 2, 4, 7, 13])

        // 预览 LaTeX：a_n 与 a_{n-1} 原样显示，首项逐一列出
        #expect(fibSpec.previewLatex(name: "a") == #"a_{1}=1,\; a_{2}=1,\; a_{n+1}=a_n+a_{n-1}"#)
        #expect(linSpec.previewLatex(name: "a") == #"a_{1}=1,\; a_{2}=2,\; a_{n+1}=2a_n-a_{n-1}+1"#)
    }

    @Test func insufficientInitialTermsAndOrderLimitErrors() throws {
        let ctx = EvalContext()
        // 二阶递推只给一个首项：报错提示明确
        let missing2 = SequenceSpec(mode: .recursive, expr: "a_n + a_{n-1}", first: "1", count: "10")
        let err2 = SequenceSolver.validate(missing2, context: ctx)
        #expect(err2 == "二阶递推需要两个首项，例如 1, 1")
        #expect(SequenceSolver.solve(missing2, context: ctx) == nil)

        // 脚本解析同样报错
        #expect(throws: Error.self) {
            _ = try ConstructionScript.parse(#"a = sequence(recursive="a_n+a_{n-1}", first="1", N=10)"#)
        }

        // 三阶递推只给两个首项
        let missing3 = SequenceSpec(mode: .recursive, expr: "a_n + a_{n-1} + a_{n-2}", first: "1, 1", count: "10")
        #expect(SequenceSolver.validate(missing3, context: ctx) == "三阶递推需要三个首项，例如 1, 1, 2")

        // 超过 4 阶（a_{n-4}）报错
        let tooHigh = SequenceSpec(mode: .recursive, expr: "a_n + a_{n-4}", first: "1, 1, 1, 1, 1", count: "10")
        let errHigh = SequenceSolver.validate(tooHigh, context: ctx)
        #expect(errHigh?.contains("最多支持 4 阶") == true)
    }

    @Test func legacyAndNewSyntaxEquivalenceAndCustomNameAndSafety() throws {
        var s = Sketch()
        let oldSpec = SequenceSpec(mode: .recursive, expr: "a/2+1", first: "1", startIndex: 1, count: "8", plotStyle: .cobweb)
        let newSpec = SequenceSpec(mode: .recursive, expr: "a_n/2+1", first: "1", startIndex: 1, count: "8", plotStyle: .cobweb)
        let bracedSpec = SequenceSpec(mode: .recursive, expr: "a_{n}/2+1", first: "1", startIndex: 1, count: "8", plotStyle: .cobweb)
        let idOld = s.add(.sequence(oldSpec), name: "u")
        let idNew = s.add(.sequence(newSpec), name: "v")
        let idBraced = s.add(.sequence(bracedSpec), name: "w")

        // 对象名为 b 时，b_n 与 b_{n-1} 均可用
        let bSpec = SequenceSpec(mode: .recursive, expr: "b_n + b_{n-1}", first: "1, 1", startIndex: 1, count: "8")
        let idB = s.add(.sequence(bSpec), name: "b")

        // 保护其他标识符不被误替换：alpha、a_1、a2
        _ = s.add(.slider(value: 2, min: -5, max: 5, step: 0.1, x: 0, y: 0), name: "alpha")
        _ = s.add(.slider(value: 3, min: -5, max: 5, step: 0.1, x: 0, y: -1), name: "a_1")
        _ = s.add(.slider(value: 5, min: -5, max: 5, step: 0.1, x: 0, y: -2), name: "a2")
        let safeSpec = SequenceSpec(mode: .recursive, expr: "alpha*a_n + a_1 + a2", first: "1", startIndex: 1, count: "3")
        let idSafe = s.add(.sequence(safeSpec), name: "p")

        let res = Solver.solve(s)
        guard case .sequence(let seqOld)? = res.geometry[idOld],
              case .sequence(let seqNew)? = res.geometry[idNew],
              case .sequence(let seqBraced)? = res.geometry[idBraced],
              case .sequence(let seqB)? = res.geometry[idB],
              case .sequence(let seqSafe)? = res.geometry[idSafe] else {
            Issue.record("兼容与自定义符号测试求解失败")
            return
        }

        // 旧写法 a/2+1 与新写法 a_n/2+1、a_{n}/2+1 结果和蛛网图完全一致
        #expect(seqOld.terms == seqNew.terms)
        #expect(seqOld.terms == seqBraced.terms)
        #expect(seqOld.cobwebPoints == seqNew.cobwebPoints)
        #expect(seqOld.cobwebPoints == seqBraced.cobwebPoints)
        // 预览 LaTeX 都把前一项显示为 a_n，不显示成裸 a
        #expect(oldSpec.previewLatex(name: "a") == #"a_{1}=1,\; a_{n+1}=\frac{a_n}{2}+1"#)
        #expect(newSpec.previewLatex(name: "a") == #"a_{1}=1,\; a_{n+1}=\frac{a_n}{2}+1"#)

        // 对象名为 b 时 b_n、b_{n-1} 正确算出斐波那契
        #expect(seqB.terms.map(\.value) == [1, 1, 2, 3, 5, 8, 13, 21])
        #expect(bSpec.previewLatex(name: "b") == #"b_{1}=1,\; b_{2}=1,\; b_{n+1}=b_n+b_{n-1}"#)

        // alpha=2, a_1=3, a2=5, p_1=1 -> p_2 = 2*1+3+5 = 10 -> p_3 = 2*10+3+5 = 28
        #expect(seqSafe.terms.map(\.value) == [1, 10, 28])
    }

    @Test func cobwebDisabledForHigherOrder() throws {
        let fibCobweb = SequenceSpec(
            mode: .recursive,
            expr: "a_n + a_{n-1}",
            first: "1, 1",
            startIndex: 1,
            count: "6",
            plotStyle: .cobweb
        )
        #expect(fibCobweb.recursiveOrder(name: "a") == 2)
        #expect(!fibCobweb.supportsCobweb(name: "a"))
        #expect(fibCobweb.effectiveStyle(name: "a") == .points)
        #expect(!SequenceSpec.PlotStyle.available(for: .recursive, order: 2).contains(.cobweb))
        #expect(SequenceSpec.PlotStyle.available(for: .recursive, order: 1).contains(.cobweb))

        // 求解时自动退回点列且不生成蛛网曲线/折线
        let seq = try #require(SequenceSolver.solve(fibCobweb, context: EvalContext(), name: "a"))
        #expect(seq.plotStyle == .points)
        #expect(seq.cobwebFunc == nil)
        #expect(seq.cobwebPoints.isEmpty)
        #expect(seq.terms.map(\.value) == [1, 1, 2, 3, 5, 8])

        // 脚本里给二阶递推指定 style=cobweb 时直接报错
        #expect(throws: Error.self) {
            _ = try ConstructionScript.parse(#"f = sequence(recursive="a_n+a_{n-1}", first="1, 1", N=10, style=cobweb)"#)
        }
    }

    /// 可视化输入框打出的 qa_{n}（参数字母紧贴 a_n）也能认；希腊字母名不拆
    @Test func coefficientLetterTouchingTerm() throws {
        let ctx = EvalContext(variables: ["q": 2])
        let g = SequenceSpec(mode: .recursive, expr: "qa_{n}", first: "1", count: "5")
        let seq = try #require(SequenceSolver.solve(g, context: ctx, name: "a"))
        #expect(seq.terms.map(\.value) == [1, 2, 4, 8, 16])
        let h = SequenceSpec(mode: .recursive, expr: "qa_n+qa_{n-1}", first: "1, 1", count: "4")
        let seq2 = try #require(SequenceSolver.solve(h, context: ctx, name: "a"))
        #expect(seq2.terms.map(\.value) == [1, 1, 4, 10])
        #expect(g.previewLatex(name: "a").contains("a_n"))
    }

    @Test func estimatedLimitForBand() {
        let ctx = EvalContext()
        let conv = SequenceSpec(mode: .recursive, expr: "a_n/2+1", first: "1", count: "20")
        #expect(SequenceSolver.estimatedLimit(conv, context: ctx) == "2")
        let div = SequenceSpec(mode: .explicit, expr: "n", count: "20")
        #expect(SequenceSolver.estimatedLimit(div, context: ctx) == nil)
    }
}
