import AppKit
import SwiftUI
import Testing
import GeoKernel
@testable import GeoSketch

// 和重命名、自由变换的测试共用键盘焦点，按顺序来。
extension RenameInInspector {
    @Test func colorCodeEditing() async throws {
        _ = NSApplication.shared
        let e = try makeEditor("A = (0, 0)\nB = (2, 1)")
        let a = e.id("A"), b = e.id("B")
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 244, height: 380),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        func settle() async { try? await Task.sleep(for: .milliseconds(120)) }
        // 别的测试占着主线程时，界面更新会晚一些：等到结果出来，最多 8 秒
        func wait(_ done: () -> Bool) async { for _ in 0..<80 where !done() { try? await Task.sleep(for: .milliseconds(100)) } }
        func edit(_ id: UUID) async throws -> NSTextView {
            e.selection = [id]
            let color = e.binding(\.style.color, fallback: RGBA.gray, action: "颜色")
            let host = NSHostingView(rootView: ColorEditor(color: color))
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            await settle()
            func find(_ v: NSView) -> NSTextField? { (v as? NSTextField) ?? v.subviews.lazy.compactMap(find).first }
            let box = try #require(find(host))
            window.makeFirstResponder(box)
            await settle()
            let field = try #require(window.firstResponder as? NSTextView)
            field.selectAll(nil)
            return field
        }
        let first = try await edit(a)
        for c in "b34e91" {
            first.insertText(String(c), replacementRange: first.selectedRange())
            await settle()
        }
        await wait { e.sketch[a]?.style.color.hex == "B34E91" }
        #expect(e.sketch[a]?.style.color.hex == "B34E91")
        // 使用独立剪贴板执行系统文本编辑器的拷贝、粘贴和剪切步骤。
        first.selectAll(nil)
        #expect(first.writeSelection(to: pb, types: first.writablePasteboardTypes))
        let second = try await edit(b)
        #expect(second.readSelection(from: pb))
        await settle()
        await wait { e.sketch[b]?.style.color.hex == "B34E91" }
        #expect(e.sketch[b]?.style.color.hex == "B34E91")
        second.selectAll(nil)
        pb.clearContents()
        #expect(second.writeSelection(to: pb, types: second.writablePasteboardTypes))
        second.delete(nil)
        await settle()
        #expect(second.string.isEmpty && pb.string(forType: .string)?.uppercased() == "B34E91")
        #expect(second.readSelection(from: pb))
        await settle()
        #expect(e.sketch.objects.count == 2 && e.selection == [b])
        #expect(second.string.uppercased() == "B34E91")
        window.makeFirstResponder(nil)
        await settle()
        if let view = window.contentView { try saveBatch19Shot(view, "mac-color") }
    }

    @Test func imageAnglePanel() async throws {
        let (e, id) = try Images().withImage()
        e.setImageWidth(id, "6")
        e.setImageAngle(id, "30")
        let view = HStack(spacing: 0) {
            CanvasRepresentable(editor: e).frame(width: 600)
            Divider()
            PropertiesView(editor: e).frame(width: 320)
        }.frame(height: 550)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 921, height: 550),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(350))
        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { [$0] } ?? v.subviews.flatMap(fields) }
        #expect(fields(host).contains { $0.stringValue == "30" })
        try saveBatch19Shot(host, "mac-image")
    }

    private func saveBatch19Shot(_ view: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SHOTS"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }
}
