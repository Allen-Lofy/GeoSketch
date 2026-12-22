import Foundation
import Testing
@testable import GeoKernel

struct SpaceEditTests {
    private func scene(_ t: String) throws -> SpaceScene { try #require(try ConstructionScript.parseSpace(t).scenes.first) }
    private let base = "A = point3(0,0,0) [color=red]\nt = slider(1,0,2,0.1,20,30)\nP = point3(0,0,\"t\")\nc = cube(A,2)\ns = segment3(A,P)\nT = text3(20,50,\"{{dist(A,P)}}\")"

    @Test func editingKeepsIdentityStyleAndMotion() throws {
        var s = try scene(base)
        let old = s, id = Dictionary(uniqueKeysWithValues: s.objects.map { ($0.name, $0.id) })
        s.motion = [SpaceTrack(target: id["t"]), SpaceTrack()]
        let c = try SpaceEdit.apply(rename: [(from: "t", to: "k")], script: "A = point3(1,0,0)\nc = cube(A, 3) [fill=0.3]\nQ = point3(1,1,\"k+1\")\nview(yaw=20)", to: &s)
        #expect(c.renamed == ["t → k"] && Set(c.modified) == ["A", "c", "视角"] && c.added == ["Q"])
        #expect(s.id == old.id && s.motion.count == 2)
        #expect(id.allSatisfy { n, i in s.objects.first { $0.id == i }?.name == (n == "t" ? "k" : n) })
        let g = SpaceSolver.solve(s)
        #expect(s.objects.first { $0.name == "A" }?.style.color == .red)                 // 没写的属性不动
        #expect(s.objects.first { $0.name == "c" }?.style.fillOpacity == 0.3)
        #expect(s.objects.first { $0.name == "Q" }.flatMap { g[$0.id]?.asPoint } == Vec3(1, 1, 2))
        #expect(s.objects.first { $0.name == "P" }.flatMap { g[$0.id]?.asPoint } == Vec3(0, 0, 1))    // 式子里的 t 跟着改名
        #expect(abs(s.view.yaw - 20) < 1e-9 && abs(s.view.pitch - old.view.pitch) < 1e-9)
    }

    @Test func refusesBadEdits() throws {
        var s = try scene(base)
        let old = s
        func fails(_ text: String, _ body: () throws -> Void) { do { try body(); Issue.record("应该报错：\(text)") } catch { #expect("\(error)".contains(text), "\(error)") } }
        fails("依赖要删除的对象") { _ = try SpaceEdit.apply(remove: ["A"], to: &s) }
        fails("没有叫 Z") { _ = try SpaceEdit.apply(remove: ["Z"], to: &s) }
        fails("已经用了") { _ = try SpaceEdit.apply(rename: [(from: "A", to: "P")], to: &s) }
        fails("不能重新定义成") { _ = try SpaceEdit.apply(script: "A = cube(P, 1)", to: &s) }
        fails("依赖到它自己") { _ = try SpaceEdit.apply(script: "A = point3(\"x(P)\",0,0)\nP = point3(\"x(A)\",0,0)", to: &s) }
        fails("第 2 行") { _ = try SpaceEdit.apply(script: "X = point3(1)\nY = foo3(1)", to: &s) }
        #expect(s == old)
        // 滑块被式子用着，也算依赖
        fails("P") { _ = try SpaceEdit.apply(remove: ["t"], to: &s) }
        let c = try SpaceEdit.apply(remove: ["t"], cascade: true, to: &s)
        #expect(Set(c.removed) == ["t", "P", "s", "T"] && s.objects.map(\.name) == ["A", "c"])
    }

    @Test func replacingKeepsScenesAndMotion() throws {
        var b = try ConstructionScript.parseSpace("scene(\"甲\")\n\(base)\nscene(\"乙\")\nA = point3(1,2,3)")
        b.scenes[0].motion = [SpaceTrack(target: b.scenes[0].objects.first { $0.name == "t" }!.id), SpaceTrack(target: b.scenes[0].objects[0].id)]
        let n = try SpaceEdit.replacing(b, with: "scene(\"甲\")\nt = slider(1,0,2,0.1,20,30)\nB = point3(0,0,\"t\")\nscene(\"丙\")\nA = point3(0,0,0)")
        #expect(n.scenes.map(\.name) == ["甲", "丙"] && n.scenes[0].id == b.scenes[0].id && n.scenes[1].id != b.scenes[1].id)
        #expect(n.scenes[0].motion.map(\.target) == [b.scenes[0].motion[0].target])      // 删掉的点的动画也去掉
        #expect(n.scenes[0].objects.first { $0.name == "t" }?.id == b.scenes[0].motion[0].target)
    }

    @Test func measuresSpace() throws {
        let s = try scene(base)
        #expect(SpaceEdit.measure(s, expressions: ["volume(c)", "dist(A,P)", "zz(1)"]).hasPrefix("volume(c) = 8\ndist(A,P) = 1\nzz(1)：算不出来"))
        let r = SpaceEdit.report(s)
        #expect(r.contains("P(0, 0, 1)") && r.contains("s = 1") && r.contains("体积 8，表面积 24") && r.contains("滑块 t = 1"))
    }

    /// 内核会写出来的每一种构造，说明书里都要有：AI 只认说明书
    @Test func everyConstructorIsDocumented() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/GeoKernel")
        var seen = 0
        for f in ["ConstructionScript.swift", "SpaceScript.swift"] {
            let t = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            for part in t.components(separatedBy: "return (\"").dropFirst() {
                let w = String(part.prefix { $0.isLetter || $0.isNumber })
                guard part.dropFirst(w.count).hasPrefix("\", "), w != "image" else { continue }       // 图片写不进脚本，导出成注释
                seen += 1
                #expect(ConstructionScript.usage(w) != nil, "说明书里没有 \(w)（\(f)）")
            }
        }
        #expect(seen > 60)
    }
}
