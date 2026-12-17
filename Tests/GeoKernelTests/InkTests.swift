import Foundation
import Testing
@testable import GeoKernel

@Suite struct InkKernelTests {
    @Test func inkSpecCodableRoundTrip() throws {
        let pen = InkSpec(points: [Vec2(0, 0), Vec2(1.5, 2.25), Vec2(3, -1)])
        let hl = InkSpec(points: [Vec2(-2, 1), Vec2(4, 1)], highlighter: true)

        let enc = JSONEncoder()
        let dec = JSONDecoder()
        #expect(try dec.decode(InkSpec.self, from: enc.encode(pen)) == pen)
        #expect(try dec.decode(InkSpec.self, from: enc.encode(hl)) == hl)

        // 缺少 highlighter 字段时默认 false
        let minimalJSON = #"{"points":[{"x":1,"y":2}]}"#
        let decoded = try dec.decode(InkSpec.self, from: Data(minimalJSON.utf8))
        #expect(decoded == InkSpec(points: [Vec2(1, 2)], highlighter: false))

        // 整张画板编解码
        var sketch = Sketch()
        sketch.add(.ink(pen), style: Style(color: .blue, lineWidth: 2.5))
        sketch.add(.ink(hl), style: Style(color: RGBA(0.95, 0.75, 0.1), lineWidth: 4))
        let back = try dec.decode(Sketch.self, from: enc.encode(sketch))
        #expect(back == sketch)
    }

    @Test func scriptExportAndParseRoundTrip() throws {
        var s = Sketch()
        s.add(.ink(InkSpec(points: [Vec2(0, 0), Vec2(1, 2), Vec2(3, 1.5)])),
              name: "ink1", style: Style(color: .blue, lineWidth: 3), label: LabelSpec(visible: false))
        s.add(.ink(InkSpec(points: [Vec2(-1, -1), Vec2(2, -1)], highlighter: true)),
              name: "ink2", style: Style(color: RGBA(0.95, 0.75, 0.1), lineWidth: 4), label: LabelSpec(visible: false))
        s.add(.ink(InkSpec(points: [Vec2(5, 5)])),
              name: "ink3", style: Style(color: .red, lineWidth: 2.5), label: LabelSpec(visible: false))

        let script = ConstructionScript.export(s.objects)
        #expect(script.contains("ink1 = ink(0, 0, 1, 2, 3, 1.5)"))
        #expect(script.contains("highlighter=true"))
        #expect(script.contains("ink3 = ink(5, 5)"))

        let parsed = try ConstructionScript.parse(script)
        #expect(parsed.count == 3)
        for (a, b) in zip(s.objects, parsed) {
            #expect(a.name == b.name)
            #expect(a.definition == b.definition)
            #expect(a.style == b.style)
            #expect(a.label == b.label)
        }

        // 奇数个数字应报错
        #expect(throws: ScriptError.self) {
            _ = try ConstructionScript.parse("ink1 = ink(0, 1, 2)")
        }
    }

    @Test func rdpSimplification() {
        // 几乎共线的点列：保留两端点
        let line = (0...20).map { i in Vec2(Double(i), Double(i) * 0.5 + (i % 2 == 0 ? 0.002 : -0.002)) }
        let simplifiedLine = InkSpec.simplify(line, tolerance: 0.05)
        #expect(simplifiedLine.count == 2)
        #expect(simplifiedLine.first == line.first && simplifiedLine.last == line.last)

        // L 形折线：保留拐点
        let corner = [Vec2(0, 0), Vec2(1, 0), Vec2(2, 0), Vec2(3, 0), Vec2(3, 1), Vec2(3, 2), Vec2(3, 3)]
        let simplifiedCorner = InkSpec.simplify(corner, tolerance: 0.05)
        #expect(simplifiedCorner == [Vec2(0, 0), Vec2(3, 0), Vec2(3, 3)])

        // 单点与两点保持不变
        #expect(InkSpec.simplify([Vec2(1, 2)], tolerance: 0.1) == [Vec2(1, 2)])
        #expect(InkSpec.simplify([Vec2(0, 0), Vec2(1, 1)], tolerance: 0.1) == [Vec2(0, 0), Vec2(1, 1)])
    }

    @Test func inkDoesNotParticipateInGeometryOperations() {
        var s = Sketch()
        let id = s.add(.ink(InkSpec(points: [Vec2(0, 0), Vec2(2, 2)])))
        let obj = s[id]!
        let g = Solver.evaluate(s)
        #expect(g[id] == .ink([Vec2(0, 0), Vec2(2, 2)]))
        #expect(!g[id]!.isCurve)
        #expect(!Sketch.isTransformable(obj))
        #expect(obj.definition.isFree)
        #expect(obj.parents.isEmpty)

        // 平移整笔
        let moved = obj.definition.translated(by: Vec2(1, -2))
        #expect(moved == .ink(InkSpec(points: [Vec2(1, -2), Vec2(3, 0)])))
    }
}
