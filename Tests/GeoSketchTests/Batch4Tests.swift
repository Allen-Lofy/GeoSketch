import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor private func board() -> NSPasteboard { NSPasteboard(name: .init("geosketch.test.\(UUID().uuidString)")) }

private func png(_ w: Int, _ h: Int) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

@MainActor
@Suite(.serialized) struct CopyPaste {
    let script = "A = (-2, 0)\nB = (2, 0)\ns = segment(A, B)\nC = (0, 3)\nT = text(1, 1) [label=\"{{len(A,B)}}\"]"

    @Test func selectionGoesToBothFormats() throws {
        let e = try makeEditor(script), pb = board()
        e.selection = [e.id("s")]
        #expect(Clipboard.copy(e, to: pb))
        let f = try #require(Clipboard.Fragment(text: pb.string(forType: Clipboard.objectsType)!))
        #expect(f.objects.map(\.name) == ["A", "B", "s"])            // 带上依赖的点，不带无关的
        let data = try #require(pb.data(forType: .png))
        #expect(Clipboard.Fragment(png: data)!.objects.map(\.name) == ["A", "B", "s"])
        // 图里只有线段：比整张图矮得多；底是透明的
        let only = NSBitmapImageRep(data: data)!, all = NSBitmapImageRep(data: Exporter.pngData(e)!)!
        #expect(only.pixelsHigh < all.pixelsHigh / 2)
        #expect(only.colorAt(x: 1, y: 1)!.alphaComponent == 0)
        // 分辨率写对了：6 倍像素，大小等于画布上的点数
        #expect(abs(only.size.width * 6 - Double(only.pixelsWide)) < 2)
    }

    @Test func pngResolutionLimits() {
        #expect(Clipboard.pngScale(for: CGSize(width: 600, height: 400), requested: 2) == 2)
        let scale = Clipboard.pngScale(for: CGSize(width: 3000, height: 2000), requested: 6)
        #expect(abs(6_000_000 * scale * scale - 30_000_000) < 1)
        #expect(Clipboard.pngScale(for: CGSize(width: 5000, height: 20), requested: 6) * 5000 <= 16_384)
    }

    @Test func nothingSelectedCopiesAll() throws {
        let e = try makeEditor(script), pb = board()
        #expect(Clipboard.copy(e, to: pb))
        #expect(Clipboard.Fragment(text: pb.string(forType: Clipboard.objectsType)!)!.objects.count == 5)
        let png = try #require(pb.data(forType: .png))
        let all = try #require(NSBitmapImageRep(data: png))
        #expect(abs(all.size.width * 6 - Double(all.pixelsWide)) < 2)
        #expect(!Clipboard.copy(try makeEditor(""), to: board()))
    }

    @Test func pasteInSameSketchOffsetsAndRenames() throws {
        let e = try makeEditor(script), pb = board()
        e.selection = Set([e.id("s"), e.id("T")])
        Clipboard.copy(e, to: pb)
        #expect(Clipboard.paste(e, from: pb))
        #expect(e.sketch.objects.count == 9 && e.sketch.isWellFormed)
        let seg = e.sketch.objects.last { $0.kind == .line }!
        let l = e.geometry[seg.id]!.asLine!
        #expect(l.p.distance(to: Vec2(-1.6, -0.4)) < 1e-9)            // 错开 20 点
        Clipboard.paste(e, from: pb)
        let l2 = e.geometry[e.sketch.objects.last { $0.kind == .line }!.id]!.asLine!
        #expect(l2.p.distance(to: Vec2(-1.2, -0.8)) < 1e-9)           // 再贴再错开
        #expect(Set(e.sketch.objects.map(\.name)).count == e.sketch.objects.count)
        #expect(e.selection.contains(e.sketch.objects.last { $0.kind == .line }!.id))
    }

    @Test func pasteIntoAnotherSketchAndUndo() throws {
        let e = try makeEditor(script), pb = board()
        e.selection = [e.id("s")]
        Clipboard.copy(e, to: pb)
        let t = try makeEditor("")
        let u = UndoManager(); u.groupsByEvent = false
        t.undoManager = u
        u.beginUndoGrouping(); Clipboard.paste(t, from: pb); u.endUndoGrouping()
        #expect(t.sketch.objects.map(\.name) == ["A", "B", "s"] && t.geometry[t.id("s")]!.asLine!.p == Vec2(-2, 0))
        u.undo()
        #expect(t.sketch.objects.isEmpty)
        t.undoManager = nil
        // 原来的位置不在画面里：放到中央
        t.document.sketch.view.center = Vec2(300, 300)
        Clipboard.paste(t, from: pb)
        #expect(t.geometry[t.id("s")]!.asLine!.p.distance(to: Vec2(298, 300)) < 0.5)
    }

    @Test func pasteAtPoint() throws {
        let e = try makeEditor(script), pb = board()
        e.selection = [e.id("s")]
        Clipboard.copy(e, to: pb)
        Clipboard.paste(e, from: pb, at: Vec2(5, 4))
        let l = e.geometry[e.sketch.objects.last { $0.kind == .line }!.id]!.asLine!
        #expect(((l.p + l.q) / 2).distance(to: Vec2(5, 4)) < 0.2)
    }

    @Test func cutRemoves() throws {
        let e = try makeEditor(script), pb = board()
        e.selection = [e.id("C")]
        Clipboard.cut(e, to: pb)
        #expect(!e.sketch.objects.contains { $0.name == "C" })
        Clipboard.paste(e, from: pb)
        #expect(e.sketch.objects.contains { $0.name == "C" })
    }

    @Test func polygonBringsItsEdges() throws {
        let e = try makeEditor(""), pb = board()
        e.tool = .polygon
        e.click(0.3, 0.4); e.click(3.2, 0.3); e.click(1.1, 2.7); e.click(0.3, 0.4)
        e.tool = .select
        e.selection = [e.sketch.objects.first { $0.kind == .polygon }!.id]
        Clipboard.copy(e, to: pb)
        #expect(Clipboard.Fragment(text: pb.string(forType: Clipboard.objectsType)!)!.objects.filter { $0.kind == .line }.count == 3)
    }

    @Test func badClipboardIsHarmless() throws {
        let e = try makeEditor(script)
        for bad in ["", "{}", "{\"objects\":[]}", "不是 JSON"] {
            let pb = board()
            pb.clearContents(); pb.setString(bad, forType: Clipboard.objectsType)
            Clipboard.paste(e, from: pb)
        }
        let pb = board()
        pb.clearContents(); pb.setData(Data("假图".utf8), forType: .png)
        #expect(!Clipboard.paste(e, from: pb))
        #expect(e.sketch.objects.count == 5)
    }

    /// 引用残缺的数据不能进画板
    @Test func brokenReferencesAreRejected() throws {
        let e = try makeEditor(script)
        let f = Clipboard.Fragment(objects: [e.sketch[e.id("s")]!])
        #expect(Clipboard.Fragment(text: f.text!) == nil)
    }

    @Test func exportedPNGComesBackEditable() throws {
        let e = try makeEditor(script)
        let data = PNGMetadata.embed(Clipboard.Fragment(objects: e.sketch.objects).text!, keyword: Clipboard.keyword, in: Exporter.pngData(e)!)
        #expect(NSBitmapImageRep(data: data) != nil)                   // 仍是正常的图片
        let t = try makeEditor("")
        #expect(Clipboard.importImage(data, into: t))
        #expect(t.sketch.objects.map(\.name) == ["A", "B", "s", "C", "T"] && !t.sketch.objects.contains { $0.kind == .image })
    }

    @Test func docx() throws {
        let e = try makeEditor(script)
        let good = PNGMetadata.embed(Clipboard.Fragment(objects: e.sketch.objects).text!, keyword: Clipboard.keyword, in: Exporter.pngData(e)!)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("word/media"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try good.write(to: dir.appendingPathComponent("word/media/image1.png"))
        try png(4, 4).write(to: dir.appendingPathComponent("word/media/image2.png"))
        try Data(String(repeating: "<w/>", count: 2000).utf8).write(to: dir.appendingPathComponent("word/document.xml"))
        for level in ["-0", "-9"] {                                    // 不压缩和压缩
            let z = dir.appendingPathComponent("t\(level).docx")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            p.currentDirectoryURL = dir
            p.arguments = ["-q", "-r", level, z.path, "word"]
            try p.run(); p.waitUntilExit()
            #expect(try Docx.images(Data(contentsOf: z)).count == 2)
            let t = try makeEditor("")
            #expect(Clipboard.importFile(z, into: t) && t.sketch.objects.count == 6 && t.sketch.objects.filter { $0.kind == .image }.count == 1)   // 普通图片也放进来
            let d = try Data(contentsOf: z)
            // Office 复制图片时的剪贴板数据：同样结构；旁边的 PNG 是重新压缩过的，不能先用它
            let pb = board()
            pb.clearContents()
            pb.setData(png(4, 4), forType: .png)
            pb.setData(d, forType: Clipboard.officeType)
            let o = try makeEditor("")
            #expect(Clipboard.paste(o, from: pb) && o.sketch.objects.count == 5 && !o.sketch.objects.contains { $0.kind == .image })
            pb.clearContents()
            pb.setData(Data("坏的".utf8), forType: Clipboard.officeType)
            pb.setData(png(4, 4), forType: .png)
            #expect(Clipboard.paste(o, from: pb) && o.sketch.objects.last!.kind == .image)     // 里面没有就当普通图片
            for n in stride(from: 0, to: d.count, by: max(1, d.count / 97)) { _ = try? Docx.images(d.prefix(n)) }   // 截断的文件不崩溃
            var junk = d
            for i in stride(from: 0, to: d.count, by: max(1, d.count / 211)) { junk[i] ^= 0x5A; _ = try? Docx.images(junk) }
        }
    }
}

@MainActor
@Suite struct Images {
    func withImage() throws -> (EditorModel, UUID) {
        let e = try makeEditor("A = (4, 3)")
        #expect(Clipboard.importImage(png(100, 50), into: e))
        return (e, e.selection.first!)
    }
    func spec(_ e: EditorModel, _ id: UUID) -> ImageSpec { if case .image(let s) = e.sketch[id]!.definition { return s }; fatalError() }

    @Test func insertAndSize() throws {
        let (e, id) = try withImage()
        #expect(e.sketch[id]!.name == "img1" && spec(e, id).center == e.sketch.view.center)
        #expect(abs(spec(e, id).width - 2) < 1e-9 && abs(spec(e, id).height - 1) < 1e-9)   // 100×50 点，每单位 50 点
        Clipboard.importImage(png(3000, 600), into: e)                  // 太大：缩到画面六成，像素也压小
        let big = spec(e, e.selection.first!)
        #expect(abs(big.width * 50 - 600) < 1 && NSBitmapImageRep(data: big.data)!.pixelsWide == 2400)
        #expect(!Clipboard.importImage(Data("x".utf8), into: e))
    }

    @Test func roundTripsThroughDocument() throws {
        let (e, id) = try withImage()
        let s = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(e.sketch))
        #expect(s == e.sketch && s.contains(id))
    }

    @Test func moveScaleAndUndo() throws {
        let (e, id) = try withImage()
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        e.settings.value.snapAlign = false
        e.mouseDown(at: e.point(0.2, 0.1), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: e.point(1.2, 1.1))
        u.beginUndoGrouping(); e.mouseUp(at: e.point(1.2, 1.1)); u.endUndoGrouping()
        #expect(spec(e, id).center.distance(to: Vec2(1, 1)) < 1e-9)
        #expect(e.imageCorners().count == 4)
        e.mouseDown(at: e.point(2, 1.5), clickCount: 1, shift: false, panning: false)   // 右上角往外拖
        e.mouseDragged(to: e.point(4, 1.6))
        u.beginUndoGrouping(); e.mouseUp(at: e.point(4, 1.6)); u.endUndoGrouping()
        #expect(abs(spec(e, id).width - 4) < 1e-9 && abs(spec(e, id).height - 2) < 1e-9)   // 等比
        #expect(spec(e, id).lo.distance(to: Vec2(0, 0.5)) < 1e-9)                           // 左下角不动
        u.undo(); u.undo()
        #expect(spec(e, id).center == .zero && spec(e, id).width == 2)
        e.undoManager = nil
        e.setImageWidth(id, "3")
        #expect(spec(e, id).height == 1.5)
        e.setImageWidth(id, "-1")
        #expect(spec(e, id).width == 3)
    }

    @Test func lockedImageIsBackground() throws {
        let (e, id) = try withImage()
        e.edit([id], action: "锁定") { $0.locked = true }
        #expect(e.hitTest(e.point(0, 0)) == nil && e.hitTest(e.point(0, 0), includeLockedImages: true) == id)
        e.selection = []
        e.marqueeSelect(-0.5, -0.3, 0.5, 0.3)                           // 在图片上也能拖选框
        #expect(spec(e, id).center == .zero)
        let m = e.contextMenu(at: e.point(0, 0))
        #expect(e.selection == [id] && m.contains { $0.title.hasPrefix("解锁") })
        #expect(e.imageCorners().isEmpty)
    }

    @Test func pointsOnTopWinAndMarqueeDeleteWorks() throws {
        let (e, id) = try withImage()
        e.tool = .point
        e.click(0.3, 0.2)
        e.tool = .select
        e.click(0.3, 0.2)
        #expect(e.selectedObjects.first?.kind == .point)                // 图片上的点优先
        e.selection = []
        e.marqueeSelect(-3, -3, 3, 2)
        #expect(e.selection.contains(id))
        e.deleteSelection()
        #expect(e.sketch.objects.map(\.name) == ["A"])
    }

    @Test func exportsAndScript() throws {
        let (e, _) = try withImage()
        let red = NSBitmapImageRep(data: Exporter.pngData(e)!)!
        var found = false
        for x in stride(from: 0, to: red.pixelsWide, by: 20) { for y in stride(from: 0, to: red.pixelsHigh, by: 20) {
            if let c = red.colorAt(x: x, y: y), c.redComponent > 0.9, c.greenComponent < 0.1, c.alphaComponent > 0.9 { found = true }
        } }
        #expect(found)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        #expect(TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: TikZExporter.exportRect(r)!).export().code.contains("没有导出"))
        #expect(try ConstructionScript.parse(ConstructionScript.export(e.sketch.objects)).map(\.name) == ["A"])
        e.run(EditorCommand.selectAllPoints); e.run(EditorCommand.invertSelection)
        for c in [EditorCommand.toggleLabels, .resetLabels, .hideSelection, .showAllHidden, .toggleLock] { e.run(c) }   // 批量命令不出错
    }
}

@MainActor
@Suite struct ContextMenus {
    func titles(_ m: [MenuEntry]) -> [String] { m.map(\.title) }
    func find(_ m: [MenuEntry], _ t: String) -> MenuEntry? { m.first { $0.title.hasPrefix(t) } }
    func sub(_ m: [MenuEntry], _ t: String) -> [MenuEntry] { if case .submenu(let s)? = find(m, t)?.kind { return s }; return [] }
    func fire(_ e: MenuEntry?) { if case .action(let f)? = e?.kind { f() } else { Issue.record("没有这一项") } }

    let script = "A = (-2, 0)\nB = (2, 0)\nC = (0, 3)\ns = segment(A, B)\nM = midpoint(A, B)\nk = circle(C, A)"

    @Test func selectsWhatWasClicked() throws {
        let e = try makeEditor(script)
        _ = e.contextMenu(at: e.point(2, 0))
        #expect(e.names(e.selection) == ["B"])
        e.selection = [e.id("A"), e.id("B")]
        _ = e.contextMenu(at: e.point(2, 0))                           // 点在已选的上面：保持多选
        #expect(e.selection.count == 2)
        let kept = e.contextMenu(at: e.point(-8, -6))                  // 点在空白处：选择还在，仍是所选对象的菜单
        #expect(e.selection.count == 2 && find(kept, "删除") != nil && find(kept, "颜色") != nil)
        fire(find(kept, "取消选择"))
        let m = e.contextMenu(at: e.point(-8, -6))
        #expect(e.selection.isEmpty && find(m, "全选") != nil && find(m, "插入图片") != nil && find(m, "删除") == nil)
    }

    @Test func stylesApplyToSelection() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("s"), e.id("k")]
        let m = e.contextMenu(at: e.point(1, 0))
        fire(find(sub(m, "粗细"), "3")); fire(find(sub(m, "线型"), "虚线")); fire(find(sub(m, "颜色"), "红"))
        for n in ["s", "k"] {
            let st = e.sketch[e.id(n)]!.style
            #expect(st.lineWidth == 3 && st.dash == .dashed && st.color == .red)
        }
        let again = e.contextMenu(at: e.point(1, 0))
        #expect(sub(again, "粗细").first { $0.checked }?.title == "3")
        #expect(find(again, "点大小") == nil && find(again, "填充") != nil)
        e.selection = [e.id("A")]
        let p = e.contextMenu(at: e.point(-2, 0))
        #expect(find(p, "粗细") == nil)
        fire(find(sub(p, "点大小"), "6"))
        #expect(e.sketch[e.id("A")]!.style.pointSize == 6)
    }

    @Test func labelsHideLockDelete() throws {
        let e = try makeEditor(script)
        fire(find(e.contextMenu(at: e.point(2, 0)), "取消标签"))
        #expect(!e.sketch[e.id("B")]!.label.visible)
        fire(find(e.contextMenu(at: e.point(2, 0)), "显示标签"))
        #expect(e.sketch[e.id("B")]!.label.visible)
        fire(find(e.contextMenu(at: e.point(2, 0)), "锁定位置"))
        #expect(e.sketch[e.id("B")]!.locked && find(e.contextMenu(at: e.point(2, 0)), "解锁") != nil)
        fire(find(e.contextMenu(at: e.point(0, 3)), "隐藏"))
        #expect(e.sketch[e.id("C")]!.hidden)
        #expect(find(e.contextMenu(at: e.point(-8, -6)), "取消全部隐藏") != nil)
        fire(find(e.contextMenu(at: e.point(2, 0)), "删除"))
        #expect(!e.sketch.objects.contains { ["B", "s", "M"].contains($0.name) })
        fire(find(e.contextMenu(at: e.point(-2, 0)), "编辑标注"))
        #expect(e.editRequest != nil)
    }

    @Test func relativesList() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("A")]
        let m = e.contextMenu(at: e.point(-2, 0))
        #expect(find(m, "父对象") == nil)
        let kids = sub(m, "子对象")
        #expect(kids.count == 2 + 3 && kids[0].title.contains("全部选中（3 个）"))
        fire(find(kids, "M"))
        #expect(e.names(e.selection) == ["M"])
        #expect(e.relatives(parents: true).map(\.name) == ["A", "B"])
    }

    @Test func buildsRealMenu() throws {
        _ = NSApplication.shared
        let e = try makeEditor(script)
        e.selection = [e.id("s")]
        let menu = NSMenu(entries: e.contextMenu(at: e.point(1, 0)))
        let color = menu.items.first { $0.title == "颜色" }!.submenu!
        #expect(color.items.allSatisfy { $0.image != nil })
        let red = color.items.first { $0.title == "红" }!
        _ = red.target?.perform(red.action!)                           // 真的点菜单项
        #expect(e.sketch[e.id("s")]!.style.color == .red)
    }

    @Test func deletionSetting() throws {
        for keep in [false, true] {
            let e = try makeEditor(script)
            e.settings.value.deleteKeepsChildren = keep
            e.selection = [e.id("B")]
            e.deleteSelection()
            #expect(e.sketch.objects.contains { $0.name == "s" } == keep)
            #expect(e.sketch.objects.contains { $0.name == "M" } == keep && e.sketch.isWellFormed)
            e.selection = Set(e.sketch.objects.filter { !$0.hidden }.map(\.id))
            e.deleteSelection()
            #expect(e.sketch.objects.filter { !$0.hidden }.isEmpty)
        }
    }

    @Test func canvasActionsAreValidated() throws {
        _ = NSApplication.shared
        let e = try makeEditor("")
        let c = CanvasNSView(editor: e)
        func ok(_ s: Selector) -> Bool { c.validateMenuItem(NSMenuItem(title: "", action: s, keyEquivalent: "")) }
        #expect(!ok(#selector(CanvasNSView.copy(_:))) && !ok(#selector(CanvasNSView.cut(_:))))
        let f = try makeEditor(script)
        f.selection = [f.id("A")]
        let d = CanvasNSView(editor: f)
        #expect(d.validateMenuItem(NSMenuItem(title: "", action: #selector(CanvasNSView.cut(_:)), keyEquivalent: "")))
        #expect(d.responds(to: #selector(CanvasNSView.paste(_:))))
    }
}
