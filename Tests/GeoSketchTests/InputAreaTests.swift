import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 输入区：草稿、回车、批量、撤销
@MainActor @Suite struct InputAreaTests {
    private func make(_ script: String = "", undo: Bool = false) throws -> (EditorModel, InputArea, UndoManager) {
        let e = try makeEditor(script), a = InputArea(e), u = UndoManager()
        e.viewSize = CGSize(width: 800, height: 600)
        e.inputArea = a; u.groupsByEvent = false
        if undo { e.undoManager = u }
        return (e, a, u)
    }
    private func step(_ u: UndoManager, _ f: () -> Void) { u.beginUndoGrouping(); f(); u.endUndoGrouping() }

    @Test func typingPreviewsAndEnterAdds() throws {
        let (e, a, u) = try make(undo: true)
        defer { withExtendedLifetime((e, u)) {} }
        a.startNew()
        a.type(.new("y=x^2"))
        #expect(e.sketch.objects.isEmpty && e.display.preview != nil && e.display.sketch.objects.count == 1)
        a.type(.new("y=x^2+"))
        #expect(a.problem != nil && e.display.preview == nil)
        a.type(.new("y=k*x+b"))
        #expect(a.willAdd == ["k", "b"] || a.willAdd == ["b", "k"])
        let ghosts = e.display.sketch.objects.filter { $0.kind == .slider }
        #expect(ghosts.filter { !$0.hidden }.isEmpty)   // 写到一半不闪滑块
        step(u) { a.enter() }
        #expect(a.newText.isEmpty && a.written.count == 3 && !e.sketch.objects.contains(where: \.hidden))
        // 新滑块在画面里
        for o in e.sketch.objects { if case .slider(_, _, _, _, let x, let y) = o.definition { #expect(abs(x) < 9 && abs(y) < 7, "\(x),\(y)") } }
        u.undo()
        #expect(e.sketch.objects.isEmpty)
    }

    @Test func clickingAwayKeepsWhatIsSeen() throws {
        let (e, a, u) = try make("f = function(\"x^2\")")
        defer { withExtendedLifetime((e, u)) {} }
        let f = e.id("f")
        a.edit(f)
        #expect(a.isOpen && a.editing == f)
        a.type(.row(f, "y=x^2+1"))
        #expect(e.sketch[f]?.definition == .function(expr: "x^2", xMin: nil, xMax: nil))
        a.settle()   // 点画布
        #expect(e.sketch[f]?.definition == .function(expr: "x^2+1", xMin: nil, xMax: nil))
        // 改坏了再点别处：恢复原样
        a.edit(f); a.type(.row(f, "y=x^2+")); a.settle()
        #expect(a.draft == nil && e.sketch[f]?.definition == .function(expr: "x^2+1", xMin: nil, xMax: nil))
        // Esc 不要改动
        a.edit(f); a.type(.row(f, "y=sin(x)")); a.cancel()
        #expect(e.sketch[f]?.definition == .function(expr: "x^2+1", xMin: nil, xMax: nil) && e.display.preview == nil)
        // 没写完的新行留着
        a.startNew(); a.type(.new("y=sqrt(x-1")); a.settle()
        #expect(a.newText == "y=sqrt(x-1")
    }

    @Test func fieldsPreviewToo() throws {
        let (e, a, u) = try make(undo: true)
        defer { withExtendedLifetime((e, u)) {} }
        a.type(.new("x^2/9+y^2/4=1")); step(u) { a.enter() }
        let c = try #require(a.written.first).id
        a.open(c)
        a.type(.field(c, "a", "5"))
        #expect(e.display.sketch[c]?.definition != e.sketch[c]?.definition)
        a.type(.field(c, "a", "-5"))
        #expect(a.fieldProblem(c) != nil && e.display.preview == nil)
        a.type(.field(c, "a", "5"))
        step(u) { a.type(.field(c, "b", "3")) }   // 换到另一格，上一格先用上
        step(u) { a.enter() }
        guard case .conicEquation(_, let x, let y, _, _, _)? = e.sketch[c]?.definition else { Issue.record("不是椭圆"); return }
        #expect(x == "5" && y == "3")
        u.undo()
        guard case .conicEquation(_, _, let z, _, _, _)? = e.sketch[c]?.definition else { return }
        #expect(z == "2")
    }

    @Test func pastingManyLines() throws {
        let (e, a, u) = try make(undo: true)
        defer { withExtendedLifetime((e, u)) {} }
        #expect(!a.paste("y=x"))
        step(u) { #expect(a.paste("y=ax^2-2x-1\ny=x-1\nP=(0,3)\nx^2/9+y^2/4=1\ny=sqrt(x-1\ny=sin x+2")) }
        #expect(a.bad.count == 1 && a.bad[0].text == "y=sqrt(x-1" && a.bad[0].problem.contains("右括号"))
        #expect(a.notice?.text == "6 行：画出 5 个，1 行要改；建了滑块 a", "\(a.notice?.text ?? "")")
        #expect(a.written.count == 6)
        // 改好那一行
        let b = a.bad[0].id
        a.type(.bad(b, "y=sqrt(x-1)")); step(u) { a.enter() }
        #expect(a.bad.isEmpty && a.written.count == 7)
        u.undo(); u.undo()
        #expect(e.sketch.objects.isEmpty)
    }

    @Test func fiftyLinesAreQuick() throws {
        let (e, a, u) = try make()
        defer { withExtendedLifetime((e, u)) {} }
        let lines = (1...50).map { $0 % 10 == 0 ? "y=(x" : $0 % 3 == 0 ? "(x-\($0))^2+y^2=\($0)" : "y=x^2-\($0)x" }
        let t = Date()
        step(u) { a.paste(lines.joined(separator: "\n")) }
        #expect(a.bad.count == 5 && a.written.count == 45)
        #expect(Date().timeIntervalSince(t) < 4, "\(Date().timeIntervalSince(t))")
        #expect(InputBatch.lines(a.allText).count == 45)
    }

    @Test func templatesAndTool() throws {
        let (e, a, u) = try make()
        defer { withExtendedLifetime((e, u)) {} }
        e.tool = .function
        #expect(a.isOpen && a.newText == "y=" && e.tool == .select && e.isOn(.function))
        a.cancel()
        let all = InputTemplate.all(in: e.sketch)
        step(u) { a.start(all.first { $0.title == "分段函数" }!) }
        #expect(a.opened == a.written.first?.id && a.newText.isEmpty)
        step(u) { a.press(a.opened!, "add") }
        #expect(a.detail(a.opened!).filter { $0.parts.first?.kind == .formula }.count == 3)
        a.start(all.first { $0.title == "点" }!)
        #expect(a.newText == "P=(1,2)" && a.problem == nil)
        a.close()
        #expect(!a.isOpen && a.written.count == 2)   // 关上时写对的留下
    }

    @Test func builtObjectsAreFolded() throws {
        let (e, a, u) = try make("A = point(0,0)\nB = point(3,0)\nC = point(1,2)\nc = circle(A,B)\nt = polygon(A,B,C)\nM = midpoint(A,B)")
        defer { withExtendedLifetime((e, u)) {} }
        #expect(Set(a.built.map(\.name)) == ["c", "M"])
        #expect(a.written.contains { $0.name == "t" })
        a.edit(e.id("M"))
        #expect(a.showsBuilt && a.editing == nil)
        a.remove(e.id("M"))
        #expect(!e.sketch.contains(e.id("A")) == false && a.built.count == 1)
    }
}
