import AppKit
import SwiftUI
import Testing
@testable import GeoSketch

/// 数字行：侧栏拖到最窄，滑块也要看得出是滑块
@MainActor struct NumberFieldTests {
    private struct Panel: View {
        var body: some View {
            Form {
                Section("标签") { NumberField(title: "全部标签的字号", value: .constant(16), range: 8...48, step: 1, limits: 4...120) }
                Section("样式") {
                    NumberField(title: "线宽", value: .constant(1.5), range: 0.5...6, step: 0.5)
                    NumberField(title: "平面显示大小", value: .constant(100), range: 10...400, step: 10, unit: "%")
                }
            }.formStyle(.grouped)
        }
    }

    @Test(arguments: [250, 280, 420]) func sliderIsNeverSqueezed(width: Int) throws {
        let v = NSHostingView(rootView: Panel())
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 330), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date() + 0.3)
        func all(_ x: NSView) -> [NSView] { [x] + x.subviews.flatMap(all) }
        let sliders = all(v).compactMap { $0 as? NSSlider }
        #expect(sliders.count == 3)
        #expect(all(v).allSatisfy { $0.convert($0.bounds, to: v).maxX <= CGFloat(width) + 1 || !($0 is NSControl) })
        #expect(sliders.allSatisfy { $0.frame.width >= 40 }, "\(sliders.map(\.frame.width))")
        if let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SHOTS"], let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: r)
            try r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/num-\(width).png"))
        }
    }
}
