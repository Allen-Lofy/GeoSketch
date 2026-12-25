import SwiftUI

extension Tool {
    /// 向量的箭头：细长、尾部内收，线画到箭头根部为止（画到尖上会露出线头）
    static func drawArrow(_ ctx: inout GraphicsContext, from a: CGPoint, to b: CGPoint, _ w: CGFloat, head k: CGFloat = 1, dash: Bool = false) {
        let l = hypot(b.x - a.x, b.y - a.y), u = CGPoint(x: (b.x - a.x) / l, y: (b.y - a.y) / l)
        let len = w * 0.4 * k, half = w * 0.155 * k, notch = len * 0.76
        func at(_ back: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: b.x - u.x * back - u.y * side, y: b.y - u.y * back + u.x * side) }
        var shaft = Path(); shaft.move(to: a); shaft.addLine(to: at(notch, 0))
        ctx.stroke(shaft, with: .foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, dash: dash ? [2.5, 2] : []))
        var head = Path(); head.addLines([b, at(len, half), at(notch, 0), at(len, -half)]); head.closeSubpath()
        ctx.fill(head, with: .foreground)
    }

    /// 用路径画的工具图标
    func drawIcon(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        let shading = GraphicsContext.Shading.foreground
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
        func line(_ a: CGPoint, _ b: CGPoint, dash: Bool = false) {
            var p = Path(); p.move(to: a); p.addLine(to: b)
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dash ? [2.5, 2] : []))
        }
        func dot(_ c: CGPoint, _ r: CGFloat = 2.6) {
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: shading)
        }
        func circle(_ c: CGPoint, _ r: CGFloat) {
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: shading, lineWidth: 1.5)
        }

        switch self {
        case .point:
            dot(P(0.5, 0.5), 4)
        case .segment:
            line(P(0.15, 0.85), P(0.85, 0.15)); dot(P(0.15, 0.85)); dot(P(0.85, 0.15))
        case .line:
            line(P(0, 1), P(1, 0)); dot(P(0.3, 0.7)); dot(P(0.7, 0.3))
        case .ray:
            line(P(0.15, 0.85), P(1, 0)); dot(P(0.15, 0.85)); dot(P(0.6, 0.4))
        case .circle:
            circle(P(0.5, 0.5), w * 0.4); dot(P(0.5, 0.5)); dot(P(0.5 + 0.283, 0.5 - 0.283))
        case .circle3:
            circle(P(0.5, 0.5), w * 0.4); dot(P(0.1, 0.5)); dot(P(0.7, 0.15)); dot(P(0.7, 0.85))
        case .triangleCenters:
            var p = Path()
            p.addLines([P(0.08, 0.88), P(0.92, 0.88), P(0.4, 0.1)]); p.closeSubpath()
            ctx.stroke(p, with: shading, lineWidth: 1.5)
            line(P(0.08, 0.88), P(0.66, 0.49), dash: true)
            line(P(0.92, 0.88), P(0.24, 0.49), dash: true)
            line(P(0.4, 0.1), P(0.5, 0.88), dash: true)
            dot(P(0.47, 0.62), 3)
        case .angleWithSize:
            line(P(0.08, 0.88), P(0.95, 0.88)); line(P(0.08, 0.88), P(0.55, 0.12))
            var arc = Path()
            arc.addArc(center: P(0.08, 0.88), radius: w * 0.4, startAngle: .degrees(0), endAngle: .degrees(-58), clockwise: true)
            ctx.stroke(arc, with: shading, lineWidth: 1.5)
            ctx.draw(Text("θ").font(.system(size: 8, weight: .semibold, design: .serif)).italic(), at: P(0.68, 0.62))
        case .compass:
            line(P(0.5, 0.08), P(0.2, 0.9)); line(P(0.5, 0.08), P(0.8, 0.9))
            dot(P(0.5, 0.08), 2.6)
            var arc = Path()
            arc.addArc(center: P(0.2, 0.9), radius: w * 0.6, startAngle: .degrees(-50), endAngle: .degrees(-5), clockwise: false)
            ctx.stroke(arc, with: shading, style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2]))
        case .functionPoints:
            var c = Path()
            c.move(to: P(0.05, 0.1))
            c.addCurve(to: P(0.95, 0.1), control1: P(0.35, 1.25), control2: P(0.65, 1.25))
            ctx.stroke(c, with: shading, lineWidth: 1.5)
            line(P(0, 0.62), P(1, 0.62), dash: true)
            dot(P(0.5, 0.94)); dot(P(0.215, 0.62)); dot(P(0.785, 0.62))
        case .fill:
            // 圆被弦切出的弓形涂上颜色
            let c = P(0.5, 0.5), r = w * 0.42, y0 = 0.14 * w, a0 = asin(y0 / r)
            var bow = Path()
            for k in 0...24 {
                let t = a0 + (.pi - 2 * a0) * Double(k) / 24
                let q = CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t))
                if k == 0 { bow.move(to: q) } else { bow.addLine(to: q) }
            }
            bow.closeSubpath()
            ctx.fill(bow, with: .color(.primary.opacity(0.35)))
            circle(c, r)
            line(CGPoint(x: c.x - r * cos(a0), y: c.y + y0), CGPoint(x: c.x + r * cos(a0), y: c.y + y0))
        case .region:
            var c = Path()
            c.move(to: P(0.08, 0.88)); c.addLine(to: P(0.08, 0.55))
            c.addCurve(to: P(0.92, 0.12), control1: P(0.4, 0.55), control2: P(0.7, 0.4))
            c.addLine(to: P(0.92, 0.88)); c.closeSubpath()
            ctx.fill(c, with: .color(.primary.opacity(0.25)))
            var top = Path()
            top.move(to: P(0.02, 0.6)); top.addCurve(to: P(0.98, 0.05), control1: P(0.4, 0.55), control2: P(0.7, 0.4))
            ctx.stroke(top, with: shading, lineWidth: 1.5)
            line(P(0, 0.88), P(1, 0.88))
        case .vector:
            Self.drawArrow(&ctx, from: P(0.12, 0.88), to: P(0.94, 0.06), w)
            dot(P(0.12, 0.88), 2.1)
        case .vectorAt:
            Self.drawArrow(&ctx, from: P(0.06, 0.62), to: P(0.64, 0.04), w, head: 0.85)
            dot(P(0.06, 0.62), 2.1)
            Self.drawArrow(&ctx, from: P(0.38, 0.94), to: P(0.96, 0.36), w, head: 0.85, dash: true)
            dot(P(0.38, 0.94), 2.1)
        case .circleRadius:
            circle(P(0.5, 0.5), w * 0.4); dot(P(0.5, 0.5))
            line(P(0.5, 0.5), P(0.9, 0.5))
            ctx.draw(Text("r").font(.system(size: 8, weight: .semibold, design: .serif)).italic(), at: P(0.7, 0.36))
        case .fixedSegment:
            line(P(0.12, 0.72), P(0.88, 0.72)); dot(P(0.12, 0.72)); dot(P(0.88, 0.72))
            line(P(0.12, 0.3), P(0.88, 0.3))
            line(P(0.12, 0.18), P(0.12, 0.42)); line(P(0.88, 0.18), P(0.88, 0.42))
        case .regularPolygon:
            var p = Path()
            let pts = (0..<6).map { i -> CGPoint in
                let a = Double(i) * .pi / 3 + .pi / 6
                return P(0.5 + 0.42 * cos(a), 0.5 + 0.42 * sin(a))
            }
            p.addLines(pts); p.closeSubpath()
            ctx.fill(p, with: .color(.primary.opacity(0.15)))
            ctx.stroke(p, with: shading, lineWidth: 1.5)
            dot(pts[1]); dot(pts[2])
        case .polygon:
            var p = Path()
            p.addLines([P(0.12, 0.85), P(0.88, 0.85), P(0.6, 0.15)]); p.closeSubpath()
            ctx.fill(p, with: .color(.primary.opacity(0.15)))
            ctx.stroke(p, with: shading, lineWidth: 1.5)
        case .midpoint:
            line(P(0.1, 0.8), P(0.9, 0.2)); dot(P(0.1, 0.8), 2); dot(P(0.9, 0.2), 2); dot(P(0.5, 0.5), 3.5)
        case .trim:
            // 张开的剪刀：两个指环，刀刃在中间交叉
            circle(P(0.24, 0.79), w * 0.145); circle(P(0.76, 0.79), w * 0.145)
            line(P(0.325, 0.67), P(0.72, 0.06)); line(P(0.675, 0.67), P(0.28, 0.06))
            dot(P(0.5, 0.4), 1.3)
        case .harmonic:
            // 直线上四点 A C B D，(A, B; C, D) = −1
            line(P(0.04, 0.62), P(0.96, 0.62))
            dot(P(0.1, 0.62), 2.6); dot(P(0.38, 0.62), 2.6); dot(P(0.56, 0.62), 2.6); dot(P(0.9, 0.62), 3.4)
            var arc = Path(); arc.move(to: P(0.38, 0.5)); arc.addQuadCurve(to: P(0.9, 0.5), control: P(0.64, 0.12))
            ctx.stroke(arc, with: shading, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        case .divide:
            line(P(0.05, 0.8), P(0.95, 0.2))
            for k in 0...4 { dot(P(0.05 + 0.225 * Double(k), 0.8 - 0.15 * Double(k)), k == 0 || k == 4 ? 1.8 : 2.8) }
        case .intersection:
            line(P(0.05, 0.85), P(0.95, 0.15)); line(P(0.05, 0.15), P(0.95, 0.85)); dot(P(0.5, 0.5), 3.2)
        case .perpendicular:
            line(P(0.05, 0.8), P(0.95, 0.8)); line(P(0.5, 0.8), P(0.5, 0.05))
            var sq = Path(); sq.addLines([P(0.5, 0.62), P(0.68, 0.62), P(0.68, 0.8)])
            ctx.stroke(sq, with: shading, lineWidth: 1)
        case .parallel:
            line(P(0.05, 0.7), P(0.8, 0.95)); line(P(0.2, 0.05), P(0.95, 0.3))
        case .perpBisector:
            line(P(0.1, 0.75), P(0.9, 0.75)); dot(P(0.1, 0.75), 2); dot(P(0.9, 0.75), 2)
            line(P(0.5, 1), P(0.5, 0.05), dash: true)
        case .angleBisector:
            line(P(0.1, 0.85), P(0.95, 0.85)); line(P(0.1, 0.85), P(0.6, 0.05))
            line(P(0.1, 0.85), P(0.95, 0.35), dash: true)
        case .tangent:
            circle(P(0.42, 0.62), w * 0.3)
            line(P(0.25, 0.12), P(1.0, 0.75))
            dot(P(0.61, 0.39), 2.6)
        case .angleMark:
            line(P(0.08, 0.88), P(0.95, 0.88)); line(P(0.08, 0.88), P(0.62, 0.1))
            var arc = Path()
            arc.addArc(center: P(0.08, 0.88), radius: w * 0.42, startAngle: .degrees(0), endAngle: .degrees(-55), clockwise: true)
            ctx.stroke(arc, with: shading, lineWidth: 1.5)
        case .function:
            var p = Path()
            p.move(to: P(0.05, 0.1))
            p.addQuadCurve(to: P(0.95, 0.1), control: P(0.5, 1.7))
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        case .plugin(let id): PluginRegistry.icon(id).draw(&ctx, size)
        case .custom:
            // 拼图块
            var p = Path()
            p.move(to: P(0.08, 0.3)); p.addLine(to: P(0.32, 0.3))
            p.addCurve(to: P(0.56, 0.3), control1: P(0.2, 0.0), control2: P(0.68, 0.0))
            p.addLine(to: P(0.76, 0.3)); p.addLine(to: P(0.76, 0.5))
            p.addCurve(to: P(0.76, 0.74), control1: P(1.06, 0.38), control2: P(1.06, 0.86))
            p.addLine(to: P(0.76, 0.96)); p.addLine(to: P(0.08, 0.96)); p.closeSubpath()
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        case .grid:
            for t in [0.08, 0.36, 0.64, 0.92] { line(P(t, 0.08), P(t, 0.92)); line(P(0.08, t), P(0.92, t)) }
        case .frame:
            line(P(0.04, 0.62), P(0.96, 0.62)); line(P(0.36, 0.96), P(0.36, 0.04))
            line(P(0.84, 0.51), P(0.96, 0.62)); line(P(0.84, 0.73), P(0.96, 0.62))
            line(P(0.25, 0.16), P(0.36, 0.04)); line(P(0.47, 0.16), P(0.36, 0.04))
            line(P(0.6, 0.52), P(0.6, 0.62)); line(P(0.36, 0.36), P(0.46, 0.36))
        case .solid:
            // 立方体（斜二测）
            let a = P(0.08, 0.95), b = P(0.68, 0.95), c = P(0.68, 0.35), d = P(0.08, 0.35)
            let o = CGPoint(x: w * 0.27, y: -h * 0.27)
            func sh(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + o.x, y: p.y + o.y) }
            var p = Path()
            p.addLines([a, b, c, d, a]); p.move(to: d); p.addLine(to: sh(d)); p.addLine(to: sh(c)); p.addLine(to: c)
            p.move(to: sh(c)); p.addLine(to: sh(b)); p.addLine(to: b)
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
            line(a, sh(a), dash: true); line(sh(a), sh(d), dash: true); line(sh(a), sh(b), dash: true)
        case .arc:
            var p = Path()
            p.addArc(center: P(0.2, 0.85), radius: w * 0.7, startAngle: .degrees(0), endAngle: .degrees(-75), clockwise: true)
            ctx.stroke(p, with: shading, lineWidth: 1.6)
            line(P(0.2, 0.85), P(0.9, 0.85), dash: true); dot(P(0.2, 0.85), 2.2)
        case .ellipse:
            ctx.stroke(Path(ellipseIn: CGRect(x: 0.04 * w, y: 0.22 * h, width: 0.92 * w, height: 0.56 * h)), with: shading, lineWidth: 1.5)
            dot(P(0.3, 0.5), 1.8); dot(P(0.7, 0.5), 1.8)
        case .hyperbola:
            var p = Path()
            p.move(to: P(0.05, 0.05)); p.addQuadCurve(to: P(0.05, 0.95), control: P(0.55, 0.5))
            p.move(to: P(0.95, 0.05)); p.addQuadCurve(to: P(0.95, 0.95), control: P(0.45, 0.5))
            ctx.stroke(p, with: shading, lineWidth: 1.5)
        case .parabola:
            var p = Path()
            p.move(to: P(0.95, 0.08)); p.addQuadCurve(to: P(0.95, 0.92), control: P(-0.1, 0.5))
            ctx.stroke(p, with: shading, lineWidth: 1.5)
            dot(P(0.55, 0.5), 1.8)
            line(P(0.08, 0.05), P(0.08, 0.95), dash: true)
        case .freeTransform:
            // 带把手的框，右下角一条斜向的双箭头
            line(P(0.26, 0.14), P(0.74, 0.14)); line(P(0.26, 0.86), P(0.74, 0.86))
            line(P(0.14, 0.26), P(0.14, 0.74)); line(P(0.86, 0.26), P(0.86, 0.74))
            for (x, y) in [(0.14, 0.14), (0.86, 0.14), (0.14, 0.86), (0.86, 0.86)] {
                let k = w * 0.1
                var box = Path()
                box.addLines([CGPoint(x: x * w - k, y: y * h - k), CGPoint(x: x * w + k, y: y * h - k), CGPoint(x: x * w + k, y: y * h + k), CGPoint(x: x * w - k, y: y * h + k)])
                box.closeSubpath()
                ctx.stroke(box, with: shading, lineWidth: 1.4)
            }
            line(P(0.36, 0.64), P(0.64, 0.36))
            var tips = Path()
            tips.addLines([P(0.48, 0.36), P(0.64, 0.36), P(0.64, 0.52)])
            tips.move(to: P(0.36, 0.48)); tips.addLine(to: P(0.36, 0.64)); tips.addLine(to: P(0.52, 0.64))
            ctx.stroke(tips, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        case .translate:
            var t = Path(); t.addLines([P(0.05, 0.9), P(0.4, 0.9), P(0.2, 0.55)]); t.closeSubpath()
            ctx.stroke(t, with: shading, lineWidth: 1.2)
            var t2 = Path(); t2.addLines([P(0.55, 0.45), P(0.9, 0.45), P(0.7, 0.1)]); t2.closeSubpath()
            ctx.stroke(t2, with: shading, lineWidth: 1.5)
            line(P(0.3, 0.7), P(0.62, 0.35), dash: true)
        case .rotate:
            var arc = Path()
            arc.addArc(center: P(0.5, 0.55), radius: w * 0.36, startAngle: .degrees(200), endAngle: .degrees(-20), clockwise: false)
            ctx.stroke(arc, with: shading, lineWidth: 1.5)
            var head = Path(); head.addLines([P(0.78, 0.62), P(0.86, 0.43), P(0.95, 0.66)])
            ctx.stroke(head, with: shading, lineWidth: 1.5)
            dot(P(0.5, 0.55), 2.2)
        case .reflect:
            line(P(0.5, 0.02), P(0.5, 0.98), dash: true)
            var t = Path(); t.addLines([P(0.08, 0.8), P(0.38, 0.8), P(0.38, 0.25)]); t.closeSubpath()
            ctx.stroke(t, with: shading, lineWidth: 1.4)
            var t2 = Path(); t2.addLines([P(0.92, 0.8), P(0.62, 0.8), P(0.62, 0.25)]); t2.closeSubpath()
            ctx.stroke(t2, with: shading, lineWidth: 1.4)
        case .centralSymmetry:
            var t = Path(); t.addLines([P(0.05, 0.95), P(0.4, 0.95), P(0.1, 0.6)]); t.closeSubpath()
            ctx.stroke(t, with: shading, lineWidth: 1.3)
            var t2 = Path(); t2.addLines([P(0.95, 0.05), P(0.6, 0.05), P(0.9, 0.4)]); t2.closeSubpath()
            ctx.stroke(t2, with: shading, lineWidth: 1.3)
            dot(P(0.5, 0.5), 2.4)
        case .dilate:
            var t = Path(); t.addLines([P(0.35, 0.75), P(0.55, 0.75), P(0.45, 0.55)]); t.closeSubpath()
            ctx.stroke(t, with: shading, lineWidth: 1.3)
            var t2 = Path(); t2.addLines([P(0.25, 0.95), P(0.95, 0.95), P(0.6, 0.25)]); t2.closeSubpath()
            ctx.stroke(t2, with: shading, lineWidth: 1.4)
            dot(P(0.05, 0.4), 2); line(P(0.05, 0.4), P(0.6, 0.25), dash: true)
        case .invert:
            // 圆里圆外的一对反演点
            ctx.stroke(Path(ellipseIn: CGRect(x: 0.02 * w, y: 0.3 * h, width: 0.66 * w, height: 0.66 * h)), with: shading, lineWidth: 1.4)
            line(P(0.35, 0.63), P(0.95, 0.1), dash: true)
            dot(P(0.35, 0.63), 1.6); dot(P(0.52, 0.48), 2.3); dot(P(0.92, 0.13), 2.3)
        case .matrix:
            // 方括号里的二阶矩阵
            var b = Path()
            b.addLines([P(0.24, 0.06), P(0.06, 0.06), P(0.06, 0.94), P(0.24, 0.94)])
            b.addLines([P(0.76, 0.06), P(0.94, 0.06), P(0.94, 0.94), P(0.76, 0.94)])
            ctx.stroke(b, with: shading, lineWidth: 1.5)
            for x in [0.34, 0.66] { for y in [0.31, 0.69] { dot(P(x, y), 2) } }
        case .iterate:
            // 逐层内接正方形：直观表现迭代
            var s1 = Path(); s1.addLines([P(0.10, 0.10), P(0.90, 0.10), P(0.90, 0.90), P(0.10, 0.90)]); s1.closeSubpath()
            ctx.stroke(s1, with: shading, lineWidth: 1.4)
            var s2 = Path(); s2.addLines([P(0.50, 0.10), P(0.90, 0.50), P(0.50, 0.90), P(0.10, 0.50)]); s2.closeSubpath()
            ctx.stroke(s2, with: shading, lineWidth: 1.2)
            var s3 = Path(); s3.addLines([P(0.30, 0.30), P(0.70, 0.30), P(0.70, 0.70), P(0.30, 0.70)]); s3.closeSubpath()
            ctx.stroke(s3, with: shading, lineWidth: 1.0)
        case .slider:
            line(P(0.05, 0.6), P(0.95, 0.6))
            ctx.fill(Path(ellipseIn: CGRect(x: 0.5 * w, y: 0.6 * h - 4.5, width: 9, height: 9)), with: shading)
            ctx.draw(Text("a").font(.system(size: 9, design: .serif)).italic(), at: P(0.2, 0.28))
        case .locus:
            var p = Path()
            p.move(to: P(0.05, 0.7))
            p.addCurve(to: P(0.95, 0.4), control1: P(0.3, 0.0), control2: P(0.6, 1.1))
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 1.5, dash: [2, 1.5]))
            dot(P(0.62, 0.55), 2.6)
        case .section:
            let a = P(0.08, 0.95), b = P(0.68, 0.95), c = P(0.68, 0.35), d = P(0.08, 0.35)
            let o = CGPoint(x: w * 0.27, y: -h * 0.27)
            func sh(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + o.x, y: p.y + o.y) }
            var cube = Path()
            cube.addLines([a, b, c, d, a]); cube.move(to: d); cube.addLine(to: sh(d)); cube.addLine(to: sh(c)); cube.addLine(to: c)
            cube.move(to: sh(c)); cube.addLine(to: sh(b)); cube.addLine(to: b)
            ctx.stroke(cube, with: shading, lineWidth: 1)
            var sec = Path(); sec.addLines([d, b, sh(c)]); sec.closeSubpath()
            ctx.fill(sec, with: .color(.red.opacity(0.35)))
            ctx.stroke(sec, with: .color(.red), lineWidth: 1.3)
        case .ink:
            // 斜放的笔身 + 下方一小段手写波浪
            var pen = Path()
            pen.addLines([P(0.22, 0.72), P(0.70, 0.14), P(0.86, 0.28), P(0.38, 0.86), P(0.16, 0.90)])
            pen.closeSubpath()
            ctx.stroke(pen, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            line(P(0.61, 0.25), P(0.77, 0.39))
            var wave = Path()
            wave.move(to: P(0.46, 0.88))
            wave.addQuadCurve(to: P(0.70, 0.88), control: P(0.58, 0.72))
            wave.addQuadCurve(to: P(0.94, 0.86), control: P(0.82, 1.00))
            ctx.stroke(wave, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        case .select, .text:
            break
        }
    }
}
