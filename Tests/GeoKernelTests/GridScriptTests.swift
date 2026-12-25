import Testing
@testable import GeoKernel

@Suite struct GridScriptTests {
    private func grid(_ t: String) throws -> GridSpec {
        guard case .grid(let g)? = try ConstructionScript.parse(t).first?.definition else { throw ScriptError(line: 0, message: "没有网格") }
        return g
    }

    /// 参数可以不写，也可以写名字；写出来再读回去不变
    @Test func gridArgumentsAreOptional() throws {
        #expect(try grid("g = grid()") == grid("g = grid(0, 0, 8, 6)") && grid("f = frame()") == grid("f = frame(0, 0, 10, 10)"))
        #expect(try grid("g = grid(columns=5, rows=4)") == grid("g = grid(0, 0, 5, 4)") && grid("g = grid(x=1, y=2, columns=5)") == grid("g = grid(1, 2, 5, 6)"))
        for bad in ["g = grid(columns=0)", "g = grid(cols=5)", "g = grid(cell=0)"] { #expect(throws: ScriptError.self, "\(bad)") { try ConstructionScript.parse(bad) } }
        let o = try ConstructionScript.parse("g = grid(columns=5, rows=4, major=2)")
        #expect(try ConstructionScript.parse(ConstructionScript.export(o)).map(\.definition) == o.map(\.definition))
    }

    /// 只查平面几何、只查函数都能看到网格；最常用的写法里也有，写出来的例子都能用
    @Test func referenceMentionsTheGrid() throws {
        for k in ["plane", "function"] { #expect(ConstructionScript.reference(topics: [k])?.contains("gr = grid(") == true) }
        #expect(ConstructionScript.quick.contains("grid(0,0,8,6)") && ConstructionScript.quick.contains("frame(0,0,10,8,lines=true)"))
        #expect(try ConstructionScript.parse("ax = axes(grid=true)\ngr = grid(0,0,8,6)\nfr = frame(0,0,10,8,lines=true)").count >= 3)
        #expect(ConstructionScript.writtenAxisParts("ax = axes(grid=true, ticks=false)\nfr = frame(0,0,ticks=true)") == ["grid"])
    }
}
