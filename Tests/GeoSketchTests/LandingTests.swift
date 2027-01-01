import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 点下去之前的预览和点下去之后落在同一处
@MainActor
@Suite struct LandingPreview {
    /// 画线段：先点 a，再点 p（屏幕）。返回预览的落点和真正的终点
    private func draw(_ e: EditorModel, from a: Vec2, to p: CGPoint, keys: NSEvent.ModifierFlags = []) throws -> (seen: Vec2, end: Vec2, definition: Definition) {
        e.tool = .segment
        e.click(a.x, a.y)
        e.modifiers = keys
        e.mouseMoved(to: p)
        let seen = try #require(e.smart?.point ?? e.aim(at: p)?.point)
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
        let s = try #require(e.sketch.objects.last { if case .lineThrough = $0.definition { return !$0.hidden }; return false })
        guard case .lineThrough(_, let b, _) = s.definition else { throw CancellationError() }
        return (seen, try #require(e.geometry[b]?.asPoint), e.sketch[b]!.definition)
    }

    /// 从圆心往圆上拉：各种缩放、角度、偏差，不按键和按 ⌘、⌃
    @Test func radiusLandsOnCircle() throws {
        for scale in [15.0, 40, 200] {
            for deg in [90.0, 88, 60, 37, 200] {
                for off in stride(from: -9.0, through: 9, by: 3) {
                    for keys in [NSEvent.ModifierFlags(), .command, .control] {
                        let e = try makeEditor("A = (0, 0)\nB = (5, 0)\nc = circle(A, B)\na = segment(A, B)")
                        e.document.sketch.view.scale = scale
                        let r = 5 + off / scale, t = deg * .pi / 180
                        let d = try draw(e, from: .zero, to: e.point(r * cos(t), r * sin(t)), keys: keys)
                        #expect(abs(d.end.length - 5) < 1e-9 && d.seen.distance(to: d.end) < 1e-9, "\(scale) \(deg)° \(off) \(keys.rawValue)")
                    }
                }
            }
        }
    }

    @Test func farOrPausedStaysFree() throws {
        for (off, keys) in [(20.0, NSEvent.ModifierFlags()), (4, .option)] {
            let e = try makeEditor("A = (0, 0)\nB = (5, 0)\nc = circle(A, B)")
            let r = 5 + off / 50
            let d = try draw(e, from: .zero, to: e.point(r * cos(1), r * sin(1)), keys: keys)
            #expect(d.definition.isFree && d.seen.distance(to: d.end) < 1e-9 && abs(d.end.length - r) < 1e-9)
        }
    }

    @Test func otherCurves() throws {
        let cases: [(String, Vec2)] = [
            ("B = (4, 0)\nC = (0, 4)\nl = line(B, C)", Vec2(2.05, 2.1)),
            ("F = (-3, 0)\nG = (3, 0)\nH = (0, 4)\nk = ellipse(F, G, H)", Vec2(3, 3.35)),
            ("f = function(\"x^2/4\")", Vec2(3, 2.35)),
            ("B = (4, 0)\nC = (0, 4)\nD = (4, 4)\nl = segment(B, C)\nm = segment(P, D)", Vec2(2.1, 2.08)),
            ("s = cube(3)", Vec2(1.6, 0.1)),
        ]
        for (script, w) in cases {
            guard let e = try? makeEditor("P = (0, 0)\n" + script) else { continue }
            let d = try draw(e, from: .zero, to: e.point(w.x, w.y))
            #expect(d.seen.distance(to: d.end) < 1e-9, "\(script)")
            if !script.hasPrefix("s =") { #expect(!d.definition.isFree, "\(script)") }
        }
    }

    /// 截图留着看
    @Test func picture() throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let e = try makeEditor("A = (0, 0)\nB = (5, 0)\nc = circle(A, B)\na = segment(A, B)")
        e.tool = .segment
        e.click(0, 0)
        e.mouseMoved(to: e.point(2.62, 4.4))
        let img = NSImage(size: NSSize(width: 1000, height: 800), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            let c = NSGraphicsContext.current!.cgContext
            SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, hover: e.hover).draw(in: c)
            e.drawOverlay(in: c)
            return true
        }
        try NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/aim.png"))
    }
}
