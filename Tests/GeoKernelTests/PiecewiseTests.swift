import Foundation
import Testing
@testable import GeoKernel

/// 分段函数与周期延拓内核测试
struct PiecewiseTests {
    private func solveFunction(_ spec: PiecewiseSpec, sliders: [(String, Double)] = []) throws -> FunctionGeom {
        var s = Sketch()
        for (name, v) in sliders {
            s.add(.slider(value: v, min: -10, max: 10, step: 0.1, x: 0, y: 0), name: name)
        }
        let id = s.add(.piecewise(spec), name: "f")
        guard case .function(let f)? = Solver.evaluate(s)[id] else {
            throw Failure()
        }
        return f
    }
    private struct Failure: Error {}

    @Test func evaluationOpenClosedAndUndefined() throws {
        // f(x) = x^2 (x < 0)，2x + 1 (0 <= x < 2)，在 x >= 2 无定义
        let spec = PiecewiseSpec(pieces: [
            PiecewisePiece(expr: "x^2", lo: "", hi: "0", loClosed: false, hiClosed: false),
            PiecewisePiece(expr: "2x+1", lo: "0", hi: "2", loClosed: true, hiClosed: false),
        ])
        let f = try solveFunction(spec)
        #expect(f.isGraph)
        #expect(f.isPiecewise)
        // x < 0 走第一段
        #expect(abs(try #require(f.point(at: -3)).y - 9) < 1e-12)
        // x = 0 在第一段开、第二段闭 → 走第二段得 1
        #expect(abs(try #require(f.point(at: 0)).y - 1) < 1e-12)
        // x = 1.5 走第二段得 4
        #expect(abs(try #require(f.point(at: 1.5)).y - 4) < 1e-12)
        // x = 2 为开端点，无定义；x = 3 不在任何段，无定义
        #expect(f.point(at: 2) == nil)
        #expect(f.point(at: 3) == nil)

        // 区间边界支持表达式（2\pi）和滑块变量
        let sliderSpec = PiecewiseSpec(pieces: [
            PiecewisePiece(expr: "k*x", lo: "0", hi: #"2\pi"#, loClosed: true, hiClosed: true),
        ])
        let fs = try solveFunction(sliderSpec, sliders: [("k", 2)])
        #expect(abs(try #require(fs.point(at: .pi)).y - 2 * .pi) < 1e-9)
        #expect(abs(try #require(fs.point(at: 2 * .pi)).y - 4 * .pi) < 1e-9)
        #expect(fs.point(at: -0.1) == nil)
    }

    @Test func periodicExtensionBothAndRight() throws {
        // f_0(x) = x^2，x ∈ [0, 2)，周期 T = 2（两边延拓）
        let bothSpec = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "x^2", lo: "0", hi: "2", loClosed: true, hiClosed: false)],
            period: "2",
            extend: .both
        )
        let fBoth = try solveFunction(bothSpec)
        #expect(abs(try #require(fBoth.point(at: 0)).y - 0) < 1e-12)
        #expect(abs(try #require(fBoth.point(at: 1)).y - 1) < 1e-12)
        #expect(abs(try #require(fBoth.point(at: 2)).y - 0) < 1e-12)
        #expect(abs(try #require(fBoth.point(at: 3.5)).y - 2.25) < 1e-12)
        // 负方向：x = -0.5 → u = 1.5 → 2.25；x = -2 → u = 0 → 0；x = -3 → u = 1 → 1
        #expect(abs(try #require(fBoth.point(at: -0.5)).y - 2.25) < 1e-12)
        #expect(abs(try #require(fBoth.point(at: -2)).y - 0) < 1e-12)
        #expect(abs(try #require(fBoth.point(at: -3)).y - 1) < 1e-12)

        // 只往右延拓：x < 0 无定义，x >= 0 照常延拓
        let rightSpec = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "x^2", lo: "0", hi: "2", loClosed: true, hiClosed: false)],
            period: "2",
            extend: .right
        )
        let fRight = try solveFunction(rightSpec)
        #expect(fRight.point(at: -0.01) == nil)
        #expect(fRight.point(at: -2) == nil)
        #expect(abs(try #require(fRight.point(at: 0)).y - 0) < 1e-12)
        #expect(abs(try #require(fRight.point(at: 2)).y - 0) < 1e-12)
        #expect(abs(try #require(fRight.point(at: 5)).y - 1) < 1e-12)

        // 基准段起点非 0：[-1, 1)，T = 2
        let shiftedSpec = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "x+1", lo: "-1", hi: "1", loClosed: true, hiClosed: false)],
            period: "2",
            extend: .both
        )
        let fShift = try solveFunction(shiftedSpec)
        #expect(abs(try #require(fShift.point(at: -1)).y - 0) < 1e-12)
        #expect(abs(try #require(fShift.point(at: 1)).y - 0) < 1e-12)
        #expect(abs(try #require(fShift.point(at: -2)).y - 1) < 1e-12) // -2 -> u = 0 -> 1
    }

    @Test func endpointVisibilityAndContinuityRule() throws {
        // 1. 跳跃间断：x^2 (x < 0), 2x+1 (x >= 0) → 在 x=0 画 (0,0) 空心 和 (0,1) 实心
        let jumpSpec = PiecewiseSpec(pieces: PiecewiseSpec.defaultPieces)
        let fJump = try solveFunction(jumpSpec)
        guard case .piecewise(let pwJump) = fJump.form else { Issue.record(); return }
        let epsJump = pwJump.visibleEndpoints(in: -5...5, variables: [:])
        #expect(epsJump.count == 2)
        #expect(epsJump.contains { abs($0.point.x) < 1e-9 && abs($0.point.y - 0) < 1e-9 && !$0.closed })
        #expect(epsJump.contains { abs($0.point.x) < 1e-9 && abs($0.point.y - 1) < 1e-9 && $0.closed })

        // 2. 相邻两段连续且该点有定义：-x (x < 0), x (x >= 0) → 不画点
        let contSpec = PiecewiseSpec(pieces: [
            PiecewisePiece(expr: "-x", lo: "", hi: "0", loClosed: false, hiClosed: false),
            PiecewisePiece(expr: "x", lo: "0", hi: "", loClosed: true, hiClosed: false),
        ])
        let fCont = try solveFunction(contSpec)
        guard case .piecewise(let pwCont) = fCont.form else { Issue.record(); return }
        #expect(pwCont.visibleEndpoints(in: -5...5, variables: [:]).isEmpty)

        // 3. 左右极限相等但两端均开（该点无定义）：画一个空心点
        let holeSpec = PiecewiseSpec(pieces: [
            PiecewisePiece(expr: "x^2", lo: "", hi: "0", loClosed: false, hiClosed: false),
            PiecewisePiece(expr: "x^2", lo: "0", hi: "", loClosed: false, hiClosed: false),
        ])
        let fHole = try solveFunction(holeSpec)
        guard case .piecewise(let pwHole) = fHole.form else { Issue.record(); return }
        let epsHole = pwHole.visibleEndpoints(in: -5...5, variables: [:])
        #expect(epsHole.count == 1)
        #expect(!epsHole[0].closed && abs(epsHole[0].point.x) < 1e-9 && abs(epsHole[0].point.y) < 1e-9)

        // 4. 周期延拓锯齿波 x on [0, 2), T=2 → 每个周期分界处画空心和实心；连续三角波不画点
        let sawSpec = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "x", lo: "0", hi: "2", loClosed: true, hiClosed: false)],
            period: "2", extend: .both
        )
        let fSaw = try solveFunction(sawSpec)
        guard case .piecewise(let pwSaw) = fSaw.form else { Issue.record(); return }
        let epsSaw = pwSaw.visibleEndpoints(in: -1...3, variables: [:])
        // 视野 [-1, 3] 内有 x = 0 和 x = 2 两处跳跃，每处 2 个点，共 4 个点
        #expect(epsSaw.count == 4)
        #expect(epsSaw.filter(\.closed).count == 2)
        #expect(epsSaw.filter { !$0.closed }.count == 2)

        let triSpec = PiecewiseSpec(
            pieces: [
                PiecewisePiece(expr: "x", lo: "0", hi: "1", loClosed: true, hiClosed: true),
                PiecewisePiece(expr: "2-x", lo: "1", hi: "2", loClosed: false, hiClosed: false),
            ],
            period: "2", extend: .both
        )
        let fTri = try solveFunction(triSpec)
        guard case .piecewise(let pwTri) = fTri.form else { Issue.record(); return }
        #expect(pwTri.visibleEndpoints(in: -4...4, variables: [:]).isEmpty)

        // 5. showEndpoints = false 时不画端点
        let hideSpec = PiecewiseSpec(pieces: PiecewiseSpec.defaultPieces, showEndpoints: false)
        let fHide = try solveFunction(hideSpec)
        guard case .piecewise(let pwHide) = fHide.form else { Issue.record(); return }
        #expect(pwHide.visibleEndpoints(in: -5...5, variables: [:]).isEmpty)
    }

    @Test func zerosAndExtremaOnPiecewise() throws {
        // 1. 段内零点与极值点：f(x) = (x+1)^2 - 1 (x < 0), 2x - 1 (x >= 0)
        // 第一段零点 x = -2（x=0 是开端点，不计），极小值 (-1, -1)；第二段零点 x = 0.5
        let spec = PiecewiseSpec(pieces: [
            PiecewisePiece(expr: "(x+1)^2-1", lo: "", hi: "0", loClosed: false, hiClosed: false),
            PiecewisePiece(expr: "2x-1", lo: "0", hi: "", loClosed: true, hiClosed: false),
        ])
        let f = try solveFunction(spec)
        let zeros = FunctionFeatures.zeros(f)
        #expect(zeros.count == 2)
        #expect(abs(zeros[0].x - (-2)) < 1e-7)
        #expect(abs(zeros[1].x - 0.5) < 1e-7)

        let extrema = FunctionFeatures.extrema(f)
        #expect(extrema.count == 1)
        #expect(abs(extrema[0].x - (-1)) < 1e-7 && abs(extrema[0].y - (-1)) < 1e-7)

        // 2. 连续衔接点处的尖点极值：f(x) = -x (x < 0), x (x >= 0)
        let vee = try solveFunction(PiecewiseSpec(pieces: [
            PiecewisePiece(expr: "-x", lo: "", hi: "0", loClosed: false, hiClosed: false),
            PiecewisePiece(expr: "x", lo: "0", hi: "", loClosed: true, hiClosed: false),
        ]))
        let veeZeros = FunctionFeatures.zeros(vee)
        let veeExtrema = FunctionFeatures.extrema(vee)
        #expect(veeZeros.contains { abs($0.x) < 1e-7 && abs($0.y) < 1e-7 })
        #expect(veeExtrema.contains { abs($0.x) < 1e-7 && abs($0.y) < 1e-7 })

        // 3. 周期延拓函数的极值点：f(x) = (x-1)^2 - 1 on [0, 2), T = 2，在 [-2, 4] 内应有 x = -1, 1, 3 处极值
        let per = try solveFunction(PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "(x-1)^2-1", lo: "0", hi: "2", loClosed: true, hiClosed: false)],
            period: "2", extend: .both
        ))
        var clipped = per
        clipped.tMin = -2; clipped.tMax = 4
        let perExtrema = FunctionFeatures.extrema(clipped)
        #expect(perExtrema.contains { abs($0.x - (-1)) < 1e-6 && abs($0.y - (-1)) < 1e-6 })
        #expect(perExtrema.contains { abs($0.x - 1) < 1e-6 && abs($0.y - (-1)) < 1e-6 })
        #expect(perExtrema.contains { abs($0.x - 3) < 1e-6 && abs($0.y - (-1)) < 1e-6 })
    }

    @Test func scriptRoundTripAndSliderRename() throws {
        var s = Sketch()
        let sid = s.add(.slider(value: 2, min: 0.5, max: 5, step: 0.5, x: -4, y: 4), name: "a", label: LabelSpec(visible: false))
        let spec1 = PiecewiseSpec(pieces: PiecewiseSpec.defaultPieces)
        let spec2 = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "a*x^2", lo: "0", hi: "a", loClosed: true, hiClosed: false)],
            period: "a",
            extend: .right,
            showEndpoints: false
        )
        s.add(.piecewise(spec1), name: "f")
        s.add(.piecewise(spec2), name: "g")

        let text = ConstructionScript.export(s.objects)
        #expect(text.contains(#"piecewise("x^2", "", "0", "()", "2x+1", "0", "", "[)")"#))
        #expect(text.contains("period=[0,a)"))
        #expect(text.contains("range=[0,]"))
        #expect(text.contains("endpoints=false"))

        let parsed = try ConstructionScript.parse(text)
        #expect(parsed.count == s.objects.count)
        #expect(parsed[1].definition == .piecewise(spec1))
        #expect(parsed[2].definition == .piecewise(spec2))
        // 再导出一次完全一致
        #expect(ConstructionScript.export(parsed) == text)

        // 重命名滑块 a -> b，分段函数里的表达式、端点、周期都联动改名
        s.rename(sid, to: "b")
        if case .piecewise(let updated) = s.objects[2].definition {
            #expect(updated.pieces[0].expr == "b*x^2")
            #expect(updated.pieces[0].hi == "b")
            #expect(updated.periodHi == "b")
        } else {
            Issue.record("预期仍是 piecewise")
        }
    }

    @Test func periodicSeamsAndClipping() throws {
        for lc in [true, false] {
            for hc in [true, false] {
                let spec = PiecewiseSpec(pieces: [PiecewisePiece(expr: "x", lo: "-4", hi: "3")],
                                         periodLo: "-1", periodHi: "1", periodLoClosed: lc, periodHiClosed: hc)
                let f = try solveFunction(spec)
                guard case .piecewise(let pw) = f.form else { Issue.record(); return }
                for x in [-3.0, -1, 1, 3] {
                    let expected: Double? = lc ? -1 : (hc ? 1 : nil)
                    #expect(f.point(at: x)?.y == expected)
                    let dots = pw.visibleEndpoints(in: x...x, variables: [:])
                    #expect(dots.count == 2)
                    #expect(dots.contains { $0.point == Vec2(x, -1) && $0.closed == lc })
                    #expect(dots.contains { $0.point == Vec2(x, 1) && $0.closed == hc })
                }
                #expect(f.point(at: 2.5)?.y == 0.5)
                let hint = try #require(CurveAssistant.periodHint(spec))
                #expect(hint.fits == !(lc && hc))
                #expect(hint.text.contains("两个值") == (lc && hc))
                #expect(hint.length == "2")
            }
        }
    }

    @Test func rangeAndSliderBounds() throws {
        var spec = PiecewiseSpec(pieces: [PiecewisePiece(expr: "x")], periodLo: "-a", periodHi: "a",
                                 periodLoClosed: false, periodHiClosed: true, rangeLo: "-3*a", rangeHi: "a+1.5")
        let f = try solveFunction(spec, sliders: [("a", 1)])
        #expect(f.tMin == -3 && f.tMax == 2.5)
        #expect(f.point(at: -3)?.y == 1)
        #expect(f.point(at: -3.001) == nil)
        #expect(f.point(at: 2.5)?.y == 0.5)
        #expect(f.point(at: 2.501) == nil)
        guard case .piecewise(let pw) = f.form else { Issue.record(); return }
        let dots = pw.visibleEndpoints(in: -6...6, variables: f.variables)
        #expect(dots.allSatisfy { (-3...2.5).contains($0.point.x) })
        #expect(dots.contains { $0.point == Vec2(-3, 1) && $0.closed })
        #expect(dots.contains { $0.point == Vec2(2.5, 0.5) && $0.closed })
        #expect(FunctionFeatures.zeros(f).map(\.x) == [-2, 0, 2])
        spec.rangeLo = ""
        spec.rangeHi = "a"
        let left = try solveFunction(spec, sliders: [("a", 2)])
        #expect(left.point(at: -8)?.y == 0)
        #expect(left.point(at: 2)?.y == 2)
        #expect(left.point(at: 3) == nil)
        spec.rangeLo = "a"
        spec.rangeHi = ""
        let right = try solveFunction(spec, sliders: [("a", 2)])
        #expect(right.point(at: 2)?.y == 2)
        #expect(right.point(at: 1) == nil)
        #expect(right.point(at: 8)?.y == 0)
    }

    @Test func featurePointsRespectSeams() throws {
        var spec = PiecewiseSpec(pieces: [PiecewisePiece(expr: "x-1")], periodLo: "-1", periodHi: "1",
                                 periodHiClosed: true, rangeLo: "-1", rangeHi: "3")
        let both = try solveFunction(spec)
        #expect(FunctionFeatures.zeros(both).map(\.x) == [-1, 1, 3])
        spec.periodHiClosed = false
        #expect(try FunctionFeatures.zeros(solveFunction(spec)).isEmpty)
        spec.pieces[0].expr = "x^2"
        spec.periodLoClosed = false
        let open = try solveFunction(spec)
        #expect(FunctionFeatures.extrema(open).map(\.x) == [0, 2])
        spec.periodHiClosed = true
        let closed = try solveFunction(spec)
        #expect(FunctionFeatures.extrema(closed).map(\.x) == [0, 1, 2])
        spec.rangeHi = "-1"
        spec.pieces[0].expr = "x-1"
        let single = try solveFunction(spec)
        #expect(FunctionFeatures.zeros(single).map(\.x) == [-1])
    }

    @Test func hintsCoverageAndDraft() throws {
        let pieces = [PiecewisePiece(expr: "x^2", lo: "-1", hi: "0"),
                      PiecewisePiece(expr: "x^2", lo: "0", hi: "1", hiClosed: true)]
        var draft = PeriodDraft()
        draft.suggest(PiecewiseSpec.defaultPieces)
        #expect(draft.lo.isEmpty && draft.hi.isEmpty)
        draft.suggest(pieces)
        #expect(draft.lo == "-1" && draft.hi == "1")
        draft.hiClosed = true
        draft.rangeLo = "-5"
        draft.rangeHi = "5"
        var spec = draft.spec(pieces, showEndpoints: true)
        let hint = try #require(CurveAssistant.periodHint(spec))
        #expect(hint.fits && hint.text.contains("每隔 2") && hint.text.contains("[−5, 5]"))
        let f = try solveFunction(spec)
        guard case .piecewise(let pw) = f.form else { Issue.record(); return }
        #expect(pw.visibleEndpoints(in: -4...4, variables: [:]).isEmpty)
        spec.pieces[1].loClosed = false
        #expect(CurveAssistant.periodHint(spec)?.fits == false)
        #expect(try solveFunction(spec).point(at: 2) == nil)
        spec.pieces[1].lo = "0.5"
        #expect(CurveAssistant.periodHint(spec)?.text.contains("未覆盖") == true)
        spec.periodHi = "-1"
        #expect(CurveAssistant.periodHint(spec)?.text.contains("大于 0") == true)
        draft.lo = ""
        draft.hi = ""
        draft.suggest(pieces)
        #expect(draft.lo.isEmpty && draft.hi.isEmpty)
        #expect(try solveFunction(draft.spec(pieces, showEndpoints: true)).point(at: 2) == nil)
    }

    @Test func legacyFilesScriptsAndNewIntervals() throws {
        let json = #"{"pieces":[{"expr":"x","lo":"1","hi":"2","loClosed":true,"hiClosed":false},{"expr":"x","lo":"-1","hi":"1","loClosed":true,"hiClosed":false}],"period":"2","extend":"right"}"#
        let migrated = try JSONDecoder().decode(PiecewiseSpec.self, from: Data(json.utf8))
        #expect(migrated.periodLo == "-1" && migrated.rangeLo == "-1")
        #expect(migrated.periodLoClosed && !migrated.periodHiClosed && migrated.showEndpoints)
        let f = try solveFunction(migrated)
        #expect(f.point(at: -2) == nil && f.point(at: 1)?.y == -1)
        let old = try ConstructionScript.parse(#"f = piecewise("x","1","2","[)","x","-1","1","[)", period="2", extend=right)"#)
        #expect(old[0].definition == .piecewise(migrated))
        let data = try JSONEncoder().encode(migrated)
        #expect(try JSONDecoder().decode(PiecewiseSpec.self, from: data) == migrated)
        #expect(!String(decoding: data, as: UTF8.self).contains(#""period":"#))
        let dynamic = PiecewiseSpec(pieces: [PiecewisePiece(expr: "x", lo: "a"), PiecewisePiece(expr: "x", lo: "b")],
                                    period: "2", extend: .right)
        #expect(try solveFunction(dynamic, sliders: [("a", 3), ("b", -1)]).tMin == -1)
        #expect(try solveFunction(dynamic, sliders: [("a", -2), ("b", 0)]).tMin == -2)
        for interval in ["[-1,1)", "(-1,1]", "[min(-1,0),1]", "(-1,1)"] {
            let script = #"f = piecewise("x","","","()", period=\#(interval), range=[,max(2,5)])"#
            let objs = try ConstructionScript.parse(script)
            let exported = ConstructionScript.export(objs)
            #expect(exported.contains("period=\(interval), range=[,max(2,5)]"))
            #expect(try ConstructionScript.parse(exported)[0].definition == objs[0].definition)
        }
    }

    @Test func emptyPeriodsAndInvalidBounds() throws {
        let piece = PiecewisePiece(expr: "x", lo: "", hi: "")
        let legacy = PiecewiseSpec(pieces: [piece], period: "2", extend: .right)
        #expect(legacy.periodLo == "0" && legacy.rangeLo == "0")
        var spec = PiecewiseSpec(pieces: [piece], periodLo: "1", periodHi: "0")
        #expect(throws: ExprError.self) { try PiecewiseGeom(spec: spec, variables: [:]) }
        spec.periodHi = "2"
        spec.rangeLo = "a"
        spec.rangeHi = "a-1"
        #expect(throws: ExprError.self) { try PiecewiseGeom(spec: spec, variables: ["a": 2]) }
        spec.rangeLo = ""
        spec.rangeHi = ""
        spec.pieces = [PiecewisePiece(expr: "x", lo: "3", hi: "4")]
        let f = try solveFunction(spec)
        #expect(f.point(at: 3.5) == nil)
        #expect(CurveAssistant.periodHint(spec)?.fits == false)
        spec.pieces = [PiecewisePiece(expr: "x", lo: "1", hi: "2", loClosed: false, hiClosed: true)]
        #expect(try solveFunction(spec).point(at: 1) == nil)
        #expect(CurveAssistant.periodHint(spec)?.fits == false)
        spec.periodLoClosed = false
        spec.periodHiClosed = true
        #expect(try solveFunction(spec).point(at: 1)?.y == 2)
        #expect(CurveAssistant.periodHint(spec)?.fits == true)
    }

    @Test func sliderRenameInBoundsAndNewFilePrecedence() throws {
        let mixed = #"{"pieces":[{"expr":"x","lo":"","hi":"","loClosed":true,"hiClosed":false}],"period":"9","extend":"right","periodLo":"-a","periodHi":"a","rangeLo":"-3*a","rangeHi":"3*a"}"#
        var s = Sketch()
        let id = s.add(.slider(value: 1, min: 0, max: 5, step: 0.1, x: 0, y: 0), name: "a")
        let spec = try JSONDecoder().decode(PiecewiseSpec.self, from: Data(mixed.utf8))
        s.add(.piecewise(spec), name: "f")
        s.rename(id, to: "b")
        guard case .piecewise(let renamed) = s.objects[1].definition else { Issue.record(); return }
        #expect(renamed.periodLo == "-b" && renamed.periodHi == "b")
        #expect(renamed.rangeLo == "-3*b" && renamed.rangeHi == "3*b")
        let script = ConstructionScript.export(s.objects)
        #expect(script.contains("period=[-b,b), range=[-3*b,3*b]"))
        #expect(try ConstructionScript.parse(script)[1].definition == s.objects[1].definition)
    }

    @Test func previewLatexAndTypstConversion() {
        let plain = PiecewiseSpec(pieces: PiecewiseSpec.defaultPieces)
        let latex1 = plain.previewLatex()
        #expect(latex1.contains(#"\begin{cases}"#))
        #expect(latex1.contains("x<0"))
        #expect(latex1.contains(#"x\ge 0"#))

        let bounded = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "x^2", lo: "0", hi: "2", loClosed: true, hiClosed: false)],
            period: "2"
        )
        let latex2 = bounded.previewLatex()
        #expect(latex2.contains(#"0\le x<2"#))
        #expect(latex2.contains("周期为") && latex2.contains("[0, 2)") && latex2.contains("为一个周期"))
        #expect(latex2.contains(#"\begin{gathered}"#))

        let typst1 = LatexToTypst.convert(latex1)
        #expect(typst1.typst.contains("cases("))
        #expect(typst1.unknown.isEmpty)
        let typst2 = LatexToTypst.convert(latex2)
        #expect(typst2.typst.contains("cases("))
        #expect(typst2.unknown.isEmpty)
    }
}
