import Foundation
import Testing
@testable import GeoSketch
@testable import GeoKernel

/// 右键“设长度 / 设角度 / 取消定值”
@MainActor
struct FixedValueEditingTests {
    static let script = """
        A = (0, 0)
        B = (5, 0)
        C = (1, 3)
        poly = polygon(A, B, C)
        ab = segment(A, B)
        bc = segment(B, C)
        ca = segment(C, A)
        M = midpoint(B, C)
        """
    func id(_ e: EditorModel, _ n: String) -> UUID { e.sketch.objects.first { $0.name == n }!.id }
    func p(_ e: EditorModel, _ n: String) -> Vec2 { e.geometry[id(e, n)]!.asPoint! }
    func titles(_ m: [MenuEntry]) -> [String] {
        m.flatMap { e -> [String] in
            if case .submenu(let s) = e.kind { return [e.title] + titles(s).map { e.title + "/" + $0 } }
            return [e.title]
        }
    }
    func run(_ m: [MenuEntry], _ path: String) {
        for e in m {
            if case .action(let f) = e.kind, e.title == path { f(); return }
            if case .submenu(let s) = e.kind, path.hasPrefix(e.title + "/") { run(s, String(path.dropFirst(e.title.count + 1))); return }
        }
        Issue.record("菜单里没有 \(path)：\(titles(m))")
    }

    @Test func menusOffered() throws {
        let e = try makeEditor(Self.script)
        e.selection = [id(e, "poly")]
        let poly = titles(e.fixedValueMenu())
        #expect(poly.contains("设角度/∠CAB…") && poly.contains("设边长/AB…"), "\(poly)")
        e.selection = [id(e, "ab")]
        #expect(titles(e.fixedValueMenu()) == ["设长度…"])
        e.selection = [id(e, "A")]                                           // 顶点：多边形和两条线段给出的是同一个角
        #expect(titles(e.fixedValueMenu()) == ["设 ∠CAB 的角度…"])
        e.selection = [id(e, "M")]
        #expect(e.fixedValueMenu().isEmpty)
    }

    @Test func setAngleFromPolygonMenu() throws {
        let e = try makeEditor(Self.script)
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        e.selection = [id(e, "poly")]
        run(e.fixedValueMenu(), "设角度/∠CAB…")
        guard case .valuePrompt(let vp)? = e.activeSheet else { Issue.record("没有弹出输入框"); return }
        let info = try #require(e.fixedValuePrompt(vp))
        #expect(info.value == "71.57")                                       // 现在的角度
        #expect(info.note.hasPrefix("改动的是 B"))                            // ∠CAB：后一个端点 B，自由点
        u.beginUndoGrouping()
        e.commitValuePrompt(vp, value: "60")
        u.endUndoGrouping()
        let (a, b, c) = (p(e, "A"), p(e, "B"), p(e, "C"))
        #expect(abs(atan2(abs((b - a).cross(c - a)), (b - a).dot(c - a)) * 180 / .pi - 60) < 1e-7)
        #expect(p(e, "M").distance(to: (b + c) / 2) < 1e-9)                  // 中点还是中点
        // 加了角标记并显示度数
        let mark = e.sketch.objects.first { if case .angleMark = $0.definition { return true }; return false }
        #expect(mark?.label.visible == true && mark?.label.text?.contains("angle(B,A,C)") == true, "\(String(describing: mark?.label))")   // 实时显示的度数
        #expect(FixedValue.isFixed(e.sketch, id(e, "B")))
        u.undo()
        #expect(!FixedValue.isFixed(e.sketch, id(e, "B")))
        #expect(p(e, "B").distance(to: Vec2(5, 0)) < 1e-9)
    }

    @Test func unfixFromPointMenu() throws {
        let e = try makeEditor(Self.script)
        e.commitValuePrompt(.setLength(a: id(e, "A"), b: id(e, "C")), value: "4")
        e.selection = [id(e, "C")]
        #expect(titles(e.fixedValueMenu()).contains("取消定值"))
        run(e.fixedValueMenu(), "取消定值")
        #expect(!FixedValue.isFixed(e.sketch, id(e, "C")))
        #expect(!e.sketch.objects.contains(where: SmartSnap.isHelper))
    }

    @Test func explainsWhenImpossible() throws {
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\nC = (0, 4)\nD = (4, 4)\nM = midpoint(A, B)\nN = midpoint(C, D)\nmn = segment(M, N)")
        e.selection = [id(e, "mn")]
        run(e.fixedValueMenu(), "设长度…")
        #expect(e.activeSheet == nil)
        #expect(e.status.message?.contains("都不能改") == true)
    }
}
