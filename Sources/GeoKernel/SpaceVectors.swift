import Foundation

/// 把方向向量化成最小的整数分量（分量比是有理数、分母不超过 12 时）；化不了返回 nil。
/// 符号约定：让最后一个非零分量为正。
public func neatDirection(_ v: Vec3) -> Vec3? {
    guard v.isFinite else { return nil }
    let len = v.length
    guard len > geoEpsilon else { return nil }
    let eps = 1e-9 * len
    var x = abs(v.x) <= eps ? 0 : v.x
    var y = abs(v.y) <= eps ? 0 : v.y
    var z = abs(v.z) <= eps ? 0 : v.z
    // 让最后一个非零分量为正
    let flip = z != 0 ? z < 0 : (y != 0 ? y < 0 : x < 0)
    if flip { x = -x; y = -y; z = -z }
    let scale = max(abs(x), max(abs(y), abs(z)))
    guard scale > geoEpsilon else { return nil }
    guard let rx = ExactValue.rational(x / scale, maxDen: 12, tol: 1e-6),
          let ry = ExactValue.rational(y / scale, maxDen: 12, tol: 1e-6),
          let rz = ExactValue.rational(z / scale, maxDen: 12, tol: 1e-6) else { return nil }

    func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? abs(a) : gcd(b, a % b) }
    func lcm(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : abs(a / gcd(a, b) * b) }

    let den = lcm(rx.q, lcm(ry.q, rz.q))
    guard den > 0 else { return nil }
    var ix = rx.p * (den / rx.q)
    var iy = ry.p * (den / ry.q)
    var iz = rz.p * (den / rz.q)
    let g = gcd(ix, gcd(iy, iz))
    guard g > 0 else { return nil }
    ix /= g; iy /= g; iz /= g
    let lastNeg = iz != 0 ? iz < 0 : (iy != 0 ? iy < 0 : ix < 0)
    if lastNeg { ix = -ix; iy = -iy; iz = -iz }
    let out = Vec3(Double(ix), Double(iy), Double(iz))
    guard out.length > 0 else { return nil }
    // 复核与原方向一致
    let target = Vec3(x, y, z).unit
    guard abs(out.unit.dot(target) - 1) < 1e-6 else { return nil }
    return out
}

/// 给界面显示用的空间向量公式与文字。
public enum SpaceVectors {
    private static func clean(_ v: Double) -> Double { abs(v) < 1e-10 ? 0 : v }

    private static func scalarLatex(_ v: Double) -> String {
        let x = clean(v)
        return ExactValue.latex(x) ?? AxesLayoutFormat.format(x, decimals: 3)
    }

    /// 把 ExactValue 生成的简单 LaTeX 转成纯文本（供非公式界面显示）
    private static func plainText(fromLatex s: String) -> String {
        var out = s
        while let r = out.range(of: "\\frac{") {
            let after = out[r.upperBound...]
            guard let aEnd = matchingBrace(in: after) else { break }
            let num = String(after[..<aEnd])
            let rest = after[out.index(after: aEnd)...]
            guard rest.first == "{", let bEnd = matchingBrace(in: rest.dropFirst()) else { break }
            let den = String(rest[rest.index(after: rest.startIndex)..<bEnd])
            out.replaceSubrange(r.lowerBound...bEnd, with: "\(num)/\(den)")
        }
        while let r = out.range(of: "\\sqrt{") {
            let after = out[r.upperBound...]
            guard let end = matchingBrace(in: after) else { break }
            let inner = String(after[..<end])
            out.replaceSubrange(r.lowerBound...end, with: "√\(inner)")
        }
        out = out.replacingOccurrences(of: "\\pi", with: "π")
        out = out.replacingOccurrences(of: "\\ln ", with: "ln ")
        out = out.replacingOccurrences(of: "^{2}", with: "²")
        out = out.replacingOccurrences(of: "^{3}", with: "³")
        out = out.replacingOccurrences(of: "^{-1}", with: "⁻¹")
        out = out.replacingOccurrences(of: "^{-2}", with: "⁻²")
        return out
    }

    private static func matchingBrace(in s: Substring) -> String.Index? {
        var depth = 0
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "{" { depth += 1 }
            else if c == "}" {
                if depth == 0 { return i }
                depth -= 1
            }
            i = s.index(after: i)
        }
        return nil
    }

    /// 坐标文字：例如 (1, 0, \frac{1}{2})、(\sqrt{3}, 0, 1)；认不出来保留 3 位小数。
    public static func coordinateText(_ v: Vec3, latex: Bool) -> String {
        let parts = [v.x, v.y, v.z].map { c -> String in
            let tex = scalarLatex(c)
            return latex ? tex : plainText(fromLatex: tex)
        }
        return "(\(parts.joined(separator: ", ")))"
    }

    private static func factorLatex(_ v: Double) -> String {
        let s = scalarLatex(v)
        let tail = s.dropFirst()
        if s.hasPrefix("-") || tail.contains("+") || tail.contains("-") { return "(\(s))" }
        return s
    }

    /// 数量积展开步骤（LaTeX）：例如 1\times 0+2\times 1+0\times 2=2，负数加括号。
    public static func dotSteps(_ a: Vec3, _ b: Vec3) -> String {
        let terms = [(a.x, b.x), (a.y, b.y), (a.z, b.z)].map { "\(factorLatex($0))\\times \(factorLatex($1))" }
        return terms.joined(separator: "+") + "=" + scalarLatex(a.dot(b))
    }

    /// 两个向量的夹角余弦；任一为零向量返回 nil。
    public static func cosine(_ a: Vec3, _ b: Vec3) -> Double? {
        guard a.isFinite, b.isFinite else { return nil }
        let denom = a.length * b.length
        guard denom > geoEpsilon else { return nil }
        return min(1, max(-1, a.dot(b) / denom))
    }

    private static func linearEquation(_ v: Vec3) -> String {
        let names = ["x", "y", "z"]
        let coeffs = [clean(v.x), clean(v.y), clean(v.z)]
        var out = ""
        for (c, name) in zip(coeffs, names) where c != 0 {
            let neg = c < 0
            let mag = abs(c)
            let magStr: String
            if abs(mag - 1) < 1e-10 {
                magStr = ""
            } else {
                let raw = scalarLatex(mag)
                magStr = (raw.dropFirst().contains("+") || raw.dropFirst().contains("-")) ? "(\(raw))" : raw
            }
            if out.isEmpty {
                out += (neg ? "-" : "") + magStr + name
            } else {
                out += (neg ? "-" : "+") + magStr + name
            }
        }
        return (out.isEmpty ? "0" : out) + "=0"
    }

    /// 由平面内两个不共线的方向向量求法向量及方程组（LaTeX）。
    public static func normalSteps(_ a: Vec3, _ b: Vec3) -> (equations: String, normal: Vec3)? {
        guard a.isFinite, b.isFinite, a.length > geoEpsilon, b.length > geoEpsilon else { return nil }
        let cross = a.cross(b)
        guard cross.length > geoEpsilon * a.length * b.length else { return nil }
        let normal: Vec3
        if let neat = neatDirection(cross) {
            normal = neat
        } else {
            var u = cross.unit
            let eps = 1e-9
            let flip = abs(u.z) > eps ? u.z < 0 : (abs(u.y) > eps ? u.y < 0 : u.x < 0)
            if flip { u = u * -1 }
            normal = u
        }
        let eq1 = linearEquation(a), eq2 = linearEquation(b)
        let equations = "\\left\\{\\begin{matrix}\(eq1)\\\\\(eq2)\\end{matrix}\\right."
        return (equations, normal)
    }
}
