import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 二维画板里的三维图转成平面图形：画面不变、能改、能整体移动、一步撤销
@MainActor
@Suite struct SpaceFlatten {
    private let size = CGSize(width: 640, height: 560)

    private func figure(_ script: String, _ view: (inout SpaceView) -> Void = { _ in }, axes: Bool = false) throws -> (EditorModel, UUID) {
        let e = SpaceEditorModel(document: SketchDocument.fresh3D())
        e.viewSize = size
        #expect(e.paste(script), "\(script)")
        e.updateScene { view(&$0.view); $0.axes.showAxes = axes; $0.axes.showTicks = axes }
        return try put(try #require(SpaceFigure.spec(e)))
    }
    private func put(_ spec: ImageSpec) throws -> (EditorModel, UUID) {
        let flat = EditorModel(document: SketchDocument(sketch: Sketch()))
        flat.settings = SettingsStore(defaults: scratchDefaults())
        flat.viewSize = size
        var spec = spec
        let k = min(1, 9.5 / spec.width, 8 / spec.height)
        spec.width *= k; spec.height *= k
        flat.document.sketch.objects = [GeoObject(name: "图", definition: .image(spec))]
        return (flat, flat.sketch.objects[0].id)
    }

    private func pixels(_ e: EditorModel, labels: Bool = false) throws -> CGImage {
        let ctx = try #require(CGContext(data: nil, width: 1280, height: 1120, bitsPerComponent: 8, bytesPerRow: 1280 * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 1120))
        ctx.scaleBy(x: 2, y: 2)
        SketchRenderer(sketch: e.sketch, geometry: Solver.evaluate(e.sketch), viewport: e.viewport).draw(in: ctx)
        return try #require(ctx.makeImage())
    }
    /// 明显不同的像素占多少（万分之几）；差一两个像素的错位不算
    private func difference(_ a: CGImage, _ b: CGImage, over: Int = 40) throws -> Double {
        func gray(_ i: CGImage) throws -> [UInt8] {
            let ctx = try #require(CGContext(data: nil, width: 320, height: 280, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            ctx.interpolationQuality = .high
            ctx.draw(i, in: CGRect(x: 0, y: 0, width: 320, height: 280))
            return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: 320 * 280))
        }
        let x = try gray(a), y = try gray(b)
        return Double(zip(x, y).filter { abs(Int($0) - Int($1)) > over }.count) / Double(x.count) * 10000
    }

    static let scripts: [(String, String)] = [
        ("正方体截面", "A = point3(0,0,0)\nB = point3(2,0,0)\nC = point3(2,2,0)\nD = point3(0,2,0)\ng = polygon3(A,B,C,D) [width=0, fill=0]\nc = prismFrom(g, 2)\nA_1 = vertex3(c,4)\nB_1 = vertex3(c,5)\nC_1 = vertex3(c,6)\nD_1 = vertex3(c,7)\nM = midpoint3(C, C_1)\np = plane(A_1, B, M) [hidden]\ns = section3(c, p) [color=#d93a33, fill=0.2]"),
        ("二面角", "A = point3(0,0,0)\nB = point3(2,0,0)\nC = point3(2,2,0)\nD = point3(0,2,0)\nP = point3(\"x(A)\",\"y(A)\",2)\ng = polygon3(A,B,C,D) [fill=0, width=0]\nc = pyramidFrom(g, P)\np = plane(P,C,D) [hidden]\nq = plane(A,C,D) [hidden]\nk = angleMark3(p,q) [label=\"{{angle3(k)}}°\", autoLabel=true]"),
        ("圆柱圆锥", "O = point3(0,0,0)\nc = cylinder3(O, 1, 2)\nQ = point3(0,3,0)\nk = cone3(Q, 1, 2)"),
        ("球和圆台", "O = point3(0,0,1)\ns = sphere3(O, 1)\nQ = point3(0,3,0)\nf = frustum3(Q, 1.2, 0.6, 1.5)"),
        ("外接球", "O = point3(0,0,0) [hidden]\nc = cone3(O, 1, 2)\ns = circumsphere3(c)\nI = center3(s)"),
        ("圆柱截面", "O = point3(0,0,0)\nc = cylinder3(O, 1, 3)\nA = point3(1,0,1)\nB = point3(-1,0,2)\nC = point3(0,1,1.5)\np = plane(A,B,C) [hidden]\ns = section3(c, p) [color=#d93a33, fill=0.3]"),
        ("曲面和线", "f = surface3(\"x^2-y^2\", -1, 1, -1, 1)\nA = point3(0,0,0)\nB = point3(0,0,2)\nl = segment3(A,B)"),
    ]

    @Test func looksTheSame() throws {
        let out = ProcessInfo.processInfo.environment["FLAT_OUT"]
        var cases: [(String, EditorModel, UUID)] = []
        for (name, script) in Self.scripts {
            for (v, preset) in [("斜", SpaceView.Preset.oblique), ("轴", .isometric), ("正", .front), ("俯", .top)] {
                let (e, id) = try figure(script, { $0.apply(preset) }, axes: v == "轴")
                cases.append((name + v, e, id))
            }
            let (e, id) = try figure(script, { $0.yaw = 25; $0.pitch = 30; $0.projection = .perspective(distance: 9) })
            cases.append((name + "透", e, id))
        }
        for t in BuiltinTemplates.all where t.isSpace {
            let e = EditorModel(document: SketchDocument(sketch: Sketch()))
            e.viewSize = size
            SpaceFigure.put(t, into: e)
            guard case .image(let spec)? = e.sketch.objects.first?.definition else { continue }
            let (f, id) = try put(spec)
            cases.append((t.name, f, id))
        }
        for (name, e, id) in cases {
            let before = try pixels(e)
            let old = e.sketch
            #expect(e.flattenSpaceFigure(id), "\(name)")
            #expect(e.sketch.isWellFormed, "\(name)")
            let after = try pixels(e), d = try difference(before, after)
            let bad = e.sketch.objects.filter { e.geometry[$0.id] == .undefined }.map { "\($0.name) \($0.definition)" }
            #expect(bad.isEmpty, "\(name)：\(bad)")
            if let out {
                for (i, k) in [(before, "a"), (after, "b")] {
                    try NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name)-\(k).png"))
                }
                print("FLAT \(name) 差 \(Int(d)) \(Int(try difference(before, after, over: 4))) 对象 \(e.sketch.objects.filter { !$0.hidden }.count)+\(e.sketch.objects.filter(\.hidden).count)")
            }
            // 线加粗到 2 以后，边上的差别跟着多三分之一
            #expect(d < 54, "\(name) 差 \(d)")
            let pale = try difference(before, after, over: 4)     // 浅色的填充
            #expect(pale < 160, "\(name) 填充差 \(pale)")
            #expect(e.sketch != old)
        }
    }

    private func at(_ e: EditorModel, _ name: String) -> Vec2 { e.geometry[e.sketch.objects.first { $0.name == name }!.id]!.asPoint! }

    @Test func piecesStayConnected() throws {
        let (e, id) = try figure(Self.scripts[0].1)
        e.flattenSpaceFigure(id)
        #expect(e.sketch.objects.allSatisfy { if case .image = $0.definition { return false }; return true })
        // 拖 C₁：中点 M、截面跟着动；棱的另一端不动
        let c = e.sketch.objects.first { $0.name == "C_1" }!, m = at(e, "M"), d1 = at(e, "D_1"), p = at(e, "C_1")
        e.perform("拖") { $0[c.id]?.definition = .freePoint(x: p.x + 1, y: p.y + 0.6) }
        #expect((at(e, "M") - m - Vec2(0.5, 0.3)).length < 1e-9 && at(e, "D_1") == d1)
        let used = e.sketch.objects.filter { $0.parents.contains(c.id) }
        #expect(used.contains { $0.kind == .line } && used.filter { $0.kind == .polygon }.count == 3)
        let section = try #require(e.sketch.objects.first { $0.name == "s" })
        #expect(section.parents.contains(e.sketch.objects.first { $0.name == "M" }!.id))
    }

    @Test func movesAsAWholeAndUndoesInOneStep() throws {
        for (name, script) in Self.scripts {
            let (e, id) = try figure(script, axes: true)
            let start = e.sketch
            let undo = UndoManager()
            undo.groupsByEvent = false
            e.undoManager = undo
            undo.beginUndoGrouping(); e.flattenSpaceFigure(id); undo.endUndoGrouping()
            let before = e.geometry, flat = e.sketch
            // 转完就全选着：按住一条线拖，整张图一起走
            let grab = try #require(e.sketch.objects.first { !$0.hidden && $0.kind == .line })
            guard case .line(let l)? = before[grab.id] else { continue }
            let p = e.viewport.toScreen(Vec2.lerp(l.p, l.q, 0.37)), q = CGPoint(x: p.x + 50, y: p.y - 30)
            undo.beginUndoGrouping()
            e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseDragged(to: CGPoint(x: p.x + 20, y: p.y)); e.mouseDragged(to: q); e.mouseUp(at: q)
            undo.endUndoGrouping()
            let move = Vec2(50, -30) / e.viewport.scale
            for o in e.sketch.objects where !o.hidden && o.kind == .point {
                let off = e.geometry[o.id]!.asPoint! - before[o.id]!.asPoint! - move
                #expect(off.length < 0.03, "\(name) \(o.name) \(off)")
            }
            #expect(e.sketch != flat)
            undo.undo(); undo.undo()
            #expect(e.sketch == start, "\(name)")
        }
    }

    @Test func keepsLettersWhenNamesAreTaken() throws {
        let (e, id) = try figure("A = point3(0,0,0)\nB = point3(2,0,0)\nl = segment3(A,B)")
        e.document.sketch.add(.freePoint(x: 3, y: 3), name: "A")
        e.flattenSpaceFigure(id)
        let letters = e.sketch.objects.filter { $0.kind == .point && !$0.hidden }
        #expect(letters.count == 3 && letters.filter { $0.labelLatex == "A" }.count == 2 && Set(letters.map(\.name)).count == 3)
        // 右键菜单只在三维图上有
        #expect(!e.contextMenu(at: e.viewport.toScreen(Vec2(3, 3))).contains { $0.title.contains("平面图形") })
    }
}
