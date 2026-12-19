import Testing
import AppKit
@testable import GeoSketch
@testable import GeoKernel

extension RenameInInspector {
    /// issue #7：鼠标在右侧栏时，窗口仍会把移动事件发给有焦点的画布，不能把属性栏设的高亮冲掉
    @MainActor @Suite struct HoverFromInspectorTests {
        private func move(_ w: NSWindow, _ p: NSPoint) {
            w.sendEvent(NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        private func window(_ canvas: NSView) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
            canvas.frame = NSRect(x: 0, y: 0, width: 400, height: 400)
            root.addSubview(canvas)
            w.contentView = root
            w.acceptsMouseMovedEvents = true
            w.makeFirstResponder(canvas)
            return w
        }

        @Test func flatBoardKeepsHover() throws {
            let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse("A = point(0, 0)\nB = point(2, 1)\ns = segment(A, B)\nl = line(A, B)"))))
            let w = window(CanvasNSView(editor: e))
            defer { w.close() }
            let a = try #require(e.sketch.objects.first { $0.name == "A" })
            e.hover = a.id
            for x in stride(from: 420.0, to: 690, by: 15) { for y in stride(from: 10.0, to: 390, by: 20) {
                move(w, NSPoint(x: x, y: y))
                #expect(e.hover == a.id)
            } }
            // 画布里面照常
            move(w, NSPoint(x: 5, y: 395))
            #expect(e.hover == nil)
        }

        @Test func spaceBoardKeepsHover() throws {
            let e = SpaceEditorModel(document: SketchDocument.fresh3D())
            let w = window(SpaceCanvasNSView(editor: e))
            defer { w.close() }
            let id = UUID()
            e.hover = id
            move(w, NSPoint(x: 500, y: 200))
            #expect(e.hover == id)
            move(w, NSPoint(x: 5, y: 395))
            #expect(e.hover == nil)
        }
    }
}
