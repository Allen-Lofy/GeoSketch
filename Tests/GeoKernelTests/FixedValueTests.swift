import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }
private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
private func pos(_ s: Sketch, _ n: String) -> Vec2 { Solver.evaluate(s)[id(s, n)]!.asPoint! }
private func angle(_ s: Sketch, _ a: String, _ v: String, _ c: String) -> Double {
    let (pa, pv, pc) = (pos(s, a), pos(s, v), pos(s, c))
    let u = pa - pv, w = pc - pv
    return atan2(abs(u.cross(w)), u.dot(w)) * 180 / .pi
}
/// 把自由点挪到新位置（模拟拖动）
private func move(_ s: inout Sketch, _ n: String, _ x: Double, _ y: Double) { s[id(s, n)]!.definition = .freePoint(x: x, y: y) }

private let triangle = """
    A = (0, 0)
    B = (5, 0)
    C = (1, 3)
    ab = segment(A, B)
    bc = segment(B, C)
    ca = segment(C, A)
    M = midpoint(B, C)
    """

@Test func setLengthKeepsLengthAndRelations() throws {
    var s = try sketch(triangle)
    let r = try FixedValue.setLength(&s, id(s, "A"), id(s, "C"), value: "4")
    #expect(r.moved == id(s, "C"))                                    // 后一个端点、自由点
    #expect(s.isWellFormed)
    #expect(abs(pos(s, "A").distance(to: pos(s, "C")) - 4) < 1e-9)
    // 拖 A：AC 仍是 4，M 仍是 BC 中点
    move(&s, "A", -1, 1)
    #expect(abs(pos(s, "A").distance(to: pos(s, "C")) - 4) < 1e-9)
    #expect(pos(s, "M").distance(to: (pos(s, "B") + pos(s, "C")) / 2) < 1e-9)
    // C 还能拖（沿圆转）：改它的角度参数
    if case .pointOnCircle(let c, _) = s[id(s, "C")]!.definition {
        s[id(s, "C")]!.definition = .pointOnCircle(circle: c, angle: 2)
        #expect(abs(pos(s, "A").distance(to: pos(s, "C")) - 4) < 1e-9)
    } else { Issue.record("C 应该在辅助圆上") }
}

@Test func setAngleKeepsAngleWhenDragging() throws {
    var s = try sketch(triangle)
    let r = try FixedValue.setAngle(&s, id(s, "B"), vertex: id(s, "A"), id(s, "C"), value: "60")
    #expect(r.moved == id(s, "C"))
    #expect(s.isWellFormed)
    #expect(abs(angle(s, "B", "A", "C") - 60) < 1e-7)
    // 角标记的方向：从 B 逆时针转到 C
    #expect(r.angleFrom == id(s, "B") && r.angleTo == id(s, "C"))
    move(&s, "B", 4, -2)
    move(&s, "A", 1, 1)
    #expect(abs(angle(s, "B", "A", "C") - 60) < 1e-7)
    #expect(pos(s, "M").distance(to: (pos(s, "B") + pos(s, "C")) / 2) < 1e-9)
}

/// 现在是顺时针的角，设值后仍在同一侧，不会翻到另一边
@Test func setAngleKeepsOrientation() throws {
    var s = try sketch("A = (0, 0)\nB = (5, 0)\nC = (1, -3)")
    try FixedValue.setAngle(&s, id(s, "B"), vertex: id(s, "A"), id(s, "C"), value: "45")
    #expect(abs(angle(s, "B", "A", "C") - 45) < 1e-7)
    #expect(pos(s, "C").y < 0)
}

/// 先设 AC 的长度（C 到了圆上），再设 ∠BAC：B 还是自由点，优先改 B；两个条件都保持
@Test func lengthThenAngle() throws {
    var s = try sketch(triangle)
    try FixedValue.setLength(&s, id(s, "A"), id(s, "C"), value: "3")
    let r = try FixedValue.setAngle(&s, id(s, "B"), vertex: id(s, "A"), id(s, "C"), value: "50")
    #expect(r.moved == id(s, "B"))
    #expect(abs(pos(s, "A").distance(to: pos(s, "C")) - 3) < 1e-9)
    #expect(abs(angle(s, "B", "A", "C") - 50) < 1e-7)
    move(&s, "A", 1, -1)
    #expect(abs(pos(s, "A").distance(to: pos(s, "C")) - 3) < 1e-9)
    #expect(abs(angle(s, "B", "A", "C") - 50) < 1e-7)
}

/// 线上的点设长度：变成交点，仍在原来的线上
@Test func pointOnLineStaysOnLine() throws {
    var s = try sketch("A = (0, 0)\nB = (6, 0)\nl = line(A, B)\nO = (2, 3)\nP = pointOnLine(l, 0.5)\nop = segment(O, P)")
    let r = try FixedValue.setLength(&s, id(s, "O"), id(s, "P"), value: "5")
    #expect(r.moved == id(s, "O"))                                    // O 是自由点，优先改它
    // 换成只能改 P 的情况：锁住 O
    var t = try sketch("A = (0, 0)\nB = (6, 0)\nl = line(A, B)\nO = (2, 3)\nP = pointOnLine(l, 0.5)\nop = segment(O, P)")
    t[id(t, "O")]!.locked = true
    let r2 = try FixedValue.setLength(&t, id(t, "O"), id(t, "P"), value: "5")
    #expect(r2.moved == id(t, "P"))
    #expect(abs(pos(t, "O").distance(to: pos(t, "P")) - 5) < 1e-9)
    #expect(abs(pos(t, "P").y) < 1e-9)                                  // 仍在 x 轴那条线上
    #expect(abs(pos(t, "P").x - 6) < 1e-9)                              // 取离原来（3, 0）最近的交点：(6, 0)，另一个是 (-2, 0)
    // 太短：线上找不到
    #expect(throws: FixedValue.Failure.self) { try FixedValue.setLength(&t, id(t, "O"), id(t, "P"), value: "2") }
}

/// 中点、交点这类已经确定的点不改；两个端点都不能改就报错，画板不变
@Test func refusesDeterminedPoints() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0)\nC = (0, 4)\nD = (4, 4)\nM = midpoint(A, B)\nN = midpoint(C, D)\nmn = segment(M, N)")
    let before = s
    #expect(FixedValue.pointForLength(s, id(s, "M"), id(s, "N")) == nil)
    #expect(throws: FixedValue.Failure.self) { try FixedValue.setLength(&s, id(s, "M"), id(s, "N"), value: "3") }
    #expect(s == before)
}

/// 不能制造循环依赖：B 依赖 C 时，设 BC 的长度只能改 C 以外的点；都不行就报错
@Test func refusesCycles() throws {
    let s = try sketch("A = (0, 0)\nC = (3, 1)\nB = midpoint(A, C)")
    // 改 C 会让 C 依赖 B，而 B 依赖 C：不行；B 又是中点：也不行
    #expect(FixedValue.pointForLength(s, id(s, "B"), id(s, "C")) == nil)
}

@Test func unfixRestoresFreedom() throws {
    var s = try sketch(triangle)
    let helpersBefore = s.objects.filter(SmartSnap.isHelper).count
    try FixedValue.setAngle(&s, id(s, "B"), vertex: id(s, "A"), id(s, "C"), value: "60")
    let c = id(s, "C"), at = pos(s, "C")
    #expect(FixedValue.isFixed(s, c))
    FixedValue.unfix(&s, c)
    #expect(!FixedValue.isFixed(s, c))
    #expect(pos(s, "C").distance(to: at) < 1e-9)                       // 位置不变
    #expect(s[c]!.definition == .freePoint(x: at.x, y: at.y))
    #expect(s.objects.filter(SmartSnap.isHelper).count == helpersBefore)   // 辅助对象删干净
    #expect(s.isWellFormed)
}

/// 原来在线上的点：取消后回到那条线上，不是变成自由点
@Test func unfixKeepsOriginalTrack() throws {
    var s = try sketch("A = (0, 0)\nB = (6, 0)\nl = line(A, B)\nO = (2, 3)\nP = pointOnLine(l, 0.5)\nop = segment(O, P)")
    s[id(s, "O")]!.locked = true
    try FixedValue.setLength(&s, id(s, "O"), id(s, "P"), value: "5")
    FixedValue.unfix(&s, id(s, "P"))
    guard case .pointOnLine(let l, _) = s[id(s, "P")]!.definition else { Issue.record("P 应该回到 l 上"); return }
    #expect(l == id(s, "l"))
}

/// 角度可以引用滑块，拖滑块角度跟着变
@Test func angleFollowsSlider() throws {
    var s = try sketch("a = slider(40, 10, 170)\nA = (0, 0)\nB = (5, 0)\nC = (1, 3)")
    try FixedValue.setAngle(&s, id(s, "B"), vertex: id(s, "A"), id(s, "C"), value: "a")
    #expect(abs(angle(s, "B", "A", "C") - 40) < 1e-7)
    if case .slider(_, let lo, let hi, let st, let x, let y) = s[id(s, "a")]!.definition {
        s[id(s, "a")]!.definition = .slider(value: 75, min: lo, max: hi, step: st, x: x, y: y)
    }
    #expect(abs(angle(s, "B", "A", "C") - 75) < 1e-7)
}


/// 同一个点先定长度、再定角度（另一个端点锁住）：变成辅助圆和辅助射线的交点，两个条件都保持
@Test func twoConditionsOnOnePoint() throws {
    var s = try sketch(triangle)
    s[id(s, "B")]!.locked = true
    try FixedValue.setLength(&s, id(s, "A"), id(s, "C"), value: "3")
    let r = try FixedValue.setAngle(&s, id(s, "B"), vertex: id(s, "A"), id(s, "C"), value: "50")
    #expect(r.moved == id(s, "C"))
    guard case .intersection = s[id(s, "C")]!.definition else { Issue.record("C 应该是交点"); return }
    move(&s, "A", 1, -1)
    #expect(abs(pos(s, "A").distance(to: pos(s, "C")) - 3) < 1e-9)
    #expect(abs(angle(s, "B", "A", "C") - 50) < 1e-7)
}
