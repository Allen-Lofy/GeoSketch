import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct SmartDrawing {
    func at(_ e: EditorModel, _ x: Double, _ y: Double, _ m: NSEvent.ModifierFlags) {
        e.modifiers = m
        e.mouseMoved(to: e.point(x, y))
        e.click(x, y)
    }

    @Test func parallelogramWithControl() throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\nD = (1, 3)\na = segment(A, B)\nb = segment(A, D)")
        e.tool = .segment
        e.click(4, 0)
        e.modifiers = .control
        e.mouseMoved(to: e.point(5.1, 2.9))
        #expect(e.smart?.hint == "与 AD 平行且相等" && e.status.smartHint!.contains("平行且相等"))
        at(e, 5.1, 2.9, .control)
        let seg = e.sketch.objects.last { $0.kind == .line }!
        #expect(e.geometry[seg.id]!.asLine!.q == Vec2(5, 3) && e.pending.isEmpty)
        e.modifiers = []
        e.tool = .select
        e.mouseDown(at: e.point(1, 3), clickCount: 1, shift: false, panning: false)   // 拖 D：第四个顶点跟着走
        e.mouseDragged(to: e.point(-2, 4)); e.mouseUp(at: e.point(-2, 4))
        #expect(e.geometry[seg.id]!.asLine!.q.distance(to: Vec2(2, 4)) < 0.1)
        #expect(!e.sketch.objects.contains { $0.definition == .freePoint(x: 5, y: 3) })
    }

    @Test func midpointWorksForAnyPointTool() throws {
        for tool in [Tool.point, .segment, .circle, .polygon] {
            let e = try makeEditor("A = (0, 0)\nB = (4, 0)\na = segment(A, B)")
            e.tool = tool
            at(e, 2.1, 0.1, .control)
            #expect(e.sketch.objects.contains { $0.definition == .midpoint(a: e.id("A"), b: e.id("B")) }, "\(tool)")
        }
    }

    @Test func axisAlignedWithCommand() throws {
        let e = try makeEditor("P = (1, 1)")
        e.tool = .segment
        e.click(1, 1)
        at(e, 6.3, 1.1, .command)
        let l = e.geometry[e.sketch.objects.last { $0.kind == .line && !$0.hidden }!.id]!.asLine!
        #expect(abs(l.q.y - 1) < 1e-12 && abs(l.q.x - 6.3) < 1e-9)
        e.modifiers = []
        e.run(EditorCommand.showAllHidden)                            // 自动生成的辅助线不会被翻出来
        #expect(e.sketch.objects.filter { !$0.hidden }.count == 3)
        #expect(e.selectedObjects.allSatisfy { !$0.hidden })
    }

    @Test func circleToolMakesTriangleCircles() throws {
        for (x, y, incircle) in [(3.0, 1.9, false), (2.0, 1.75, true)] {
            let e = try makeEditor("A = (0, 0)\nB = (6, 0)\nC = (1, 5)\npoly = polygon(A, B, C)")
            e.tool = .circle
            e.modifiers = .command
            e.mouseMoved(to: e.point(x, y))
            let r = try #require(e.smart)
            #expect(r.hint.contains(incircle ? "内心" : "外心"))
            at(e, r.point.x, r.point.y, .command)
            let (c, rad) = e.geometry[e.sketch.objects.last!.id]!.asCircle!
            let p = [Vec2(0, 0), Vec2(6, 0), Vec2(1, 5)]
            if incircle {
                for i in 0..<3 { #expect(abs(LineGeom(p: p[i], q: p[(i + 1) % 3], kind: .line).distance(to: c) - rad) < 1e-9) }
            } else {
                for q in p { #expect(abs(q.distance(to: c) - rad) < 1e-9) }
            }
            #expect(e.pending.isEmpty)
            e.document.sketch[e.id("C")]!.definition = .freePoint(x: 3, y: 6)     // 拖动后仍是外接 / 内切圆
            let (c2, r2) = e.geometry[e.sketch.objects.last!.id]!.asCircle!
            let d = incircle ? LineGeom(p: p[0], q: p[1], kind: .line).distance(to: c2) : p[0].distance(to: c2)
            #expect(abs(d - r2) < 1e-9)
        }
    }

    /// 缩小到 30% 画圆的竖直半径：放大后终点也在圆上（按键、只对齐位置、iPad 三种情况）
    @Test func verticalRadiusEndsOnCircle() throws {
        for mode in 0..<3 {
            let e = try makeEditor("A = (0, 0)\nB = (14, 0)\nc = circle(A, B)")
            e.document.sketch.view.scale = 15
            if mode == 1 { e.settings.value.smartRelations = false }
            EditorModel.alwaysSmart = mode == 2
            defer { EditorModel.alwaysSmart = false }
            e.tool = .segment
            e.click(0, 0)
            at(e, 0.1, 14.2, mode == 2 ? [] : .command)
            let p = try #require(e.sketch.objects.last { $0.kind == .point && !$0.hidden })
            let q = try #require(e.geometry[p.id]?.asPoint)
            #expect(q.distance(to: Vec2(0, 14)) < 1e-9, "情况 \(mode)")
            switch p.definition {
            case .intersection: #expect(mode == 0)
            case .pointOnCircle: #expect(mode != 0)
            default: Issue.record("情况 \(mode)：点没有落在圆上")
            }
        }
    }

    @Test func alignOnlySetting() throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\na = segment(A, B)\nP = (1, 1)")
        e.settings.value.smartRelations = false
        e.tool = .point
        at(e, 2.1, 0.1, .control)
        #expect(e.sketch.objects.last!.definition == .freePoint(x: 2, y: 0))
        e.tool = .segment
        e.click(1, 1)
        at(e, 6.3, 1.1, .command)
        #expect(!e.sketch.objects.contains(where: SmartSnap.isHelper))
        let t = try makeEditor("A = (0, 0)\nB = (6, 0)\nC = (1, 5)\npoly = polygon(A, B, C)")
        t.settings.value.smartRelations = false
        t.tool = .circle
        at(t, 2, 1.6, .command)
        if case .circleRadius = t.sketch.objects.last!.definition {} else { Issue.record("应是固定半径的圆") }
    }

    @Test func keysAreConfigurableAndOffSwitchWorks() throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\na = segment(A, B)")
        e.tool = .point
        e.settings.value.setSmartKey(\.relationKey, .option)          // ⌥ 原来是暂停吸附：两项互换
        #expect(e.settings.value.pauseKey == .control && e.settings.value.relationKey == .option)
        e.modifiers = .option
        e.mouseMoved(to: e.point(2.1, 0.1))
        #expect(e.smart != nil)
        e.modifiers = .control
        #expect(e.smart == nil)
        e.settings.value.smartSnap = false
        e.modifiers = .option
        #expect(e.smart == nil)
        #expect(AppSettings(merging: ["relationKey": "command"]).relationKey == .control)      // 有重复就回到默认
        #expect(AppSettings(merging: ["relationKey": "坏的"]).relationKey == .control)
    }

    @Test func optionPausesSnapping() throws {
        for (m, snapped) in [(NSEvent.ModifierFlags.option, false), (.command, true), ([], true)] {
            let e = try makeEditor("ax = axes()\nA = (2.3, 2.4)")
            e.modifiers = m
            e.mouseDown(at: e.point(2.3, 2.4), clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: e.point(3.08, 3.06)); e.mouseUp(at: e.point(3.08, 3.06))
            #expect((e.geometry[e.id("A")]!.asPoint!.distance(to: Vec2(3, 3)) < 1e-6) == snapped)
        }
    }

    @Test func existingPointWinsAndPreviewClears() throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\na = segment(A, B)\nM = midpoint(A, B)")
        e.tool = .segment
        e.modifiers = .control
        e.mouseMoved(to: e.point(2, 0))
        #expect(e.smart == nil)                                        // 已经有点了
        e.mouseMoved(to: e.point(0.1, 2))
        e.tool = .select
        #expect(e.smart == nil)
        e.mouseMoved(to: nil)
        #expect(e.smart == nil)
    }

    @Test func stepBackRemovesHelpersAndUndoIsOneStep() throws {
        let e = try makeEditor("P = (1, 1)")
        e.tool = .polygon
        e.click(1, 1)
        at(e, 6.3, 1.1, .command)
        #expect(e.pending.count == 2 && e.sketch.objects.count > 2)
        e.modifiers = []
        e.stepBack()
        #expect(e.sketch.objects.map(\.name) == ["P"] && e.pending.count == 1)
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        e.tool = .segment
        e.grouped { e.click(1, 1) }
        e.grouped { at(e, 6.3, 1.1, .command) }
        u.undo()
        #expect(e.sketch.objects.map(\.name) == ["P"])
    }

    @Test func withoutKeysNothingChanges() throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\na = segment(A, B)")
        e.tool = .point
        at(e, 2.1, 0.02, [])
        if case .pointOnLine = e.sketch.objects.last!.definition {} else { Issue.record("没按键应当是线上的点") }
    }

    /// 真的画一遍预览，不崩溃、有内容
    @Test func previewDraws() throws {
        let e = try makeEditor("A = (0, 0)\nB = (6, 0)\nC = (1, 5)\npoly = polygon(A, B, C)")
        e.tool = .circle
        e.modifiers = .command
        e.mouseMoved(to: e.point(2, 1.6))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let gc = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        e.drawOverlay(in: gc.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        var inked = 0
        for x in stride(from: 0, to: 1000, by: 3) { for y in stride(from: 0, to: 800, by: 3) where rep.colorAt(x: x, y: y)!.alphaComponent > 0.3 { inked += 1 } }
        #expect(inked > 100)
    }
}
