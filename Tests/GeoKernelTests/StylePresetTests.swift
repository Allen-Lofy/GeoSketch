import Foundation
import Testing
@testable import GeoKernel

/// 整块画板的样式：换来换去能还原，单独改过的留着
@Suite struct StylePresets {
    private let script = """
    ax = axes()
    A = (0,0)
    B = (4,0)
    C = (1,3)
    p = polygon(A,B,C)
    ab = segment(A,B)
    M = midpoint(A,B)
    c = circle(A,B)
    f = function("x^2")
    e = conic(ellipse,"3","2","0","0")
    r = angleMark(B,A,C)
    t = text(0,5) [label="题"]
    """
    private func board() throws -> Sketch { try Sketch(objects: ConstructionScript.parse(script)) }
    private func o(_ s: Sketch, _ n: String) -> GeoObject { s.objects.first { $0.name == n }! }
    private let black = RGBA(0, 0, 0)

    @Test func everyDefinitionRoundTrips() throws {
        let s = try board()
        for list in [[StylePreset.print], [.projector, .print], [.handout, .projector, .handout]] {
            var t = s
            for p in list { t.apply(p) }
            #expect(t != s && t.look?.preset == list.last)
            #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(t)) == t)
            t.apply(.color)
            #expect(t == s)
        }
    }

    @Test func printIsBlackLinesAndLetters() throws {
        var s = try board()
        s.apply(.print)
        #expect(o(s, "A").style.showDot == false && o(s, "M").style.showDot == false)
        #expect(["p", "ab", "c", "f", "e", "r", "ax"].allSatisfy { o(s, $0).style.color == black })
        #expect(o(s, "p").style.fillOpacity == 0 && o(s, "ab").style.lineWidth == 1.6 && o(s, "f").style.lineWidth == 2)
        #expect(o(s, "t") == o(try board(), "t").withID(o(s, "t").id))         // 文字不管
        s.apply(.projector)
        #expect(o(s, "A").style.showDot && o(s, "A").style.color == .blue && o(s, "A").style.pointSize == 7 && o(s, "A").label.fontSize == 28)
        #expect(o(s, "r").label.fontSize == 24)
        guard case .axes(let a) = o(s, "ax").definition else { Issue.record(); return }
        #expect(a.textScale == 1.7)
    }

    /// 单独改过的留着：换之前改的、换之后改的、改成和某套样式一样的
    @Test func ownChangesStay() throws {
        var s = try board()
        func edit(_ n: String, _ f: (inout GeoObject) -> Void) { let i = s.objects.firstIndex { $0.name == n }!; f(&s.objects[i]) }
        edit("ab") { $0.style.color = .red }
        edit("f") { $0.style.color = black }                       // 恰好和“试卷”一样
        edit("c") { $0.style.dash = .dashed }
        let before = s
        s.apply(.print)
        #expect(o(s, "ab").style.color == .red && o(s, "ab").style.lineWidth == 1.6 && o(s, "c").style.dash == .dashed)
        edit("A") { $0.style.showDot = true }
        s.apply(.projector)
        #expect(o(s, "ab").style.color == .red && o(s, "ab").style.lineWidth == 3.2 && o(s, "f").style.color == black && o(s, "f").style.lineWidth == 4.2)
        #expect(o(s, "A").style.showDot)
        s.apply(.color)
        #expect(s == before)
        // 一起换：全听样式的；再换回来还是原来的颜色
        s.apply(.print, force: true)
        #expect(o(s, "ab").style.color == black && o(s, "c").style.dash == .solid && !o(s, "A").style.showDot)
        s.apply(.color)
        #expect(o(s, "ab").style.color == .red && o(s, "c").style.dash == .dashed)
    }

    /// 多边形工具画的：边跟着多边形；自己另画的线段算线段；多边形本身不描边
    @Test func polygonEdges() throws {
        var s = try board()
        let p = s.objects.firstIndex { $0.name == "p" }!, b = o(s, "B").id, c = o(s, "C").id
        s.objects[p].style.lineWidth = 0
        s.objects.append(GeoObject(name: "bc", definition: .lineThrough(a: b, b: c, kind: .segment), style: Style(color: .brown)))
        let before = s
        var mine = StylePreset(id: "x", name: "x")
        mine[.polygon] = Look(.red, width: 5, fill: 0.5)
        mine[.line] = Look(RGBA(0, 1, 0), width: 1)
        s.apply(mine)
        #expect(o(s, "bc").style.color == .red && o(s, "bc").style.lineWidth == 5 && o(s, "bc").style.fillOpacity == 0)
        #expect(o(s, "ab").style.color == RGBA(0, 1, 0) && o(s, "p").style.lineWidth == 0 && o(s, "p").style.fillOpacity == 0.5)
        s.apply(.print)
        s.apply(.color)
        #expect(s == before)
    }

    /// 0.5.4 以前画的图：旧的默认粗细也算没改过
    @Test func oldFilesFollow() throws {
        var s = try board()
        for i in s.objects.indices where s.objects[i].kind != .text && s.objects[i].kind != .axes { s.objects[i].style.lineWidth = s.objects[i].kind == .angle ? 1.2 : 1.5; s.objects[i].label.fontSize = 16 }
        let before = s
        s.apply(.projector)
        #expect(o(s, "ab").style.lineWidth == 3.2 && o(s, "f").style.lineWidth == 4.2 && o(s, "A").label.fontSize == 28 && o(s, "r").style.lineWidth == 2.6)
        s.apply(.color)
        #expect(s == before)
    }

    @Test func newObjectsFollow() throws {
        var s = try board()
        s.apply(.print)
        let id = s.add(.lineThrough(a: o(s, "A").id, b: o(s, "C").id, kind: .segment))
        let q = s.add(.freePoint(x: 7, y: 7), style: Style(color: .red))
        s.dress([id, q])
        #expect(s[id]!.style.lineWidth == 1.6 && s[q]!.style.color == .red && !s[q]!.style.showDot)
        s.apply(.color)
        #expect(s[id]!.style == Style.default(for: s[id]!.definition) && s[q]!.style.showDot)
    }

    @Test func shownAndNormalized() {
        for c in StyleClass.allCases { #expect(!c.fields.isEmpty && !c.title.isEmpty) }
        #expect(StylePreset.color.shown(.line).width == 2 && StylePreset.color.shown(.point).color == .blue && StylePreset.print.shown(.point).dot == false)
        var p = StylePreset(id: "a", name: "  ")
        p[.line].width = 1e9; p[.axes].textScale = .nan; p.looks["没有的"] = Look(.red); p.labelSize = -3
        p.normalize()
        #expect(p.name == "我的样式" && p[.line].width == 20 && p[.axes].textScale == nil && p.looks.count == 1 && p.labelSize == 4)
    }
}

private extension GeoObject {
    func withID(_ i: UUID) -> GeoObject { var o = self; o.id = i; return o }
}
