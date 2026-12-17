import AppKit
import SwiftUI
import WebKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 使用随应用打包的 MathLive，验证键盘事件能穿过 WebKit 和 Swift 的消息桥。
@MainActor
struct MathLiveCompletionTests {
    @Test(arguments: [false, true])
    func arrowsPreviewAndEnterCompletes(curve: Bool) async throws {
        _ = NSApplication.shared
        let dir = try #require(VisualMathField.resourceDir)
        var current: FormulaCandidate?
        var submitted = false
        let field = VisualMathField(text: .constant(""), expression: curve,
                                    onCommand: { current = $0 }, onSubmit: { submitted = true })
        let bridge = field.makeCoordinator()
        let config = WKWebViewConfiguration()
        config.userContentController.add(VisualMathField.WeakHandler(bridge), name: "geo")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 240, height: curve ? 44 : 84), configuration: config)
        bridge.web = web
        web.loadFileURL(dir.appendingPathComponent("editor.html"), allowingReadAccessTo: dir)
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<250 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(condition())
        }
        try await waitFor { bridge.ready }
        _ = try await web.evaluateJavaScript(#"""
            window.press = key => mf.dispatchEvent(new KeyboardEvent('keydown',
                {key, code: key, bubbles: true, composed: true, cancelable: true}))
            mf.focus()
            mf.executeCommand(['switchMode', 'latex', '', '\\'])
            for (const letter of 'int') mf.executeCommand(['typedText', letter])
            """#)
        try await waitFor { current?.name == #"\int"# }
        let first = try #require(current)
        #expect(first.standalone && first.index == 0 && first.count > 1)
        #expect(first.field === bridge)
        _ = try await web.evaluateJavaScript("press('ArrowDown')")
        try await waitFor { current?.index == 1 }
        #expect(current?.name != first.name)
        _ = try await web.evaluateJavaScript("press('ArrowUp')")
        try await waitFor { current == first }
        if curve {
            bridge.useExample(try #require(first.example))
            try await waitFor { current == nil && !bridge.value.isEmpty }
            let expr = try ExprParser.parse(bridge.value)
            #expect(abs(try expr.evaluate(EvalContext(variables: ["x": 2])) - 2) < 1e-8)
        } else {
            _ = try await web.evaluateJavaScript("press('Enter')")
            try await waitFor { current == nil && bridge.value == first.name }
        }
        #expect(!submitted)
    }
}
