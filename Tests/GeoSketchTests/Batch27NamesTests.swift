import AppKit
import Foundation
import GeoKernel
import Testing
@testable import GeoSketch

@MainActor
@Suite(.serialized)
struct Batch27NamesTests {
    /// 造一个离屏窗口和文稿，不弹出来；返回清理闭包
    private func makeDoc(url: URL? = nil, displayName: String? = nil) -> (doc: NSDocument, wc: NSWindowController, window: NSWindow, clean: () -> Void) {
        let d = NSDocument()
        if let url { d.fileURL = url }
        if let displayName { d.displayName = displayName }
        let w = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let wc = NSWindowController(window: w)
        d.addWindowController(wc)
        wc.synchronizeWindowTitleWithDocumentName()
        NSDocumentController.shared.addDocument(d)
        let clean = {
            NSDocumentController.shared.removeDocument(d)
            d.removeWindowController(wc)
            w.close()
        }
        return (d, wc, w, clean)
    }

    @Test func freeNameCases() {
        #expect(BoardTabs.freeName([]) == "图纸 1")
        #expect(BoardTabs.freeName(["图纸 1", "图纸 2"]) == "图纸 3")
        #expect(BoardTabs.freeName(["图纸 1", "图纸 3"]) == "图纸 2")
        #expect(BoardTabs.freeName(["图纸 2", "图纸 3"]) == "图纸 1")
        #expect(BoardTabs.freeName(["图纸 1", "圆的切线", "未命名"]) == "图纸 2")
        #expect(BoardTabs.freeName(["图纸 1", "图纸 1", "图纸 2", "图纸 2"]) == "图纸 3")
        #expect(BoardTabs.freeName(["图纸 0", "图纸 -1", "图纸 a", "图纸 "]) == "图纸 1")
    }

    @Test func macAdoptAssignsAndReusesSmallestNumber() {
        let a = makeDoc()
        let b = makeDoc()
        defer { a.clean(); b.clean() }

        BoardTabs.adopt(a.window)
        #expect(a.doc.displayName == "图纸 1")
        #expect(a.window.title == "图纸 1")
        #expect(BoardTabs.canRename(a.window))

        BoardTabs.adopt(b.window)
        #expect(b.doc.displayName == "图纸 2")
        #expect(b.window.title == "图纸 2")

        // 关掉“图纸 1”后再开一张，复用 1 号
        a.clean()
        let c = makeDoc()
        defer { c.clean() }
        BoardTabs.adopt(c.window)
        #expect(c.doc.displayName == "图纸 1")
        #expect(c.window.title == "图纸 1")
    }

    @Test func macAdoptRespectsExistingNamesAndSavedFiles() {
        // 已打开的文件恰好叫“图纸 2”：不动它，且占住 2 号
        let saved = makeDoc(url: URL(fileURLWithPath: "/tmp/图纸 2.geosketch"))
        // .ggb 分离后的未存盘文稿：已经有名字，不覆盖
        let ggb = makeDoc(displayName: "正方体")
        let first = makeDoc()
        let second = makeDoc()
        defer { saved.clean(); ggb.clean(); first.clean(); second.clean() }

        BoardTabs.adopt(saved.window)
        #expect(saved.doc.fileURL?.lastPathComponent == "图纸 2.geosketch")
        #expect(!BoardTabs.canRename(saved.window))

        BoardTabs.adopt(ggb.window)
        #expect(ggb.doc.displayName == "正方体")
        #expect(ggb.window.title == "正方体")
        #expect(BoardTabs.canRename(ggb.window))

        BoardTabs.adopt(first.window)
        BoardTabs.adopt(second.window)
        #expect(first.doc.displayName == "图纸 1")
        #expect(second.doc.displayName == "图纸 3")
    }

    @Test func macKeepsTitleAgainstResetAndFollowsFileAfterSave() {
        let a = makeDoc()
        defer { a.clean() }

        BoardTabs.adopt(a.window)
        #expect(a.window.title == "图纸 1")

        // 模拟 SwiftUI DocumentGroup 把标题刷回“未命名”或“Untitled”
        a.window.title = "未命名"
        #expect(a.window.title == "图纸 1")
        #expect(a.doc.displayName == "图纸 1")

        a.doc.displayName = "Untitled"
        a.window.title = "Untitled"
        #expect(a.window.title == "图纸 1")
        #expect(a.doc.displayName == "图纸 1")

        // 题目导入的起名优先，且同样不被刷回
        BoardTabs.name(a.doc, "第 1 题")
        #expect(a.doc.displayName == "第 1 题")
        #expect(a.window.title == "第 1 题")
        a.window.title = "未命名"
        #expect(a.window.title == "第 1 题")

        // 存盘后跟着文件名走，不再被之前的 displayName 卡住
        a.doc.fileURL = URL(fileURLWithPath: "/tmp/圆的切线.geosketch")
        a.wc.synchronizeWindowTitleWithDocumentName()
        #expect(a.doc.displayName?.hasPrefix("圆的切线") == true)
        #expect(a.window.title.hasPrefix("圆的切线"))
        #expect(!BoardTabs.canRename(a.window))
    }

    @Test func macAskNameOnSavedBoardShowsStatusHintWithoutSheet() {
        let saved = makeDoc(url: URL(fileURLWithPath: "/tmp/已保存.geosketch"))
        defer { saved.clean() }
        let editor = EditorModel(document: SketchDocument())
        let canvas = CanvasNSView(editor: editor)
        saved.window.contentView = canvas

        BoardTabs.askName(saved.window)
        #expect(saved.window.attachedSheet == nil)
        #expect(editor.status.message == "已经存成文件，在访达里或用“文件 → 重新命名”改名")
        #expect(!BoardTabs.canRename(nil))
    }
}
