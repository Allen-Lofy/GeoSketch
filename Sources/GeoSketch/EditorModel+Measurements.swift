import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 度量

    struct Measurement: Identifiable {
        let id = UUID()
        let title: String
        let value: Double
        let unit: String
        /// 添加到画布时使用的动态文本
        let text: String
        /// 非数值的测量结果（例如截面形状）
        var display: String? = nil
        /// 推导出的精确值（LaTeX），优先于从小数猜的
        var symbolic: String? = nil

        /// 精确值（分数、e²、π/4、√2…）的 LaTeX；认不出来、或本来就是整数时为 nil。角度只认分数。
        var exact: String? {
            guard display == nil, value.isFinite, abs(value - value.rounded()) > 1e-9 else { return nil }
            return symbolic ?? ExactValue.latex(value, rationalOnly: unit == "°")
        }
    }

    /// 函数图像 y = f(x) 的导函数（符号求导，已化简）
    func derivative(of id: UUID) -> Result<Expr, Symbolic.DerivativeError> {
        guard case .function(let src, _, _)? = sketch[id]?.definition else {
            return .failure(.init(description: "只有 y = f(x) 的函数图像能求导"))
        }
        do {
            return .success(try Symbolic.derivative(try ExprParser.parse(src), known: Set(sketch.objects.map(\.name))))
        } catch let e as Symbolic.DerivativeError {
            return .failure(e)
        } catch {
            return .failure(.init(description: "表达式无法解析"))
        }
    }

    /// 作出导函数的图像，标注 f'(x) = …
    func createDerivative(of id: UUID) {
        guard let obj = sketch[id], case .function(_, let lo, let hi) = obj.definition else { return }
        switch derivative(of: id) {
        case .failure(let e):
            status.message = e.description
        case .success(let d):
            var newId: UUID?
            let label = "\(obj.name)'(x)=" + d.latex
            perform("作导函数") { s in
                newId = s.add(.function(expr: d.latex, xMin: lo, xMax: hi),
                              style: Style(color: RGBA(0.92, 0.47, 0.12), lineWidth: 2),
                              label: LabelSpec(text: label, visible: true, offset: Vec2(6, 6), fontSize: 16))
            }
            if let newId { selection = [newId] }
            status.message = "已作出 \(obj.name)'(x) 的图像"
        }
    }

    func measurements(for obj: GeoObject) -> [Measurement] {
        let ctx = evalContext
        func formatValue(_ value: Double) -> String { AxesLayoutFormat.format(value, decimals: 3) }
        func n(_ id: UUID) -> String { sketch[id]?.name ?? "?" }
        func m(_ title: String, _ expr: String, unit: String = "", text: String) -> Measurement? {
            guard let e = try? ExprParser.parse(expr), let v = try? e.evaluate(ctx), v.isFinite else { return nil }
            return Measurement(title: title, value: v, unit: unit, text: text)
        }
        func fixed(_ title: String, _ v: Double, _ text: String) -> Measurement {
            // 能识别成精确值（1/3、e²−1、π/4…）就写精确值
            Measurement(title: title, value: v, unit: "", text: text + "=" + (ExactValue.latex(v) ?? formatValue(v)))
        }
        let sp = space
        switch obj.definition {
        case .lineThrough(let a, let b, .vector):
            let v = "\\overrightarrow{\(n(a))\(n(b))}"
            var out = [m("模长", "len(\(n(a)),\(n(b)))", text: "|\(v)|={{len(\(n(a)),\(n(b)))}}")].compactMap { $0 }
            if let pa = geometry[a]?.asPoint, let pb = geometry[b]?.asPoint {
                let d = pb - pa
                out.append(Measurement(title: "坐标", value: .nan, unit: "",
                                       text: "\(v)=({{x(\(n(b)))-x(\(n(a)))}},{{y(\(n(b)))-y(\(n(a)))}})",
                                       display: "(\(formatValue(d.x)), \(formatValue(d.y)))"))
            }
            return out
        case .lineThrough(let a, let b, .segment):
            var out = [m("长度", "len(\(n(a)),\(n(b)))", text: "|\(n(a))\(n(b))|={{len(\(n(a)),\(n(b)))}}")].compactMap { $0 }
            if let pa = sp[a], let pb = sp[b], pa.solid == pb.solid {
                out.insert(contentsOf: [m("空间长度", "len3d(\(n(a)),\(n(b)))", text: "|\(n(a))\(n(b))|={{len3d(\(n(a)),\(n(b)))}}")].compactMap { $0 }, at: 0)
                out = out.map { $0.title == "长度" ? Measurement(title: "图上长度", value: $0.value, unit: "", text: $0.text) : $0 }
            }
            return out
        case .tangent:
            guard let l = geometry[obj.id]?.asLine else { return [] }
            var out: [Measurement] = []
            let d = l.direction
            if abs(d.x) > 1e-12 * d.length {
                let k = d.y / d.x, b = l.p.y - k * l.p.x
                out += [m("斜率 k", "slope(\(obj.name))", text: "k={{slope(\(obj.name)):3}}")].compactMap { $0 }
                let kx = abs(k) < 1e-9 ? "" : (abs(k - 1) < 1e-9 ? "" : abs(k + 1) < 1e-9 ? "-" : formatValue(k)) + "x"
                var eq = "y=" + kx
                if kx.isEmpty { eq += formatValue(b) } else if abs(b) > 1e-9 { eq += (b > 0 ? "+" : "") + formatValue(b) }
                out.append(Measurement(title: "切线方程", value: .nan, unit: "", text: eq, display: eq))
            } else {
                out.append(Measurement(title: "切线方程", value: .nan, unit: "", text: "x=" + formatValue(l.p.x), display: "x=" + formatValue(l.p.x)))
            }
            out.append(Measurement(title: "切点", value: .nan, unit: "", text: "(\(formatValue(l.p.x)),\(formatValue(l.p.y)))",
                                   display: "(\(formatValue(l.p.x)), \(formatValue(l.p.y)))"))
            return out
        case .region(let u, let l, let sa, let sb):
            let vars = evalContext.variables(for: [sa, sb] + [u, l].compactMap { $0.flatMap { sketch[$0]?.definition.expressions } }.flatMap { $0 })
            func num(_ s: String) -> Double? { (try? ExprParser.parse(s)).flatMap { try? $0.evaluate(EvalContext(variables: vars)) } }
            guard let a = num(sa), let b = num(sb), let r = regionIntegrals(upper: u, lower: l, a: a, b: b) else { return [] }
            let fu = n(u), fl = l.map(n)
            let integrand = fl.map { "(\(fu)(x)-\($0)(x))" } ?? "\(fu)(x)"
            /// 上下限按输入原样写成 LaTeX（\sqrt{7}、e、\pi、\frac{\pi}{2}）；用了滑块变量时写数值，
            /// 因为这条标注的积分值是添加时算好的，写成变量名会和滑块变化后的值对不上
            func limit(_ src: String, _ v: Double) -> String {
                if let e = try? ExprParser.parse(src), e.variableNames.isEmpty { return e.latex }
                return formatValue(v)
            }
            let lim = "_{\(limit(sa, a))}^{\(limit(sb, b))}"
            var integral = fixed("定积分", r.signed, "\\int\(lim)\(integrand)\\,dx")
            // 求得出原函数就给精确值
            if !changingContinuously, case .function(let su, _, _)? = sketch[u]?.definition {
                var sl: String?? = .some(nil)
                if let l { if case .function(let e, _, _)? = sketch[l]?.definition { sl = .some(e) } else { sl = nil } }
                if let sl, let ex = CASExact.integral(upper: su, lower: sl, a: sa, b: sb, variables: vars, value: r.signed) {
                    integral = Measurement(title: "定积分", value: r.signed, unit: "", text: "\\int\(lim)\(integrand)\\,dx=" + ex, symbolic: ex)
                }
            }
            return [integral, fixed("面积", r.area, "S")]
        case .ellipse, .hyperbola, .parabola, .conicEquation:
            guard case .conic(let k)? = geometry[obj.id] else { return [] }
            if k.kind == .parabola {
                return [fixed("焦准距 p", 2 * k.a, "p"), fixed("离心率 e", 1, "e")]
            }
            return [fixed("a", k.a, "a"), fixed("b", k.b, "b"), fixed("c", k.c, "c"), fixed("离心率 e", k.eccentricity, "e")]
        case .arc(_, _, _, let sector):
            guard case .arc(let a)? = geometry[obj.id] else { return [] }
            var out = [fixed("半径", a.radius, "r"), fixed("弧长", a.length, "l"),
                       Measurement(title: "圆心角", value: a.sweep * 180 / .pi, unit: "°",
                                   text: "\\alpha=" + AxesLayoutFormat.format(a.sweep * 180 / .pi, decimals: 1) + "^\\circ")]
            if sector { out.append(fixed("扇形面积", a.sectorArea, "S")) }
            return out
        case .section(let a, let b, let c):
            guard let pa = sp[a], let pb = sp[b], let pc = sp[c],
                  case .solid(let spec)? = sketch[pa.solid]?.definition,
                  let sec = SolidBuilder.section(spec, plane: pa.p, pb.p, pc.p) else { return [] }
            var cr = Vec3(0, 0, 0)
            for i in sec.points.indices { cr = cr + sec.points[i].cross(sec.points[(i + 1) % sec.points.count]) }
            var per = 0.0
            for i in sec.points.indices { per += sec.points[i].distance(to: sec.points[(i + 1) % sec.points.count]) }
            var out = [fixed("截面面积（空间）", cr.length / 2, "S"), fixed("截面周长（空间）", per, "C")]
            if let shape = SolidBuilder.sectionShape(spec, plane: pa.p, pb.p, pc.p) {
                out.append(Measurement(title: "截面形状", value: .nan, unit: "", text: "截面形状：\(shape)", display: shape))
            }
            return out
        case .circle, .circle3, .circleRadius, .incircle, .compassCircle:
            let c = obj.name
            return [
                m("半径", "radius(\(c))", text: "r={{radius(\(c))}}"),
                m("周长", "perimeter(\(c))", text: "C={{perimeter(\(c))}}"),
                m("面积", "area(\(c))", text: "S={{area(\(c))}}"),
            ].compactMap { $0 }
        case .fillArea, .fillRegion:
            guard var a = m("面积", "area(\(obj.name))", text: "S={{area(\(obj.name))}}") else { return [] }
            // 填充工具：边界只有直线和圆时面积是精确算的，可以认 2π/3 − √3/2 这样两个无理数的形式
            // （候选多，拖动、播放动画时不认）
            if !changingContinuously, case .fill(let f)? = geometry[obj.id], f.exactArea != nil { a.symbolic = ExactValue.latexPiRoot(a.value) }
            return [a]
        case .polygon(let pts):
            let label = pts.map(n).joined()
            return [
                m("周长", "perimeter(\(obj.name))", text: "C_{\(label)}={{perimeter(\(obj.name))}}"),
                m("面积", "area(\(obj.name))", text: "S_{\(label)}={{area(\(obj.name))}}"),
            ].compactMap { $0 }
        case .angleMark(let a, let v, let c, _):
            if sp[a] != nil, sp[v] != nil, sp[c] != nil {
                return [m("空间角度", "angle3d(\(n(a)),\(n(v)),\(n(c)))", unit: "°",
                          text: "\\angle \(n(a))\(n(v))\(n(c))={{angle3d(\(n(a)),\(n(v)),\(n(c))):1}}^\\circ"),
                        m("图上角度", "angle(\(n(a)),\(n(v)),\(n(c)))", unit: "°",
                          text: "{{angle(\(n(a)),\(n(v)),\(n(c)))}}^\\circ")].compactMap { $0 }
            }
            return [m("角度", "angle(\(n(a)),\(n(v)),\(n(c)))", unit: "°",
                      text: "\\angle \(n(a))\(n(v))\(n(c))={{angle(\(n(a)),\(n(v)),\(n(c)))}}^\\circ")].compactMap { $0 }
        default:
            if obj.kind == .point {
                var out = [
                    m("x", "x(\(obj.name))", text: "\(obj.name)\\left({{x(\(obj.name))}},{{y(\(obj.name))}}\\right)"),
                    m("y", "y(\(obj.name))", text: "\(obj.name)\\left({{x(\(obj.name))}},{{y(\(obj.name))}}\\right)"),
                ].compactMap { $0 }
                // 函数的零点、极值点：解方程得出精确值
                if !changingContinuously, case .functionPoint(let c, let kind, _) = obj.definition, case .function(let src, _, _)? = sketch[c]?.definition,
                   let p = geometry[obj.id]?.asPoint,
                   let ex = CASExact.functionPoint(expr: src, variables: evalContext.variables(for: [src]), kind: kind, near: p.x) {
                    out = out.map { var m = $0; m.symbolic = m.title == "x" ? ex.x : ex.y ?? m.symbolic; return m }
                }
                return out
            }
            return []
        }
    }

    /// 两个点之间的距离（选中恰好两个点时）
    var twoPointDistance: Measurement? {
        let pts = selectedObjects.filter { $0.kind == .point }
        guard selection.count == 2, pts.count == 2 else { return nil }
        let (a, b) = (pts[0].name, pts[1].name)
        guard let e = try? ExprParser.parse("len(\(a),\(b))"), let v = try? e.evaluate(evalContext) else { return nil }
        return Measurement(title: "距离 \(a)\(b)", value: v, unit: "", text: "|\(a)\(b)|={{len(\(a),\(b))}}")
    }

    /// 把度量结果作为动态文本放到对象旁边
    func addMeasurementText(_ m: Measurement, near obj: GeoObject?) {
        let vp = viewport
        var w = vp.toWorld(CGPoint(x: vp.size.width / 2, y: vp.size.height / 2))
        if let obj, let geo = geometry[obj.id], let a = SketchRenderer.labelAnchor(geo, vp) {
            w = vp.toWorld(CGPoint(x: a.x + 14, y: a.y - 30))
        }
        var newId: UUID?
        perform("添加度量") { s in
            newId = s.add(.text(x: w.x, y: w.y), label: LabelSpec(text: m.text, offset: .zero, fontSize: 16))
        }
        if let newId { selection = [newId] }
    }

    /// 角标记：显示 / 隐藏角度数值
    func setAngleValueShown(_ id: UUID, _ shown: Bool) {
        guard let text = angleValueLabel(id) else { return }
        edit([id], action: shown ? "显示角度" : "隐藏角度") { o in
            if shown { o.label.text = text }
            o.label.visible = shown
        }
    }

    /// 角标记的度数标注；不是角标记时为 nil
    func angleValueLabel(_ id: UUID) -> String? {
        guard case .angleMark(let a, let v, let c, _)? = sketch[id]?.definition else { return nil }
        let n = { (x: UUID) in self.sketch[x]?.name ?? "?" }
        return "{{angle(\(n(a)),\(n(v)),\(n(c))):0}}^\\circ"
    }
}
