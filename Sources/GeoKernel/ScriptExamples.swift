import Foundation

extension ConstructionScript {
    /// 题目 → 写法。给 AI 照着学：先看懂条件，再决定哪几个点能随便拖，其余的怎么作出来（script_reference 的 examples）
    public static let examples: [(ask: String, script: String)] = [
        ("正方形 ABCD，E 在 AB 上，F 在 BC 上，CF=AE，过 F 作 FN⊥DE 于 N，交 BD 于 M", """
        A = point(0, 0)
        B = point(4, 0)
        square(A, B, C, D)
        E = pointOnLine(AB, 0.3)
        k = compass(C, A, E) [hidden]
        F = intersection(k, BC)
        DE = segment(D, E)
        BD = segment(B, D)
        N = foot(F, DE)
        FN = segment(F, N)
        M = intersection(FN, BD)
        r = angleMark(E, N, F)
        """),
        ("▱ABCD 中，对角线交于 O，AE⊥BC 于 E（锐角顶点 B 在左下）", """
        B = point(0, 0)
        C = point(5, 0)
        A = point(1.8, 3)
        parallelogram(A, B, C, D)
        AC = segment(A, C)
        BD = segment(B, D)
        O = intersection(AC, BD)
        E = foot(A, BC)
        AE = segment(A, E)
        r = angleMark(C, E, A)
        """),
        ("Rt△ABC，∠C=90°，CD⊥AB 于 D", """
        C = point(0, 0)
        B = point(4, 0)
        BC = segment(C, B)
        h = perpendicular(BC, C) [hidden]
        A = pointOnLine(h, 3)
        triangle(A, B, C)
        D = foot(C, AB)
        CD = segment(C, D)
        r1 = angleMark(B, C, A)
        r2 = angleMark(C, D, B)
        """),
        ("△ABC 中 AB=AC，∠BAC=40°，D 是 BC 中点", """
        A = point(0, 4)
        B = point(-1.5, 0)
        C = rotate(B, A, "40")
        triangle(A, B, C)
        D = midpoint(B, C)
        AD = segment(A, D)
        """),
        ("长方形 ABCD 沿 BE 折叠，点 C 落在 AD 上的 F 处（E 在 CD 上）", """
        B = point(0, 0)
        C = point(5, 0)
        rectangle(B, C, D, A, 3)
        k = circle(B, C) [hidden]
        F = intersection(k, DA)
        b = angleBisector(C, B, F) [hidden]
        E = intersection(b, CD)
        BE = segment(B, E) [dash=dashed]
        BF = segment(B, F)
        FE = segment(F, E)
        """),
        ("AB 是 ⊙O 的直径，C 在圆上，过 C 的切线交 AB 的延长线于 P", """
        O = point(0, 0)
        B = point(2, 0)
        c = circle(O, B)
        A = reflectPoint(B, O)
        AB = segment(A, B)
        C = pointOnCircle(c, 1.05)
        AC = segment(A, C)
        BC = segment(B, C)
        OC = segment(O, C)
        t = tangent(c, C) [hidden]
        l = line(A, B) [hidden]
        P = intersection(t, l)
        PC = segment(P, C)
        BP = segment(B, P)
        r = angleMark(O, C, P)
        """),
        ("抛物线 y=x²-2x-3 交 x 轴于 A、B，交 y 轴于 C，P 是第四象限抛物线上的动点", """
        ax = axes()
        f = function("x^2-2x-3", xMin=-2, xMax=4)
        A = functionPoint(f, zero, 0)
        B = functionPoint(f, zero, 1)
        C = pointOnCurve(f, 0)
        P = pointOnCurve(f, 2)
        BC = segment(B, C)
        PB = segment(P, B)
        PC = segment(P, C)
        """),
        ("方格纸（每格 1）上的格点三角形 ABC，把它绕点 C 逆时针转 90°", """
        gr = grid(0, 0, 10, 7)
        A = point(5, 5)
        B = point(8, 2)
        C = point(5, 2)
        triangle(A, B, C)
        A_1 = rotate(A, C, "90")
        B_1 = rotate(B, C, "90")
        s1 = segment(A_1, B_1) [color=red]
        s2 = segment(B_1, C) [color=red]
        s3 = segment(C, A_1) [color=red]
        """),
    ]

    public static var exampleText: String {
        "# 题目 → 写法\n先分清：哪两三个点可以随便拖（写坐标），其余的由它们作出来。\n\n" + examples.map { "题：\($0.ask)\n```\n\($0.script)\n```" }.joined(separator: "\n\n")
    }
}
