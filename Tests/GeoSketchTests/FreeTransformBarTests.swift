import AppKit
import SwiftUI
import GeoKernel
import Testing
@testable import GeoSketch

private final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true } }

// 要用键盘焦点，所以和重命名的测试排在一组，一个一个跑
extension RenameInInspector {
    /// 数值条叠在画布上面：点击落在输入框上、没有漏到下面的画布，能打字，按钮点得动
    @Test func transformBarSitsAboveTheCanvas() async throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\nC = (0, 3)\np = polygon(A, B, C)")
        let size = CGSize(width: 1000, height: 800)
        let w = KeyWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: CanvasRepresentable(editor: e).overlay(alignment: .top) { FreeTransformBar(editor: e) }
            .frame(width: size.width, height: size.height))
        w.contentView = h
        w.makeKeyAndOrderFront(nil)
        defer { w.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        e.tool = .freeTransform

        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
        for _ in 0..<60 where fields(h).isEmpty { try await Task.sleep(for: .milliseconds(50)) }   // 别的测试占着主线程时出来得慢
        let box = try #require(fields(h).min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })   // 最左边的是宽
        let r = box.convert(box.bounds, to: nil)
        // 鼠标落在输入框上，不是下面的画布（控件按下后自己等松开，测试里没有事件循环，所以只做命中测试）
        let hit = try #require(h.hitTest(CGPoint(x: r.midX, y: r.midY)))
        #expect(hit === box || hit.isDescendant(of: box))
        #expect(!(hit is CanvasNSView))
        #expect(w.makeFirstResponder(box))
        let editorView = try #require(w.firstResponder as? NSTextView)
        editorView.selectAll(nil)
        editorView.insertText("50", replacementRange: editorView.selectedRange())
        editorView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(200))
        #expect(e.freeTransform?.factor == Vec2(0.5, 0.5))
        #expect(abs(e.geometry[e.id("A")]!.asPoint!.distance(to: e.geometry[e.id("B")]!.asPoint!) - 2) < 1e-6)

        // “取消”在数值条的右侧：点了回到原来的大小
        let last = try #require(fields(h).max { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }).convert(CGRect(x: 0, y: 0, width: 52, height: 1), to: nil)
        var target = h.hitTest(CGPoint(x: last.maxX + 50, y: r.midY))
        while let v = target, !(v is NSButton) { target = v.superview }
        try #require(target as? NSButton).performClick(nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(e.freeTransform == nil)
        #expect(abs(e.geometry[e.id("A")]!.asPoint!.distance(to: e.geometry[e.id("B")]!.asPoint!) - 4) < 1e-6)
    }
}
