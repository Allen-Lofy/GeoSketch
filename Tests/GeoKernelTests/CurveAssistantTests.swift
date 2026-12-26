import Foundation
import Testing
@testable import GeoKernel

@Suite struct CurveAssistantTests {
    /// 遍历所有模式的常用预设，确认表达式和定义域均可正确解析、参数取 1 可求值，且能生成缩略图采样
    @Test func allPresetsParseEvaluateAndSample() throws {
        #expect(CurvePreset.graphPresets.count == 8)
        #expect(CurvePreset.parametricPresets.count == 6)
        #expect(CurvePreset.polarPresets.count == 6)

        for preset in CurvePreset.allPresets where preset.mode != .implicit {   // 隐函数是等式，另外测
            let primaryExpr = try ExprParser.parse(preset.primary)
            let secondaryExpr = try preset.secondary.map { try ExprParser.parse($0) }

            // 校验预设自带的定义域能正确解析且上限大于下限
            if !preset.minText.isEmpty && !preset.maxText.isEmpty {
                let lo = try ExprParser.parse(preset.minText).evaluate(EvalContext())
                let hi = try ExprParser.parse(preset.maxText).evaluate(EvalContext())
                #expect(lo.isFinite && hi.isFinite && hi > lo, "预设 \(preset.id) 定义域无效")
            }

            // 找出表达式中所有参数并全部赋值为 1，在若干点上求值验证不抛错
            let indep: Set<String>
            switch preset.mode {
            case .graph: indep = ["x"]
            case .parametric: indep = ["t"]
            case .polar, .implicit: indep = ["theta", "θ", "t"]
            }
            let exprList = [preset.primary] + (preset.secondary.map { [$0] } ?? [])
            let params = CurveAssistant.missingParameters(
                expressions: exprList,
                independentVariables: indep,
                existingVariables: [],
                existingObjectNames: []
            )
            var unitVars: [String: Double] = [:]
            for p in params { unitVars[p] = 1.0 }

            let testPoints = [0.25, 0.5, 1.2, 2.0, 3.0]
            var unitFiniteCount = 0
            for t in testPoints {
                var v = unitVars
                switch preset.mode {
                case .graph: v["x"] = t
                case .parametric: v["t"] = t
                case .polar, .implicit: v["theta"] = t; v["t"] = t
                }
                let ctx = EvalContext(variables: v)
                let y1 = try primaryExpr.evaluate(ctx)
                if let secondaryExpr {
                    let y2 = try secondaryExpr.evaluate(ctx)
                    if y1.isFinite && y2.isFinite { unitFiniteCount += 1 }
                } else if y1.isFinite {
                    unitFiniteCount += 1
                }
            }
            // log_a(x) 在底数 a = 1 时分母 ln(1) = 0，除此外其余预设参数全取 1 时均应得到有限值
            if preset.id != "graph-logarithmic" {
                #expect(unitFiniteCount >= 2, "预设 \(preset.id) 参数取 1 时有效求值点不足")
            }

            // 校验缩略图参数在采样范围内能求得有限值且采样出至少一条折线
            let polylines = preset.samplePolylines(samples: 60)
            #expect(!polylines.isEmpty, "预设 \(preset.id) 缩略图采样为空")
            #expect(polylines.allSatisfy { $0.count >= 2 })
        }
    }

    /// 隐函数预设：字母和缩略图参数对得上，画出来的点都满足方程，参数全取 1 时也画得出来
    @Test func implicitPresets() throws {
        #expect(CurvePreset.implicitPresets.filter { !$0.isPolar }.count == 8 && CurvePreset.implicitPresets.filter(\.isPolar).count == 4)
        for p in CurvePreset.implicitPresets {
            #expect(ImplicitGeom.freeVariables(p.primary, polar: p.isPolar) == Set(p.thumbnailVariables.keys), "\(p.id)")
            for vars in [p.thumbnailVariables, p.thumbnailVariables.mapValues { _ in 1 }] {
                let g = ImplicitGeom(equation: p.primary, polar: p.isPolar, variables: vars)
                let pts = g.samples(in: Vec2(-5, -5), Vec2(5, 5), pixel: 0.02).flatMap { $0 }
                #expect(pts.count > 20, "\(p.id) \(vars)")
                guard !p.isPolar else { continue }      // 极坐标的负半径点不能直接代入
                for q in pts {
                    let h = 1e-5, gx = (g.value(at: q + Vec2(h, 0)) - g.value(at: q - Vec2(h, 0))) / (2 * h), gy = (g.value(at: q + Vec2(0, h)) - g.value(at: q - Vec2(0, h))) / (2 * h)
                    let slope = Vec2(gx, gy).length
                    if slope > 0.05 { #expect(abs(g.value(at: q)) / slope < 0.01, "\(p.id) \(q)") }
                }
            }
            #expect(!p.samplePolylines(samples: 60).isEmpty)
        }
    }

    /// 找出缺少的参数名：排除自变量、常数、已有滑块、已有对象名、几何度量参数与积分绑定变量
    @Test func missingParametersExtraction() {
        // y = f(x) 基本情况与顺序去重
        #expect(CurveAssistant.missingParameters(
            expressions: ["a x^{2} + b x + c + a"],
            independentVariables: ["x"],
            existingVariables: [],
            existingObjectNames: []
        ) == ["a", "b", "c"])

        // 排除 pi、e、已有滑块与已有对象名
        #expect(CurveAssistant.missingParameters(
            expressions: [#"k \cdot x + b + \pi + e + m + A"#],
            independentVariables: ["x"],
            existingVariables: ["k"],
            existingObjectNames: ["A", "m"]
        ) == ["b"])

        // 希腊字母参数
        #expect(CurveAssistant.missingParameters(
            expressions: [#"A\sin(\omega x+\varphi)"#],
            independentVariables: ["x"],
            existingVariables: ["A"],
            existingObjectNames: []
        ) == ["omega", "varphi"])

        // 用户手打连写乘法（如 kx+b、ax^2+bx+c、sin(at)）能正确拆出参数
        #expect(CurveAssistant.missingParameters(
            expressions: ["kx+b"],
            independentVariables: ["x"],
            existingVariables: [],
            existingObjectNames: []
        ) == ["k", "b"])
        #expect(CurveAssistant.missingParameters(
            expressions: ["ax^2+bx+c"],
            independentVariables: ["x"],
            existingVariables: ["b"],
            existingObjectNames: []
        ) == ["a", "c"])
        #expect(CurveAssistant.missingParameters(
            expressions: [#"\sin(at)"#, #"\sin(bt)"#],
            independentVariables: ["t"],
            existingVariables: [],
            existingObjectNames: []
        ) == ["a", "b"])

        // 合法的多字母参数名（不含自变量或含数字/下划线）不被误拆
        #expect(CurveAssistant.missingParameters(
            expressions: ["k1 * x + amp"],
            independentVariables: ["x"],
            existingVariables: [],
            existingObjectNames: []
        ) == ["k1", "amp"])

        // 极坐标模式排除 theta / θ / t
        #expect(CurveAssistant.missingParameters(
            expressions: [#"a\cos(k\theta) + b"#],
            independentVariables: ["theta", "θ", "t"],
            existingVariables: [],
            existingObjectNames: []
        ) == ["a", "k", "b"])

        // 几何度量函数参数与积分绑定变量不误报为缺少滑块
        #expect(CurveAssistant.missingParameters(
            expressions: [#"len(A, B) * x + \int_0^x t\,dt + p"#],
            independentVariables: ["x"],
            existingVariables: [],
            existingObjectNames: ["A", "B"]
        ) == ["p"])

        // 语法错误表达式安全跳过
        #expect(CurveAssistant.missingParameters(
            expressions: ["a +", "b * x"],
            independentVariables: ["x"],
            existingVariables: [],
            existingObjectNames: []
        ) == ["b"])
    }

    /// 结合 Sketch 的便捷重载
    @Test func missingParametersFromSketch() {
        var sketch = Sketch()
        sketch.add(.slider(value: 1, min: -5, max: 5, step: 0.1, x: 0, y: 0), name: "a")
        sketch.add(.freePoint(x: 1, y: 2), name: "P")
        let missing = CurveAssistant.missingParameters(
            expressions: ["a x^{2} + b x + c + x(P)"],
            independentVariables: ["x"],
            in: sketch
        )
        #expect(missing == ["b", "c"])
    }

    /// y = f(x) 性质计算：零点、极大/极小值点、y 轴交点与最多 3 个的截断格式
    @Test func functionPropertiesCalculation() throws {
        let quad = try #require(CurveAssistant.properties(
            expr: "x^2 - 2x",
            xMin: nil, xMax: nil,
            visibleX: -5...5,
            variables: [:]
        ))
        #expect(quad.zeros.count == 2)
        #expect(abs(quad.zeros[0].x - 0) < 1e-6)
        #expect(abs(quad.zeros[1].x - 2) < 1e-6)
        #expect(quad.extrema.count == 1)
        #expect(!quad.extrema[0].isMaximum)
        #expect(abs(quad.extrema[0].point.x - 1) < 1e-6)
        #expect(abs(quad.extrema[0].point.y - (-1)) < 1e-6)
        #expect(quad.yIntercept != nil && abs(quad.yIntercept!.y) < 1e-9)
        #expect(quad.zerosText == "$x=0$，$2$")
        #expect(quad.extremaText == #"极小 $(1,\,-1)$"#)
        #expect(quad.yInterceptText == #"$(0,\,0)$"#)

        // 极大值尖点与绝对值
        let peak = try #require(CurveAssistant.properties(
            expr: #"1 - \left|x\right|"#,
            xMin: nil, xMax: nil,
            visibleX: -4...4,
            variables: [:]
        ))
        #expect(peak.extrema.count == 1)
        #expect(peak.extrema[0].isMaximum)
        #expect(abs(peak.extrema[0].point.x) < 1e-6)
        #expect(abs(peak.extrema[0].point.y - 1) < 1e-6)

        // 超过 3 个零点/极值点时仅保留 3 个并带省略号
        let sine = try #require(CurveAssistant.properties(
            expr: #"\sin(x)"#,
            xMin: nil, xMax: nil,
            visibleX: -10...10,
            variables: [:],
            limit: 3
        ))
        #expect(sine.zeros.count == 3)
        #expect(sine.totalZeros > 3)
        #expect(sine.zerosText.hasSuffix("…"))
        #expect(sine.extrema.count == 3)
        #expect(sine.totalExtrema > 3)
        #expect(sine.extremaText.hasSuffix("…"))

        // 定义域不包含 x = 0 时没有 y 轴交点
        let shifted = try #require(CurveAssistant.properties(
            expr: "x - 2",
            xMin: 1, xMax: 5,
            visibleX: -5...5,
            variables: [:]
        ))
        #expect(shifted.yIntercept == nil)
        #expect(shifted.yInterceptText == "无")
    }

    @Test func logBaseStartsAtTwo() {
        #expect(CurveAssistant.suggestedValue(for: "a", in: [#"\log_{a}x"#]) == 2)
        #expect(CurveAssistant.suggestedValue(for: "a", in: [#"\log_a x"#]) == 2)
        #expect(CurveAssistant.suggestedValue(for: "a", in: [#"\log_ab"#]) == 1)
        #expect(CurveAssistant.suggestedValue(for: "k", in: [#"kx+\log_{a}x"#]) == 1)
    }
}
