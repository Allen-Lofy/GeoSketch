import SwiftUI
import GeoKernel

/// 三维画板的工具（界面约定见 docs/3D第一阶段设计.md 第 5 节）。
/// 和二维的 `Tool` 分开：工具栏组件、分栏分组、折叠都复用，图标按同样的线条粗细画。
enum SpaceTool: String, CaseIterable, Identifiable {
    // 基本
    case select, point, segment, line, ray, vector, polygon, planePatch, plane
    // 构造
    case midpoint, intersection, perpSegment, perpendicular, parallel, parallelPlane, foot
    // 立体
    case solid, preset, surface, extrude, section
    // 标注
    case text, measure, angle
    // 坐标和向量
    case frame, normalVector
    // 外接球、内切球、补形
    case circumsphere, insphere, completion
    // 三视图、展开图
    case threeViews, net

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "选择 / 移动"
        case .point: return "点"
        case .segment: return "线段"
        case .line: return "直线"
        case .ray: return "射线"
        case .vector: return "向量"
        case .polygon: return "多边形"
        case .planePatch: return "平面 α"
        case .plane: return "平面（过三点）"
        case .midpoint: return "中点"
        case .intersection: return "交点"
        case .perpSegment: return "垂线段（带垂足和直角标记）"
        case .perpendicular: return "垂线（直线）"
        case .parallel: return "平行线"
        case .parallelPlane: return "平行平面"
        case .foot: return "垂足"
        case .solid: return "立体图形"
        case .preset: return "常用线面图形"
        case .extrude: return "由多边形拉伸成柱体"
        case .surface: return "曲面和空间曲线"
        case .section: return "截面"
        case .text: return "LaTeX 文本"
        case .measure: return "测量（距离、角）"
        case .angle: return "空间的角"
        case .frame: return "建立空间直角坐标系"
        case .normalVector: return "平面的法向量"
        case .circumsphere: return "外接球"
        case .insphere: return "内切球"
        case .completion: return "补形（补成长方体、直棱柱）"
        case .threeViews: return "三视图"
        case .net: return "展开图"
        }
    }

    /// 默认快捷键（和二维尽量一致）
    var defaultKey: String? {
        switch self {
        case .select: return "v"
        case .point: return "p"
        case .segment: return "s"
        case .line: return "l"
        case .polygon: return "g"
        case .planePatch: return "e"
        case .perpSegment: return "h"
        case .midpoint: return "m"
        case .intersection: return "i"
        case .solid: return "k"
        case .surface: return "f"
        case .text: return "t"
        case .angle: return "a"
        case .frame: return "x"
        case .normalVector: return "n"
        case .circumsphere: return "o"
        default: return nil
        }
    }

    /// 状态栏提示（step 是当前是第几步，从 0 开始）
    func hint(step: Int) -> String {
        switch self {
        case .select: return "单击选择，拖动点移动（按住 ⇧ 沿 z 方向）；拖空白处旋转视角，空格或右键拖动平移，滚轮缩放"
        case .point: return "单击放点；按住往上拖，点就抬到空中（在平面上时垂直于平面）"
        case .segment, .line, .ray, .vector:
            return step == 0 ? "第一个点：单击放下，按住往上拖可以抬高"
                             : "第二个点：指向线、面会吸到垂足；按住 \(SettingsStore.stored().directionKey.name) 吸到平行、垂直、坐标轴方向；按住往上拖抬高"
        case .polygon: return "依次选择顶点（按住往上拖可以抬高），再点第一个顶点闭合"
        case .planePatch: return "单击放一块平面 α，或在地面上拖出它的大小；直线穿过它时，被挡住的部分画虚线"
        case .plane: return "依次选择三个点（\(step)/3）"
        case .midpoint: return "选择两个点，或一条线段"
        case .intersection: return step == 0 ? "选择线、平面、曲面或空间曲线" : "再选一个：线和线、线和面作交点，曲面和平面作交线，空间曲线和平面作交点"
        case .perpSegment: return step == 0 ? "选择一个点" : "选择一条线或一个平面：作垂线段、垂足和直角标记"
        case .surface: return "写式子画曲面、旋转曲面或空间曲线"
        case .preset: return "选择一个图形，放进来以后可以拖动、修改"
        case .perpendicular: return step == 0 ? "选择一个点" : "选择一条线或一个平面，过点作它的垂线"
        case .parallel: return step == 0 ? "选择一个点" : "选择一条线，过点作它的平行线"
        case .parallelPlane: return step == 0 ? "选择一个点" : "选择一个平面，过点作它的平行平面"
        case .foot: return step == 0 ? "选择一个点" : "选择一条线或一个平面，作垂足"
        case .solid: return "单击画布放置立体图形（底面中心放在单击处），在弹出的窗口里选种类和尺寸"
        case .extrude: return "选择一个多边形，再拖动或输入高度"
        case .section: return "选择立体上的三个点（\(step)/3），作截面"
        case .text: return "单击放置 LaTeX 文本"
        case .measure: return "选择两个对象，测距离或夹角"
        case .frame: return ["选择原点", "再点一次原点：自动用它的三条棱作轴；或者选择 x 轴上的点", "选择 y 轴上的点，z 轴按右手系自动定"][min(step, 2)]
        case .normalVector: return step == 0 ? "选择一个面、多边形或平面；想从某个点画出来就先点那个点" : "选择一个面、多边形或平面"
        case .circumsphere: return step == 0 ? "单击一个立体，作它的外接球；也可以依次点四个点" : "再点不共面的点（\(step)/4），作过四个点的球"
        case .insphere: return step == 0 ? "单击一个立体，作它的内切球；也可以依次点四个点（当成三棱锥）" : "再点不共面的点（\(step)/4）"
        case .completion: return step == 0 ? "单击一个棱锥，补成长方体或直棱柱；也可以依次点四个点（当成三棱锥）" : "再点不共面的点（\(step)/4）"
        case .threeViews: return "画出正视图、侧视图、俯视图，拷贝后粘到二维画板或 Word"
        case .net: return "单击一个立体，播放展开成平面图形的过程"
        case .angle: return step == 0 ? "依次点三个点（中间是顶点）；或者点两条线、一线一面、两个面" : "再选一个：前面点的是点就接着点点，是线、面就点另一条线或面"
        }
    }

    /// 默认分栏、分组（和二维的工作区编辑器同一套结构）
    static let defaultLayout: [(name: String, groups: [[SpaceTool]])] = [
        ("点线面", [[.select], [.point], [.segment, .line, .ray], [.vector], [.planePatch, .plane], [.polygon]]),
        ("垂直平行", [[.perpSegment, .perpendicular, .foot], [.parallel, .parallelPlane], [.midpoint], [.intersection]]),
        ("角和坐标", [[.angle], [.measure], [.frame], [.normalVector]]),
        ("图形", [[.solid], [.preset], [.surface], [.extrude], [.section]]),
        ("球和视图", [[.circumsphere, .insphere], [.completion], [.threeViews], [.net]]),
        ("标注", [[.text]]),
    ]

    /// 用路径画的图标：线宽 1.5、圆头，和二维工具图标一致；三维感用一个斜着的平面和虚线表示
    func drawIcon(_ ctx: inout GraphicsContext, _ size: CGSize, points: GraphicsContext.Shading = .foreground) {
        let w = size.width, h = size.height
        let shading = GraphicsContext.Shading.foreground
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
        func line(_ a: CGPoint, _ b: CGPoint, dash: Bool = false, width: CGFloat = 1.5) {
            var p = Path(); p.move(to: a); p.addLine(to: b)
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash ? [2.5, 2] : []))
        }
        func dot(_ c: CGPoint, _ r: CGFloat = 2.6) {
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: points)
        }
        func poly(_ pts: [CGPoint], fill: Double = 0, dash: Bool = false) {
            var p = Path(); p.addLines(pts); p.closeSubpath()
            if fill > 0 { ctx.fill(p, with: .color(.primary.opacity(fill))) }
            ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: dash ? [2.5, 2] : []))
        }
        /// 斜着放的平面（平行四边形）
        let flat = [P(0.05, 0.78), P(0.62, 0.78), P(0.95, 0.5), P(0.38, 0.5)]
        /// 小正方体（斜二测）
        func cube(_ s: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0) {
            func Q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { P(dx + x * s, dy + y * s) }
            poly([Q(0.08, 0.92), Q(0.68, 0.92), Q(0.68, 0.32), Q(0.08, 0.32)])
            line(Q(0.08, 0.32), Q(0.32, 0.08)); line(Q(0.68, 0.32), Q(0.92, 0.08)); line(Q(0.32, 0.08), Q(0.92, 0.08))
            line(Q(0.68, 0.92), Q(0.92, 0.68)); line(Q(0.92, 0.68), Q(0.92, 0.08))
            line(Q(0.08, 0.92), Q(0.32, 0.68), dash: true); line(Q(0.32, 0.68), Q(0.92, 0.68), dash: true)
            line(Q(0.32, 0.68), Q(0.32, 0.08), dash: true)
        }

        switch self {
        case .select, .text:
            break   // 由 SpaceToolIcon 用系统图标 / 文字画
        case .point:
            poly(flat, fill: 0.08)
            line(P(0.5, 0.64), P(0.5, 0.22), dash: true, width: 1.1)
            dot(P(0.5, 0.2), 3.4)
        case .segment:
            line(P(0.15, 0.85), P(0.85, 0.15)); dot(P(0.15, 0.85)); dot(P(0.85, 0.15))
        case .line:
            line(P(0, 1), P(1, 0)); dot(P(0.3, 0.7)); dot(P(0.7, 0.3))
        case .ray:
            line(P(0.15, 0.85), P(1, 0)); dot(P(0.15, 0.85)); dot(P(0.6, 0.4))
        case .vector:
            Tool.drawArrow(&ctx, from: P(0.12, 0.88), to: P(0.94, 0.06), w)
            dot(P(0.12, 0.88), 2.1)
        case .polygon:
            poly([P(0.1, 0.8), P(0.55, 0.9), P(0.9, 0.45), P(0.4, 0.15)])
            for q in [P(0.1, 0.8), P(0.55, 0.9), P(0.9, 0.45), P(0.4, 0.15)] { dot(q, 2.2) }
        case .planePatch:
            poly(flat, fill: 0.2)
            // α
            ctx.stroke(Path(ellipseIn: CGRect(x: 0.3 * w, y: 0.06 * h, width: 0.28 * w, height: 0.32 * h)), with: shading, lineWidth: 1.4)
            var a = Path()
            a.move(to: P(0.68, 0.06)); a.addCurve(to: P(0.72, 0.38), control1: P(0.56, 0.26), control2: P(0.58, 0.38))
            ctx.stroke(a, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        case .plane:
            poly(flat, fill: 0.15)
            dot(P(0.2, 0.72), 2.2); dot(P(0.58, 0.72), 2.2); dot(P(0.62, 0.56), 2.2)
        case .midpoint:
            line(P(0.1, 0.85), P(0.9, 0.15)); dot(P(0.1, 0.85)); dot(P(0.9, 0.15)); dot(P(0.5, 0.5), 3.4)
        case .intersection:
            poly(flat, fill: 0.08)
            line(P(0.42, 0.05), P(0.58, 0.95))
            dot(P(0.52, 0.64), 3.2)
        case .perpSegment:
            poly(flat, fill: 0.08)
            line(P(0.5, 0.64), P(0.5, 0.14)); dot(P(0.5, 0.14)); dot(P(0.5, 0.64))
            line(P(0.5, 0.48), P(0.66, 0.48), width: 1.1); line(P(0.66, 0.48), P(0.66, 0.62), width: 1.1)
        case .preset:
            // 平面、斜线和它的射影
            poly([P(0.03, 0.95), P(0.68, 0.95), P(0.97, 0.66), P(0.32, 0.66)], fill: 0.12)
            line(P(0.3, 0.83), P(0.68, 0.08)); line(P(0.68, 0.08), P(0.68, 0.78)); line(P(0.3, 0.83), P(0.68, 0.78), dash: true)
        case .perpendicular:
            poly(flat, fill: 0.08)
            line(P(0.5, 0.64), P(0.5, 0.06))
            line(P(0.5, 0.52), P(0.6, 0.52), width: 1.1); line(P(0.6, 0.52), P(0.6, 0.62), width: 1.1)
        case .foot:
            poly(flat, fill: 0.08)
            line(P(0.5, 0.64), P(0.5, 0.12), dash: true)
            dot(P(0.5, 0.12)); dot(P(0.5, 0.64), 3.2)
        case .parallel:
            line(P(0.05, 0.75), P(0.75, 0.05)); line(P(0.25, 0.95), P(0.95, 0.25)); dot(P(0.6, 0.6))
        case .parallelPlane:
            poly([P(0.05, 0.92), P(0.62, 0.92), P(0.95, 0.68), P(0.38, 0.68)], fill: 0.08)
            poly([P(0.05, 0.46), P(0.62, 0.46), P(0.95, 0.22), P(0.38, 0.22)], fill: 0.15)
        case .solid:
            cube()
        case .surface:
            // 马鞍面：上下两条边反着弯，中间几条网格线
            func arc(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ width: CGFloat = 1.5) {
                var p = Path(); p.move(to: a); p.addQuadCurve(to: b, control: c)
                ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            var face = Path()
            face.move(to: P(0.03, 0.62)); face.addQuadCurve(to: P(0.45, 0.95), control: P(0.3, 0.55))
            face.addQuadCurve(to: P(0.97, 0.5), control: P(0.72, 0.5)); face.addQuadCurve(to: P(0.52, 0.1), control: P(0.8, 0.42))
            face.addQuadCurve(to: P(0.03, 0.62), control: P(0.3, 0.12)); face.closeSubpath()
            ctx.fill(face, with: .color(.primary.opacity(0.12)))
            ctx.stroke(face, with: shading, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            arc(P(0.26, 0.31), P(0.56, 0.5), P(0.7, 0.66), 1); arc(P(0.25, 0.72), P(0.5, 0.36), P(0.77, 0.32), 1)
        case .extrude:
            poly([P(0.08, 0.92), P(0.6, 0.92), P(0.92, 0.7), P(0.4, 0.7)], fill: 0.15)
            line(P(0.5, 0.62), P(0.5, 0.12))
            var head = Path(); head.addLines([P(0.5, 0.06), P(0.38, 0.24), P(0.62, 0.24)]); head.closeSubpath()
            ctx.fill(head, with: shading)
        case .section:
            cube()
            poly([P(0.08, 0.62), P(0.68, 0.32), P(0.92, 0.38), P(0.32, 0.68)], fill: 0.3)
        case .angle:
            // 二面角：两个半平面和平面角的弧
            poly([P(0.05, 0.92), P(0.62, 0.92), P(0.95, 0.62), P(0.38, 0.62)], fill: 0.08)
            poly([P(0.38, 0.62), P(0.95, 0.62), P(0.78, 0.06), P(0.21, 0.06)], fill: 0.15)
            var arc = Path()
            arc.move(to: P(0.5, 0.79)); arc.addQuadCurve(to: P(0.58, 0.38), control: P(0.38, 0.55))
            ctx.stroke(arc, with: shading, lineWidth: 1.3)
        case .frame:
            // 三条带箭头的轴，原点一个点
            let o = P(0.4, 0.62)
            for (tip, l, r) in [(P(0.4, 0.06), P(0.29, 0.22), P(0.51, 0.22)), (P(0.97, 0.62), P(0.81, 0.51), P(0.81, 0.73)), (P(0.07, 0.95), P(0.27, 0.91), P(0.11, 0.75))] {
                line(o, tip)
                var head = Path(); head.addLines([l, tip, r])
                ctx.stroke(head, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
            dot(o, 2.6)
        case .normalVector:
            poly(flat, fill: 0.12)
            line(P(0.5, 0.64), P(0.5, 0.2)); dot(P(0.5, 0.64), 2.2)
            var head = Path(); head.addLines([P(0.5, 0.02), P(0.38, 0.24), P(0.62, 0.24)]); head.closeSubpath()
            ctx.fill(head, with: shading)
        case .circumsphere:
            // 圆里一个三棱锥，顶点都在圆上
            ctx.stroke(Path(ellipseIn: CGRect(x: 0.04 * w, y: 0.04 * h, width: 0.92 * w, height: 0.92 * h)), with: shading, lineWidth: 1.4)
            poly([P(0.5, 0.04), P(0.12, 0.74), P(0.6, 0.95)], fill: 0.15)
            line(P(0.5, 0.04), P(0.92, 0.68)); line(P(0.6, 0.95), P(0.92, 0.68)); line(P(0.12, 0.74), P(0.92, 0.68), dash: true, width: 1.1)
        case .insphere:
            // 三棱锥里一个球
            poly([P(0.5, 0.02), P(0.02, 0.84), P(0.6, 0.98)])
            line(P(0.5, 0.02), P(0.98, 0.76)); line(P(0.6, 0.98), P(0.98, 0.76))
            let c = CGRect(x: 0.29 * w, y: 0.42 * h, width: 0.44 * w, height: 0.44 * h)
            ctx.fill(Path(ellipseIn: c), with: .color(.primary.opacity(0.2)))
            ctx.stroke(Path(ellipseIn: c), with: shading, lineWidth: 1.2)
        case .completion:
            // 长方体的一个角涂上：原来的三棱锥
            cube()
            poly([P(0.08, 0.92), P(0.68, 0.92), P(0.08, 0.32)], fill: 0.35)
            line(P(0.68, 0.92), P(0.32, 0.68), width: 1.1); line(P(0.08, 0.32), P(0.32, 0.68), width: 1.1)
        case .threeViews:
            // 正视、侧视在上，俯视在正视下面
            poly([P(0.06, 0.06), P(0.5, 0.06), P(0.5, 0.48), P(0.06, 0.48)], fill: 0.1)
            poly([P(0.66, 0.06), P(0.94, 0.06), P(0.94, 0.48), P(0.66, 0.48)])
            poly([P(0.06, 0.66), P(0.5, 0.66), P(0.5, 0.94), P(0.06, 0.94)])
            line(P(0.28, 0.06), P(0.28, 0.48), width: 1.1)
            line(P(0.66, 0.27), P(0.94, 0.27), dash: true, width: 1.1)
        case .net:
            // 正方体的十字展开图，折痕虚线
            var cross = Path()
            cross.addLines([P(0.35, 0.02), P(0.65, 0.02), P(0.65, 0.26), P(0.95, 0.26), P(0.95, 0.5), P(0.65, 0.5), P(0.65, 0.98), P(0.35, 0.98),
                            P(0.35, 0.5), P(0.05, 0.5), P(0.05, 0.26), P(0.35, 0.26)])
            cross.closeSubpath()
            ctx.fill(cross, with: .color(.primary.opacity(0.1)))
            ctx.stroke(cross, with: shading, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            for y in [0.26, 0.5, 0.74] { line(P(0.35, y), P(0.65, y), dash: true, width: 1.1) }
            line(P(0.35, 0.26), P(0.35, 0.5), dash: true, width: 1.1); line(P(0.65, 0.26), P(0.65, 0.5), dash: true, width: 1.1)
        case .measure:
            var p = Path()
            p.addLines([P(0.05, 0.62), P(0.62, 0.05), P(0.95, 0.38), P(0.38, 0.95)]); p.closeSubpath()
            ctx.stroke(p, with: shading, lineWidth: 1.5)
            for k in 1...4 {
                let t = CGFloat(k) / 5
                let a = CGPoint(x: (0.05 + 0.57 * t) * w, y: (0.62 - 0.57 * t) * h)
                let len: CGFloat = k % 2 == 0 ? 0.2 : 0.12
                line(a, CGPoint(x: a.x + len * w * 0.7, y: a.y + len * h * 0.7), width: 1.1)
            }
        }
    }
}

extension SpaceDefinition {
    /// 属性栏里的类型名
    var title: String {
        switch self {
        case .point: return "点"
        case .pointOnLine: return "线上的点"
        case .pointOnPlane: return "面上的点"
        case .pointOnSolid: return "立体上的点"
        case .solidVertex: return "立体的顶点"
        case .sphereCenter: return "球心"
        case .circumsphere: return "外接球"
        case .insphere: return "内切球"
        case .completion: return "补形"
        case .net: return "展开图"
        case .midpoint: return "中点"
        case .division: return "等分点"
        case .intersectLines, .intersectLinePlane: return "交点"
        case .foot: return "垂足"
        case .segment: return "线段"
        case .line: return "直线"
        case .ray: return "射线"
        case .vector: return "向量"
        case .normalVector: return "法向量"
        case .perpendicularLine, .perpendicularToPlane: return "垂线"
        case .parallelLine: return "平行线"
        case .intersectPlanes: return "交线"
        case .polygon: return "多边形"
        case .planePatch: return "平面"
        case .plane3, .planePointLine, .planePerpendicular, .parallelPlane: return "平面"
        case .section: return "截面"
        case .angle, .angleAt: return "空间的角"
        case .frame: return "空间直角坐标系"
        case .solid(let s): return s.kind.title
        case .prismFrom: return "柱体"
        case .pyramidFrom: return "锥体"
        case .slider: return "滑块"
        case .surface(let s): return s.form == .graph ? "曲面" : s.form.title
        case .curve: return "空间曲线"
        case .sectionCurve: return "交线"
        case .hitPoint: return "交点"
        case .pointOnSurface: return "曲面上的点"
        case .pointOnCurve: return "曲线上的点"
        case .text: return "文本"
        }
    }
}

extension SpacePlanePatch {
    enum Facing: CaseIterable {
        case level, front, side
        var title: String {
            switch self {
            case .level: return "水平"
            case .front: return "竖直（正对 x 轴）"
            case .side: return "竖直（正对 y 轴）"
            }
        }
        var normal: Vec3 { self == .level ? .unitZ : self == .front ? .unitX : .unitY }
        init?(_ n: Vec3) {
            guard let f = Self.allCases.first(where: { $0.normal.cross(n).length < 1e-9 }) else { return nil }
            self = f
        }
    }
}

extension SpaceAngle {
    /// 属性栏里的几行：度数，以及能写成根式的三角函数值
    var rows: [(String, String)] {
        let name: String
        switch kind {
        case .lines(let skew): name = skew ? "异面直线所成的角" : "两线所成的角"
        case .linePlane: name = "线面角"
        case .planes: name = "二面角"
        case .points: name = "角"
        }
        var rows = [(name, AxesLayoutFormat.format(value, decimals: 2) + "°")]
        let c = u.dot(v), s = u.cross(v).length
        for (f, x) in [("cos", c), ("sin", s)] {
            rows.append((f, Self.surd(x) ?? AxesLayoutFormat.format(x, decimals: 4)))
        }
        if abs(c) > 1e-9 { rows.append(("tan", Self.surd(s / c) ?? AxesLayoutFormat.format(s / c, decimals: 4))) }
        return rows
    }

    /// 平方是简单分数的数写成根式，例如 √3/3、2√2、−1/2
    static func surd(_ x: Double) -> String? {
        let y = x * x
        if y < 1e-18 { return "0" }
        guard y < 1e4, let q = (1...400).first(where: { abs(y * Double($0) - (y * Double($0)).rounded()) < 1e-9 * Double($0) }) else { return nil }
        // x² = p/q，|x| = √(pq)/q = m√r/q
        var r = Int((y * Double(q)).rounded()) * q, m = 1, f = 2
        while f * f <= r { while r % (f * f) == 0 { r /= f * f; m *= f }; f += 1 }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(m, q), top = m / g, bottom = q / g
        let num = r == 1 ? "\(top)" : (top == 1 ? "√\(r)" : "\(top)√\(r)")
        return (x < 0 ? "−" : "") + num + (bottom == 1 ? "" : "/\(bottom)")
    }
}

#if os(macOS) || os(iOS)
/// 三维工具的图标
struct SpaceToolIcon: View {
    let tool: SpaceTool

    var body: some View {
        if tool == .select {
            Image(systemName: "cursorarrow").font(.system(size: 16))
        } else if tool == .text {
            Text("Tx").font(.system(size: 15, weight: .medium, design: .serif)).italic()
        } else {
            Canvas { ctx, size in tool.drawIcon(&ctx, size) }
        }
    }
}
#endif
