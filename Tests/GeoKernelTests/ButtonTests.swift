import Foundation
import Testing
@testable import GeoKernel

@Suite struct ButtonKernelTests {
    @Test func buttonSpecCodableRoundTrip() throws {
        var sketch = Sketch()
        let a = sketch.add(.freePoint(x: 0, y: 0), name: "A")
        let b = sketch.add(.freePoint(x: 4, y: 0), name: "B")
        let l1 = sketch.add(.lineThrough(a: a, b: b, kind: .segment), name: "l1")
        let p = sketch.add(.pointOnLine(line: l1, t: 0.25), name: "P")

        let b1 = sketch.add(.button(ButtonSpec(x: -3, y: 4, title: "辅助线", action: .toggle(targets: [a, b, l1]))), name: "b1")
        let b2 = sketch.add(.button(ButtonSpec(x: -3, y: 3, title: "显示细节", altTitle: "收起细节", action: .toggle(targets: [l1]))), name: "b2")
        let b3 = sketch.add(.button(ButtonSpec(x: -3, y: 2, title: "动", action: .animate(targets: [p]))), name: "b3")
        let b4 = sketch.add(.button(ButtonSpec(x: -3, y: 1, title: "", action: .move(point: a, target: b, duration: 1.5, returnToOrigin: false))), name: "b4")
        let _ = sketch.add(.button(ButtonSpec(x: -3, y: 0, title: "演示", action: .series(buttons: [b1, b2, b3, b4], simultaneous: true))), name: "b5")

        let enc = JSONEncoder()
        let dec = JSONDecoder()
        let data = try enc.encode(sketch)
        let decoded = try dec.decode(Sketch.self, from: data)
        #expect(decoded == sketch)
        #expect(decoded.isWellFormed)
    }

    @Test func scriptExportAndParseRoundTrip() throws {
        let src = """
        A = point(0, 0)
        B = point(3, 1)
        l1 = segment(A, B)
        P = pointOnLine(l1, 0.3)
        k = slider(1, 0, 5, 0.1, 0, 4)
        b1 = button("辅助线", toggle, A, B, l1, x=-5, y=4) [color=blue, fontSize=18]
        b2 = button("展开", toggle, l1, alt="收起", x=-5, y=3)
        b3 = button("动", animate, P, k, x=-5, y=2)
        b4 = button("", move, A, B, duration=1.5, return=false, x=-5, y=1)
        b5 = button("演示", series, b1, b3, b4, simultaneous=true, x=-5, y=0)
        """
        let objs = try ConstructionScript.parse(src)
        let exported = ConstructionScript.export(objs)
        #expect(exported.contains(#"b1 = button("辅助线", toggle, A, B, l1, x=-5, y=4)"#))
        #expect(exported.contains(#"b2 = button("展开", toggle, l1, alt="收起", x=-5, y=3)"#))
        #expect(exported.contains(#"b3 = button("动", animate, P, k, x=-5, y=2)"#))
        #expect(exported.contains(#"b4 = button("", move, A, B, duration=1.5, return=false, x=-5, y=1)"#))
        #expect(exported.contains(#"b5 = button("演示", series, b1, b3, b4, simultaneous=true, x=-5)"#))

        let reparsed = try ConstructionScript.parse(exported)
        #expect(reparsed.count == objs.count)
        for (x, y) in zip(objs, reparsed) {
            #expect(x.name == y.name)
            #expect(x.kind == y.kind)
            #expect(x.style == y.style)
            #expect(x.label == y.label)
            if case .button(let sx) = x.definition, case .button(let sy) = y.definition {
                #expect(sx.x == sy.x && sx.y == sy.y)
                #expect(sx.title == sy.title && sx.altTitle == sy.altTitle)
                #expect(sx.action.kindTitle == sy.action.kindTitle)
            }
        }
    }

    @Test func buttonDisplayTitles() {
        var s = Sketch()
        let a = s.add(.freePoint(x: 0, y: 0), name: "A")
        let b = s.add(.freePoint(x: 2, y: 0), name: "B")
        let l1 = s.add(.lineThrough(a: a, b: b, kind: .segment), name: "l1")

        // 自动加显示/隐藏前缀
        let toggleAuto = ButtonSpec(title: "辅助线", action: .toggle(targets: [l1]))
        #expect(toggleAuto.displayTitle(in: s) == "隐藏辅助线")
        s[l1]?.hidden = true
        #expect(toggleAuto.displayTitle(in: s) == "显示辅助线")

        // 自定义双标题
        let toggleDual = ButtonSpec(title: "展示答案", altTitle: "收起答案", action: .toggle(targets: [l1]))
        #expect(toggleDual.displayTitle(in: s) == "展示答案")
        s[l1]?.hidden = false
        #expect(toggleDual.displayTitle(in: s) == "收起答案")

        // 空标题默认文案
        let moveSpec = ButtonSpec(title: "", action: .move(point: a, target: b, duration: 1, returnToOrigin: true))
        #expect(moveSpec.displayTitle(in: s, active: false) == "移动 A 到 B")
        #expect(moveSpec.displayTitle(in: s, active: true) == "A 回到原位")
    }

    @Test func deletingTargetsKeepsButtonAndDisablesWhenEmpty() {
        var s = Sketch()
        let a = s.add(.freePoint(x: 0, y: 0), name: "A")
        let b = s.add(.freePoint(x: 2, y: 0), name: "B")
        let l1 = s.add(.lineThrough(a: a, b: b, kind: .segment), name: "l1")
        let btnToggle = s.add(.button(ButtonSpec(title: "辅助线", action: .toggle(targets: [a, l1]))), name: "b1")
        let btnMove = s.add(.button(ButtonSpec(title: "", action: .move(point: a, target: b))), name: "b2")

        // 拖动按钮不连带目标
        #expect(s.freeHandles(for: [btnToggle]) == [btnToggle])

        // 删掉 l1：btnToggle 保留，目标列表只剩 a，仍可用
        s.remove([l1])
        #expect(s.contains(btnToggle))
        if case .button(let spec)? = s[btnToggle]?.definition {
            #expect(spec.action == .toggle(targets: [a]))
            #expect(spec.isEnabled(in: s))
        } else { Issue.record() }

        // 再删掉 a：btnToggle 和 btnMove 都保留，但已失效（显示为灰色），且整图合法
        s.remove([a])
        #expect(s.contains(btnToggle))
        #expect(s.contains(btnMove))
        #expect(s.isWellFormed)
        if case .button(let spec)? = s[btnToggle]?.definition {
            #expect(spec.action == .toggle(targets: []))
            #expect(!spec.isEnabled(in: s))
        } else { Issue.record() }
        if case .button(let spec)? = s[btnMove]?.definition {
            #expect(!spec.isEnabled(in: s))
        } else { Issue.record() }

        // removeKeepingChildren 同样不删按钮
        let c = s.add(.freePoint(x: 1, y: 1), name: "C")
        let btn3 = s.add(.button(ButtonSpec(title: "C", action: .toggle(targets: [c]))), name: "b3")
        let geo = Solver.evaluate(s)
        s.removeKeepingChildren([c], geometry: geo)
        #expect(s.contains(btn3))
        if case .button(let spec)? = s[btn3]?.definition {
            #expect(!spec.isEnabled(in: s))
        } else { Issue.record() }
    }
}
