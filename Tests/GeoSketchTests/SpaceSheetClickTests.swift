import AppKit
import SwiftUI
import GeoKernel
import Testing
@testable import GeoSketch

/// 往窗口里发真实的鼠标事件（辅助功能的“按下”绕过命中测试，发现不了被挡住的按钮）
@MainActor private func click<V: View>(_ view: V, size: CGSize, at p: CGPoint) async throws {
    let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    let h = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading))
    w.contentView = h
    w.orderFrontRegardless()
    h.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(200))
    // p 以左上为原点
    let at = CGPoint(x: p.x, y: size.height - p.y)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        w.sendEvent(e)
        try await Task.sleep(for: .milliseconds(60))
    }
    try await Task.sleep(for: .milliseconds(150))
    w.orderOut(nil)
}

@MainActor @Test func presetThumbnailsReactToTheMouse() async throws {
    // 缩略图中间
    let e = SpaceEditorModel(document: SketchDocument.fresh3D())
    try await click(SpacePresetSheet(editor: e), size: CGSize(width: 588, height: 560), at: CGPoint(x: 106, y: 110))
    #expect(!e.scene.objects.isEmpty)
    // 第二行第三个的标题
    let f = SpaceEditorModel(document: SketchDocument.fresh3D())
    try await click(SpacePresetSheet(editor: f), size: CGSize(width: 588, height: 560), at: CGPoint(x: 482, y: 345))
    #expect(!f.scene.objects.isEmpty)
}
