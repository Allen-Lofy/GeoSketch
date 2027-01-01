import AppKit
import SwiftUI
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct PictureEditing {
    private func fixture(gray: Double = 1, grid: Bool = false, angle: Double = 0, width: Int = 600) throws -> EditorModel {
        let e = try makeEditor("")
        let ctx = try #require(CGContext(data: nil, width: width, height: width / 2, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.scaleBy(x: Double(width) / 600, y: Double(width) / 600)
        ctx.setFillColor(RGBA(gray, gray, gray).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 300))
        if grid {
            ctx.setFillColor(RGBA.gray.cgColor)
            for i in stride(from: 0, to: 600, by: 40) {
                ctx.fill(CGRect(x: i, y: 0, width: 1, height: 300))
                ctx.fill(CGRect(x: 0, y: i, width: 600, height: 1))
            }
        }
        ctx.setFillColor(RGBA.black.cgColor)
        ctx.fill(CGRect(x: 190, y: 162, width: 42, height: 36))
        ctx.fill(CGRect(x: 60, y: 90, width: 480, height: 3))
        ctx.setFillColor(RGBA.blue.cgColor)
        ctx.fillEllipse(in: CGRect(x: 410, y: 200, width: 20, height: 20))
        let img = try #require(ctx.makeImage())
        let data = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
        let s = ImageSpec(center: .zero, width: 10, height: 5, data: data, angle: angle)
        let id = e.document.sketch.add(.image(s))
        e.selection = [id]
        return e
    }

    @Test func hugePhotoStaysVisible() throws {
        // 5000 万像素：擦一笔以后图还在，补丁在原位
        let e = try fixture(width: 10_000)
        let (id, original) = try #require(e.picture)
        var spec = original
        spec.patches = [ImagePatch(.box(ImageBox(Vec2(0.3, 0.5), Vec2(0.4, 0.7))), color: .red)]
        e.document.sketch[id]?.definition = .image(spec)
        let img = try #require(ImageCache.composite(ImageGeom(spec)))
        #expect(img.width * img.height <= ImageCache.maxPixels + img.width + img.height)
        #expect(abs(Double(img.width) / Double(img.height) - 2) < 0.001)
        let c = try #require(ImageCache.sample(spec, around: ImageBox(Vec2(0.35, 0.6), Vec2(0.35, 0.6)), exact: true))
        #expect(c.r > 0.7 && c.g < 0.4)
    }

    private func drag(_ e: EditorModel, _ mode: PictureTool, _ a: Vec2, _ b: Vec2) throws {
        let (_, s) = try #require(e.picture)
        e.startPictureTool(mode)
        let end = e.viewport.toScreen(s.world(b))
        e.mouseDown(at: e.viewport.toScreen(s.world(a)), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: end)
        e.mouseUp(at: end)
    }

    private func pixel(_ s: ImageSpec, _ p: Vec2) throws -> RGBA {
        try #require(ImageCache.sample(s, around: ImageBox(p, p), exact: true))
    }

    @Test func replaceCancelRestoreAndUndo() throws {
        let e = try fixture(gray: 0.86)
        let (id, original) = try #require(e.picture)
        let u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        try drag(e, .replace, Vec2(0.3, 0.52), Vec2(0.4, 0.68))
        let req = try #require(e.editRequest)
        e.editRequest = nil
        #expect(e.picture?.1 == original)
        #expect(!u.canUndo)
        u.beginUndoGrouping()
        e.commitLabelEdit(req, text: "A", fontSize: 30)
        u.endUndoGrouping()
        let label = try #require(e.sketch.objects.first { $0.imageOwner == id })
        #expect(e.sketch.freeHandles(for: [id]) == [id, label.id])
        #expect(e.sketch.extract([id]).count == 2)
        let saved = try JSONEncoder().encode(e.sketch)
        let reopened = try JSONDecoder().decode(Sketch.self, from: saved)
        #expect(reopened[label.id]?.imageOwner == id)
        #expect(reopened[id]?.definition == e.sketch[id]?.definition)
        u.beginUndoGrouping()
        e.restorePicture()
        u.endUndoGrouping()
        #expect(e.sketch[label.id] == nil)
        #expect(e.picture?.1 == original)
        u.undo()
        #expect(e.sketch[label.id] != nil)
        u.undo()
        #expect(e.sketch[label.id] == nil)
        #expect(e.sketch[id]?.definition == .image(original))
    }

    @Test func rotatedBrushAndCrop() throws {
        let e = try fixture(angle: 30, width: 3000)
        let (id, original) = try #require(e.picture)
        let blue = Vec2(0.7, 0.7)
        #expect(try pixel(original, blue).b > 0.8)
        try drag(e, .pick, blue, blue)
        #expect((e.imagePaint?.r ?? 1) < 0.2)
        try drag(e, .erase, Vec2(0.28, 0.6), Vec2(0.45, 0.6))
        let (_, painted) = try #require(e.picture)
        #expect(try pixel(painted, Vec2(0.35, 0.6)).b > 0.8)
        try drag(e, .crop, Vec2(0.5, 1), Vec2(0.5, 0.85))
        try drag(e, .crop, Vec2(0, 0.5), Vec2(0.2, 0.5))
        let (_, cropped) = try #require(e.picture)
        #expect(abs(cropped.width - 8) < 1e-6)
        #expect(abs(cropped.height - 4.25) < 1e-6)
        #expect(cropped.world(blue).distance(to: original.world(blue)) < 1e-6)
        #expect(try pixel(cropped, Vec2(0.35, 0.6)).r < 0.2)
        #expect(cropped.data == original.data)
        let img = try #require(ImageCache.composite(ImageGeom(cropped)))
        #expect(img.width == 2400)
        #expect(img === ImageCache.composite(ImageGeom(cropped)))
        e.restorePicture()
        #expect(e.picture?.1.center.length ?? 1 < 1e-6)
        #expect(e.picture?.1.edited == false)
        e.startPictureTool(.erase)
        e.selection = []
        #expect(e.imageEdit == nil)
        #expect(e.sketch[id] != nil)
    }

    @Test func paperAndGrid() throws {
        for (name, gray, grid) in [("white", 1.0, false), ("gray", 0.82, false), ("grid", 0.95, true)] {
            let e = try fixture(gray: gray, grid: grid)
            let p = Vec2(0.35, 0.6)
            let (_, orig) = try #require(e.picture)
            #expect(try pixel(orig, p).r < 0.2)
            try drag(e, .replace, Vec2(0.3, 0.52), Vec2(0.4, 0.68))
            let r = try #require(e.editRequest)
            e.editRequest = nil
            e.commitLabelEdit(r, text: grid ? "" : "A", fontSize: 32)
            let (_, result) = try #require(e.picture)
            #expect(abs(try pixel(result, p).r - gray) < 0.015)
            #expect(e.sketch.objects.count == (grid ? 1 : 2))
            let png = try #require(Exporter.pngData(e, scale: 2, opaque: true))
            let svg = try #require(Exporter.svgData(e))
            #expect(String(decoding: svg, as: UTF8.self).contains("data:image/png"))
            let pdf = try #require(Exporter.pdfData(e))
            #expect(pdf.starts(with: Data("%PDF".utf8)))
            if let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SHOTS"] {
                for (ext, data) in [("png", png), ("svg", svg), ("pdf", pdf), ("geosketch", try JSONEncoder().encode(e.sketch))] {
                    try data.write(to: URL(fileURLWithPath: dir + "/\(name).\(ext)"))
                }
            }
        }
    }

    @Test func movingPictureAndLabel() throws {
        let e = try fixture()
        try drag(e, .replace, Vec2(0.3, 0.52), Vec2(0.4, 0.68))
        let r = try #require(e.editRequest)
        e.editRequest = nil
        e.commitLabelEdit(r, text: "A", fontSize: 32)
        e.finishPictureTool()
        let (id, original) = try #require(e.picture)
        let t = try #require(e.sketch.objects.first { $0.imageOwner == id })
        guard case .text(let x, let y) = t.definition else { Issue.record("换字没有产生标注"); return }
        let p = e.viewport.toScreen(.zero)
        let dest = CGPoint(x: p.x + 80, y: p.y + 40)
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: dest)
        e.mouseUp(at: dest)
        guard case .text(let u, let v)? = e.sketch[t.id]?.definition else { Issue.record("标注丢失"); return }
        let (_, moved) = try #require(e.picture)
        let delta = moved.center - original.center
        #expect(delta.length > 0)
        #expect(delta.distance(to: Vec2(u - x, v - y)) < 1e-6)
        e.setImageAngle(id, "30")
        e.setImageWidth(id, "7")
        let (_, rotated) = try #require(e.picture)
        guard case .text(let a, let b)? = e.sketch[t.id]?.definition else { Issue.record("标注丢失"); return }
        #expect(rotated.local(Vec2(a, b)).distance(to: original.local(Vec2(x, y))) < 1e-6)
        var copy = Sketch()
        let remap = copy.insertMapped(e.sketch.extract([id])).map
        let newLabel = try #require(remap[t.id])
        #expect(copy[newLabel]?.imageOwner == remap[id])
        e.deleteSelection()
        #expect(e.sketch.objects.isEmpty)
    }

    @Test func wordSelection() throws {
        let e = try fixture()
        let (_, s) = try #require(e.picture)
        let b = ImageBox(Vec2(0.3, 0.52), Vec2(0.4, 0.68))
        e.imageEdit = .words
        e.wordBoxes = [b]
        let point = e.viewport.toScreen(s.world(b.middle))
        e.mouseDown(at: point, clickCount: 1, shift: false, panning: false)
        e.mouseUp(at: point)
        let req = try #require(e.editRequest)
        #expect(req.replacement?.box == b)
        e.commitLabelEdit(req, text: "", fontSize: 32)
        #expect(e.wordBoxes.isEmpty)
        #expect(e.picture?.1.patches?.count == 1)
    }

    @Test func localRecognition() async throws {
        // 实机验收时才用系统的识别模型，持续集成不依赖系统语言包。
        guard ProcessInfo.processInfo.environment["GEOSKETCH_OCR_TEST"] == "1" else { return }
        let e = try makeEditor("")
        let ctx = FigureBatch.context(800, 300)
        ctx.setFillColor(RGBA.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 300))
        FigureBatch.text("Geometry", at: CGPoint(x: 170, y: 160), size: 80, color: RGBA.black.cgColor, in: ctx)
        let image = try #require(ctx.makeImage())
        let data = try #require(FigureBatch.encode(image))
        let id = e.document.sketch.add(.image(ImageSpec(center: .zero, width: 8, height: 3, data: data)))
        e.selection = [id]
        e.startPictureTool(.words)
        for _ in 0..<100 where e.wordBoxes.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        let b = try #require(e.wordBoxes.first)
        #expect(b.middle.y > 0.5 && b.valid)
        e.finishPictureTool()
        #expect(e.wordBoxes.isEmpty)
    }

    @Test func draftCancelSaveAndBoardInk() throws {
        let e = try fixture(gray: 0.92, angle: 30)
        let (id, original) = try #require(e.picture)
        let u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        let area = CGSize(width: 800, height: 500)
        e.openPictureEditor()
        let discarded = try #require(e.pictureSession)
        discarded.resize(area)
        try drag(discarded.editor, .pen, Vec2(0.2, 0.7), Vec2(0.6, 0.7))
        e.closePictureEditor(save: false)
        #expect(e.picture?.1 == original && e.pictureSession == nil)
        #expect(!u.canUndo)

        e.openPictureEditor()
        let session = try #require(e.pictureSession)
        session.resize(area)
        let d = session.editor
        session.undo.groupsByEvent = false
        session.undo.beginUndoGrouping()
        try drag(d, .pen, Vec2(0.2, 0.7), Vec2(0.6, 0.7))
        session.undo.endUndoGrouping()
        session.undo.beginUndoGrouping()
        try drag(d, .marker, Vec2(0.2, 0.4), Vec2(0.6, 0.4))
        session.undo.endUndoGrouping()
        session.changeHistory(redo: false)
        #expect(d.picture?.1.patches?.count == 1)
        session.changeHistory(redo: true)
        let (_, edited) = try #require(d.picture)
        #expect(edited.patches?.count == 2)
        #expect(try pixel(edited, Vec2(0.4, 0.7)).g < 0.3)
        let yellow = try pixel(edited, Vec2(0.4, 0.4))
        #expect(yellow.r > 0.9 && yellow.b > 0.4 && yellow.b < 0.8)
        session.undo.beginUndoGrouping()
        try drag(d, .replace, Vec2(0.3, 0.52), Vec2(0.4, 0.68))
        let req = try #require(d.editRequest)
        d.editRequest = nil
        d.commitLabelEdit(req, text: "X", fontSize: 22)
        session.undo.endUndoGrouping()
        #expect(e.picture?.1 == original && !u.canUndo)
        u.beginUndoGrouping()
        e.closePictureEditor(save: true)
        u.endUndoGrouping()
        #expect(e.sketch.objects.last?.imageOwner == id)
        u.undo()
        #expect(e.picture?.1 == original && e.sketch.objects.count == 1 && !u.canUndo)
        u.redo()
        #expect(e.sketch.objects.last?.imageOwner == id)
        e.undoManager = nil
        e.setImageAngle(id, "-65")
        e.setImageWidth(id, "8")
        let saved = try JSONEncoder().encode(e.sketch)
        let reopened = try JSONDecoder().decode(Sketch.self, from: saved)
        guard case .image(let s)? = reopened[id]?.definition else { Issue.record("图片丢失"); return }
        #expect(s.patches?.count == 3 && s.data == original.data)
        #expect(try pixel(s, Vec2(0.4, 0.7)).g < 0.3)
        e.openPictureEditor()
        e.pictureSession?.restore()
        #expect(e.pictureSession?.editor.sketch.objects.count == 1)
        e.closePictureEditor(save: false)
        #expect(e.sketch[id]?.definition == .image(s))
        e.tool = .ink
        e.settings.value.inkMode = .pen
        let start = e.point(0, 0), end = e.point(1, 0)
        e.mouseDown(at: start, clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: end)
        e.mouseUp(at: end)
        #expect(e.sketch.objects.last?.kind == .ink)
        #expect(e.eraseInk(from: start, to: end) == 1)
        #expect(e.sketch[id]?.definition == .image(s))
    }

    @Test func editorPanel() async throws {
        guard let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SHOTS"] else { return }
        let e = try fixture(angle: 30)
        e.openPictureEditor()
        let session = try #require(e.pictureSession)
        let view = PictureEditorSheet(owner: e, session: session).frame(width: 940, height: 640)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 940, height: 640),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        try drag(session.editor, .pen, Vec2(0.27, 0.5), Vec2(0.45, 0.5))
        try drag(session.editor, .marker, Vec2(0.56, 0.7), Vec2(0.83, 0.7))
        try await Task.sleep(for: .milliseconds(200))
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/mac-panel.png"))
    }
}
