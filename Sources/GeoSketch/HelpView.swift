import SwiftUI
import GeoKernel

// MARK: - 工具说明内容

struct ToolHelp {
    /// 操作步骤
    var steps: [String]
    /// 小技巧 / 注意事项
    var tips: [String] = []
}

extension Tool {
    static let groupTitles = ["基本作图", "尺规构造", "曲线", "变换", "标注与参数", "立体几何"]

    var help: ToolHelp {
        switch self {
        case .select:
            return ToolHelp(steps: [
                "单击选中对象，按住 ⌘ 或 ⇧ 单击可以多选，再点一次取消；按住 ⌘ 框选是取反（和访达一样）",
                "拖动对象移动它；线上、圆上的点只能沿着所在的线移动",
                "交点、中点这类由别的点决定的点也能拖：它所依赖的线上 / 曲线上的点会跟着移动，曲线本身不变（例如拖两条切线的交点，切点沿椭圆移动）",
                "在空白处拖动，框选一片区域里的对象",
                "双击对象编辑它的 LaTeX 标注；直接拖动标注可以调整位置",
            ], tips: [
                "方向键微移所选对象，⇧ + 方向键一次移动 10 倍",
                "拖动点时会吸附到网格、坐标轴和其他点的对齐线上；拖到线或圆上会“粘”上去。按住 ⌥ 暂时关闭吸附",
                "作图时点错了：单击右键退回一步，那一步新建的点也会去掉；Esc 结束当前作图",
                "双指滑动、按住空格拖动或右键拖动可以平移画布；捏合或 ⌘ + 滚轮缩放",
            ])
        case .point:
            return ToolHelp(steps: [
                "在空白处单击：自由点，可以随意拖动",
                "在线、圆、函数图像、圆锥曲线上单击：线上的点，只能沿着它移动",
                "在两条线的交叉处单击：交点",
                "在立体图形的棱上单击：棱上的点；在圆柱、圆锥的底面圆周或轮廓母线上单击：表面上的点",
            ], tips: [
                "点的名字按 A、B、C… 自动取，双击可以改成任意 LaTeX，例如 A_1、P'",
                "自由点拖到线上会附着上去；想解除，在右侧属性里点“变为自由点”",
            ])
        case .segment, .line, .ray:
            return ToolHelp(steps: [
                "单击第一个点（已有的点，或者在空白处直接新建）",
                "单击第二个点" + (self == .ray ? "，射线从第一个点出发经过第二个点" : ""),
            ], tips: [
                "线段可以在“样式”里加等长标记（短竖线）",
                "已有的点会高亮显示，点上去就会复用它，不会新建重复的点",
            ])
        case .circle:
            return ToolHelp(steps: ["单击圆心", "单击圆上一点（它决定半径，拖动它可以改变半径）"],
                            tips: ["测量里有半径、周长、面积，可以一键加到画布上，图形变化时数值自动更新"])
        case .fixedSegment:
            return ToolHelp(steps: ["单击线段的起点（已有的点，或在空白处新建）", "输入长度，例如 3、sqrt(2)，也可以写滑块的名字"],
                            tips: ["终点只能绕起点转动，长度始终不变；以后可以在右侧属性里改长度",
                                   "终点是“圆上的点”，可以播放动画，也能用来作轨迹"])
        case .divide:
            return ToolHelp(steps: ["单击一条线段、圆弧或圆（或依次选两个点）", "输入份数；可以只作其中第几个"],
                            tips: ["选中线段、圆弧、圆或两个点后右键也可以直接等分", "拖动端点，等分点跟着变", "圆从圆上已有的点开始等分"])
        case .triangleCenters:
            return ToolHelp(steps: ["单击一个三角形（或依次选三个顶点）", "勾选要作的外心、内心、重心、垂心，以及外接圆、内切圆"],
                            tips: ["可以同时画出辅助线：垂直平分线、角平分线、中线、高（虚线）",
                                   "钝角三角形的垂心在三角形外，高的垂足会落在边的延长线上",
                                   "外心 O、重心 G、垂心 H 共线（欧拉线）：都勾上就能看到"])
        case .angleWithSize:
            return ToolHelp(steps: ["单击角一边上的点", "单击角的顶点", "输入角度（逆时针为正，顺时针写负数）"],
                            tips: ["生成另一边上的点、这条边和显示度数的角标记", "角度可以写滑块名字，拖动滑块角跟着变"])
        case .compass:
            return ToolHelp(steps: ["单击一条线段（或依次单击两个点），取它的长度作半径", "单击圆心"],
                            tips: ["半径随线段长度变化：尺规作图里“以 A 为圆心、BC 长为半径画弧”就用它"])
        case .functionPoints:
            return ToolHelp(steps: ["单击一个函数图像 y = f(x)", "自动标出当前画面里的所有零点和极值点"],
                            tips: ["函数变化时（例如拖动滑块）点会跟着移动", "画面外的点不会标出：先平移、缩放到想要的范围再点",
                                   "选中点，在“测量”里可以把坐标加到画布上"])
        case .region:
            return ToolHelp(steps: ["单击上方的曲线（函数图像或不竖直的直线）",
                                    "单击下方的曲线；或者单击空白处，取曲线与 x 轴之间的区域",
                                    "确认上下限（默认取相邻的两个交点）"],
                            tips: ["测量里有定积分和面积（曲线交叉时面积按绝对值累加）",
                                   "上下限可以写滑块名字，拖动滑块看面积变化", "填充颜色和透明度在“样式”里调"])
        case .vector:
            return ToolHelp(steps: ["单击向量的起点", "单击终点（终点画箭头）"],
                            tips: ["标注可以写 \\vec{a} 或 \\overrightarrow{AB}；属性里的“测量”有模长和坐标",
                                   "求交点、中点、垂线等都可以直接用在向量上"])
        case .vectorAt:
            return ToolHelp(steps: ["单击一个向量", "单击（或新建）新的起点，作出与它相等的向量"],
                            tips: ["新向量的终点会随原向量变化：用它画平行四边形法则、三角形法则",
                                   "例如 AB + AD：从 B 作与 AD 相等的向量，终点就是 AB + AD 的终点"])
        case .circleRadius:
            return ToolHelp(steps: ["单击圆心", "输入半径（可以写表达式或滑块名字）"],
                            tips: ["半径之后可以在右侧属性里修改；写成滑块名字时，拖动滑块圆会跟着变"])
        case .regularPolygon:
            return ToolHelp(steps: ["单击一条边的第一个顶点", "单击第二个顶点", "输入边数：3 是正三角形，4 是正方形"],
                            tips: ["从第一个点到第二个点逆时针作图；想要另一侧的图形，把两个点的顺序反过来点",
                                   "拖动前两个顶点可以平移、旋转、缩放整个图形，始终保持正多边形",
                                   "同时生成各条边，可以直接用来作中点、垂线、交点等"])
        case .circle3:
            return ToolHelp(steps: ["依次单击三个点，得到过这三点的圆（三角形的外接圆）"])
        case .polygon:
            return ToolHelp(steps: ["依次单击各个顶点", "最后再单击第一个顶点，把多边形闭合"],
                            tips: ["选中多边形可以统一修改所有边的颜色、线宽，以及填充透明度",
                                   "测量里有周长和面积"])
        case .arc:
            return ToolHelp(steps: ["单击圆心", "单击圆弧的起点（它决定半径）", "单击终点方向，从起点逆时针画到这里"],
                            tips: ["在属性里勾选“画成扇形”", "测量里有弧长、圆心角和扇形面积"])
        case .midpoint:
            return ToolHelp(steps: ["单击一条线段，直接得到它的中点", "或者依次单击两个点"])
        case .intersection:
            return ToolHelp(steps: ["直接单击两条线（直线、圆、曲线）交叉的地方", "或者先后单击两个对象"],
                            tips: ["直线、圆、圆弧、椭圆、双曲线、抛物线、函数图像之间都能求交",
                                   "函数图像与 x 轴的交点就是函数的零点"])
        case .perpendicular, .parallel:
            return ToolHelp(steps: ["单击一条线（直线、线段、射线或坐标轴）", "单击一个点，作过这个点的\(self == .perpendicular ? "垂线" : "平行线")（两步顺序不限）"],
                            tips: ["点坐标轴就可以作坐标轴的\(self == .perpendicular ? "垂线" : "平行线")"])
        case .perpBisector:
            return ToolHelp(steps: ["单击一条线段，或者依次单击两个点"])
        case .angleBisector:
            return ToolHelp(steps: ["单击角一边上的点", "单击角的顶点", "单击另一边上的点"])
        case .ellipse, .hyperbola:
            return ToolHelp(steps: ["单击第一个焦点", "单击第二个焦点", "单击曲线要经过的点"],
                            tips: ["拖动这三个点，曲线跟着变", "测量里有 a、b、c 和离心率 e",
                                   "想按标准方程画（例如 x²/9 + y²/4 = 1），用“函数图像 / 曲线方程”工具"])
        case .parabola:
            return ToolHelp(steps: ["单击焦点", "单击准线（一条直线，可以先用直线工具画好），两步顺序不限"],
                            tips: ["按方程画（例如 y² = 4x）用“函数图像 / 曲线方程”工具"])
        case .function:
            return ToolHelp(steps: [
                "选中工具，画布下方出现输入面板；边输入边在画布上看到曲线",
                #"选“y = f(x)”输入函数，用 LaTeX 写法，例如 x^{2}-2x、2\sin(x+\frac{\pi}{3})、\sqrt{x}、|x-1|"#,
                "选“参数方程”分别输入 x(t)、y(t)；选“圆锥曲线方程”填写 a、b（或 p）和中心",
                "回车确定，Esc 取消，Tab 在输入框之间切换",
            ], tips: [
                "右边的符号键插入到光标处：sin、√ 等自动带括号；先选中一段再点，会把它括起来（选中 x+1 点 x² 得到 (x+1)^2）",
                #"取整一类：\lfloor x\rfloor（向下取整）、\lceil x\rceil（向上取整）、\{x\}（小数部分）、\operatorname{round}(x)、\operatorname{sgn}(x)、x \bmod 3"#,
                #"还支持 \sqrt[3]{x}、\log_{2}(x)、\sin^{2}x、e^{x}；隐式乘法 2x、3(x+1)；不带反斜杠的旧写法 sqrt(x)、pi 也照样能用"#,
                "可以用滑块的名字作参数，例如 a*x^2+b，拖动滑块图像实时变化",
                "定义域可以留空（不限）；选中图像后在属性里点“编辑函数…”修改",
                "在图像上用点工具单击，得到可以沿图像移动的点",
            ])
        case .tangent:
            return ToolHelp(steps: [
                "单击一条曲线：圆、圆弧、椭圆、双曲线、抛物线、函数图像或参数曲线",
                "单击一个点（两步顺序不限）。点在曲线上：作这个点处的切线；点在曲线外：作过这个点的所有切线，并标出切点",
            ], tips: [
                "选了曲线之后，直接在曲线上单击就会新建一个点并作它的切线；拖动这个点，切线跟着走",
                "测量里有切线的斜率，即导数值 f′(x₀)；也可以写 {{slope(切线名)}}",
                "点移到曲线内部（例如椭圆里面）时切线会暂时消失，移出来又会出现",
                "想要法线：对切线和切点再用“垂线”工具",
            ])
        case .translate, .rotate, .reflect, .centralSymmetry, .dilate:
            var steps = ["先选中要变换的对象（可以多选），再选这个工具；或者选工具后单击一个对象"]
            switch self {
            case .translate: steps += ["单击平移向量的起点", "单击平移向量的终点"]
            case .rotate: steps += ["单击旋转中心", "输入旋转角度（逆时针为正）"]
            case .reflect: steps += ["单击对称轴（直线、线段或坐标轴）"]
            case .centralSymmetry: steps += ["单击对称中心"]
            default: steps += ["单击位似中心", "输入位似比（负数表示在中心另一侧）"]
            }
            var tips = ["像会保持构造关系：三角形 ABC 的像是 A′B′C′，原图变了像跟着变"]
            if self == .rotate || self == .dilate {
                tips.append("\(self == .rotate ? "角度" : "位似比")可以写滑块的名字或表达式，例如 30k，拖动滑块像就跟着转")
            }
            return ToolHelp(steps: steps, tips: tips)
        case .angleMark:
            return ToolHelp(steps: ["单击角一边上的点", "单击角的顶点", "单击另一边上的点"],
                            tips: ["角度为 90° 时自动画成直角符号（立体图形里按空间中的真实角度判断）",
                                   "属性里可以显示角度值、改变弧数和大小"])
        case .slider:
            return ToolHelp(steps: ["在画布上单击放置滑块", "填写名字（就是变量名）、范围、步长和初始值"],
                            tips: ["名字可以用在函数（a x^2）、圆锥曲线方程、旋转角、位似比和文本 {{a}} 里",
                                   "选中滑块，在属性里点“播放动画”，它会自动来回变化"])
        case .locus:
            return ToolHelp(steps: ["单击要描出轨迹的点（例如中点、交点）",
                                    "单击驱动它运动的点（线上、圆上、曲线上、棱上的点），或者一个滑块"],
                            tips: ["得到的轨迹是一条真正的曲线，会随图形更新，也能导出",
                                   "只想临时看看痕迹：选中点，在属性里打开“追踪”，再拖动或播放动画"])
        case .text:
            return ToolHelp(steps: ["在画布上单击放置", "输入 LaTeX，例如 \\frac{1}{2}、\\angle ABC = 90^\\circ；中文可以直接写"],
                            tips: ["写 {{len(A,B)}}、{{angle(A,B,C)}} 等会显示实时数值，详见下方“动态文本”"])
        case .solid:
            return ToolHelp(steps: ["在画布上单击（底面中心放在这里）", "选择长方体、棱柱、棱锥、圆柱、圆锥、圆台或球"],
                            tips: ["属性里可以调整尺寸、底面边数、投影角度和缩短比例（斜二测为 45°、0.5）",
                                   "改形状：选择工具下拖顶点（底面顶点自由移动；上面的顶点、上底圆心上下改高、左右变斜）；圆柱、圆锥、圆台、球的半径拖小方块。平移：拖棱。按住 ⇧ 临时保形，也可以在右键、属性或插入时打开“保形”",
                                   "底面拖乱了：右键或属性里“快速变形”，变成平行四边形、矩形、正方形、正多边形，或者变直；拖四边形底面时也会吸附到平行四边形",
                                   "棱锥的顶点会吸附到底面中心、底面顶点、边的中点的正上方（例如 PA⊥底面），也可以在属性里直接选",
                                   "智能吸附对棱有效：⌃ 中点、平行、垂足（按空间里的垂直算），⌘ 三角形的心",
                                   "被挡住的棱自动画成虚线",
                                   "点工具可以在棱上、底面圆周上、母线上取点；连接顶点的线段可以测空间长度"])
        case .section:
            return ToolHelp(steps: [
                "依次单击立体图形上的三个点：顶点、棱上的点、中点，或者圆柱 / 圆锥 / 圆台底面圆周、母线上的点",
                "三个点确定的平面截出截面，被挡住的边画成虚线",
            ], tips: [
                "棱柱、棱锥、长方体截出多边形；圆柱截出椭圆或矩形；圆锥截出椭圆、抛物线、双曲线或三角形",
                "测量里有截面的空间面积、周长和截面形状",
                "过 O、O₁ 和底面圆周上一点：轴截面",
                "三个母线上的点“高度比例”取一样：截面平行于底面（是圆）",
            ])
        }
    }
}

/// 不针对某个工具的说明
struct HelpTopic: Identifiable {
    let id: String
    let title: String
    let icon: String
    let lines: [String]

    static let all: [HelpTopic] = [
        HelpTopic(id: "basic", title: "基本操作", icon: "hand.point.up.left", lines: [
            "左侧选工具，在画布上单击作图；底部状态栏提示下一步该点什么",
            "Esc 取消正在进行的构造，再按一次回到选择工具；Delete 删除所选",
            "每次单击单独记一步撤销：⌘Z 只撤销上一下，不会把整个图形一起撤掉",
            "⌘0 显示全部，⌘= / ⌘- 缩放，⇧⌘H 显示被隐藏的对象",
            "工具太多：窗口 → 工作区，切换到“简洁”“平面几何”“立体几何”等，只显示常用工具；也可以编辑、存储自己的工作区，或在工具栏上右键隐藏某个工具",
        ]),
        HelpTopic(id: "input", title: "输入栏", icon: "chevron.right.square", lines: [
            "默认不显示；在 设置（⌘,）→ 常规 里打开",
            "底部状态栏的输入框可以直接输入构造，回车执行，↑↓ 翻历史",
            "A = (1, 2) 新建点；B = point(sqrt(2), pi/3) 可以写表达式",
            "c = circleRadius(A, \"2\")、s = segment(A, B)、v = vector(A, B)、f = function(\"x^2-1\")",
            "名字可以省略：midpoint(A, B) 自动命名；一行可以用分号写多条",
            "给已有的名字赋值会重新定义它：A = (3, 0) 移动 A，A = midpoint(B, C) 把 A 改成中点",
            "属性写在方括号里：s = segment(A, B) [color=red, dash=dashed]",
            "全部构造和属性与 MCP 的构造脚本相同（README 和 script_reference）",
        ]),
        HelpTopic(id: "latex", title: "LaTeX 标注", icon: "textformat", lines: [
            "双击任何对象编辑标注，窗口里有常用符号按钮（∠、△、°、分数、根号…）",
            "中文可以直接写在 LaTeX 里，会自动用中文字体显示",
            "标注默认自动避开连线；手动拖动后就固定在拖到的位置",
            "属性里的“标注”可以改字号、颜色，或隐藏标注",
        ]),
        HelpTopic(id: "dynamic", title: "动态文本与测量", icon: "number", lines: [
            "在文本里写 {{表达式}} 显示实时数值，写 {{表达式:3}} 保留 3 位小数",
            "len(A,B) 长度　angle(A,B,C) 角度　area(多边形) 面积　perimeter(…) 周长",
            "radius(圆) 半径　slope(直线) 斜率　x(A)、y(A) 坐标",
            "len3d(A,C_1)、angle3d(A,B,C)：立体图形中的真实空间长度和角度",
            "也可以直接用滑块名字，例如 {{2a+1}}",
            "选中对象后，右侧“测量”里点气泡按钮，一键把数值加到画布上",
        ]),
        HelpTopic(id: "templates", title: "模板", icon: "square.grid.2x2", lines: [
            "右侧“模板”页单击插入；常用的点星标收藏",
            "选中对象后点“存为模板…”，或者在模板页点“存整个画板”，保存时选择分类",
            "每个模板的 ⋯ 菜单里可以编辑、重命名、移动分类、复制、删除；内置模板也能编辑，可随时恢复默认",
        ]),
        HelpTopic(id: "export", title: "导出", icon: "square.and.arrow.up", lines: [
            "⇧⌘E 导出 PDF（矢量，适合放进讲义）；也可以导出 PNG",
            "⌘C 拷贝所选（没选就是整个画板）：粘到 Word 是透明底的 PNG，粘回 GeoSketch 仍是可编辑的图形；⌘X 剪切，⌘V 粘贴",
            "导出或拷贝的 PNG 里带着图形数据，把它（或含有它的 .docx）拖进画布就能继续编辑；普通图片拖进来是图片对象",
            "⌥⌘C 拷贝为 PDF，可以直接粘贴到 Word、Pages、Keynote",
            "导出时自动裁到图形的范围",
            "⇧⌘T 导出 TikZ：可粘贴进 LaTeX 讲义的 tikzpicture 代码，和画布效果一致；可调整大小，标注字号可跟随正文",
        ]),
        HelpTopic(id: "settings", title: "设置、工作区与批量操作", icon: "gearshape", lines: [
            "⌘, 打开设置：常规、吸附、快捷键、工作区；改动立即生效，可以导出成文件、在另一台电脑上导入",
            "工作区决定工具栏显示哪些工具。自带的工作区也可以改名、增减工具、删除；“恢复自带工作区”可以还原",
            "菜单栏“操作”：批量隐藏、显示 / 取消标签、选择父对象或子对象、反选、锁定",
            "智能吸附（作图时按住，按键可在 设置 → 吸附 里改）：⌃ 吸到线段中点、垂足、与已有线段平行的方向、平行四边形的第四个顶点；⌘ 让线水平、竖直或与别的线垂直",
            "按住 ⌘ 指向三角形：吸到外心、内心、重心或垂心，被线分出来的小三角形也认；圆工具里单击外心、内心直接作外接圆、内切圆",
            "选中三个不共线的点（或一个三角形）后右键：标出四心、作外接圆、内切圆",
            "挖空填充：选中两个以上封闭图形（用线段首尾相接围成的也行），右键选“挖空填充”；“填充公共部分”填重叠的地方。可以改颜色、透明度，能量面积，能导出 TikZ",
            "旋转：选中图形后右键“旋转…”，单击中心再输角度或拖动旋转；要不要保留原图形、标旋转角在 设置 → 变换",
            "右键单击：对象上是颜色、粗细、线型、父子对象等，空白处：有选中的对象时仍是它们的菜单，没有时是粘贴、插入图片等；右键拖动仍是平移；作图途中单击右键是退回一步",
            "标签：新建的对象会自动避开图形和其他标签，拖动标签可以手动放置；“操作 → 自动重排标签”恢复自动",
            "坐标轴：选中后在属性栏选“无限”或“有限”延伸，有限时可以拖动端点，也可以填数值",
            "底色：不选任何对象时，在属性栏改画布底色。白色在导出时是透明底，其他颜色会一起导出（可在 设置 → 画布与导出 里关掉）",
            "框选：整个落在框里的图形会选中；函数图像、坐标轴这种伸出画面的，看得见的部分有一半以上在框里就会选中",
        ]),
    ]
}

// MARK: - 说明面板

struct HelpView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @State private var query = ""
    @State private var expanded: Set<Tool> = []

    /// 快捷键可以自定义，所以这一条按当前设置生成
    private var topics: [HelpTopic] {
        let tools = Tool.allCases.compactMap { t in shortcuts.combo(t).map { "\($0.display) \(t.title)" } }
        let commands = EditorCommand.allCases.compactMap { c in shortcuts.combo(c).map { "\($0.display) \(c.title)" } }
        return HelpTopic.all + [HelpTopic(id: "keys", title: "快捷键", icon: "keyboard",
                                          lines: ["在 设置（⌘,）→ 快捷键 里可以全部自定义"] + tools + commands + ["⌘Z 撤销　⇧⌘Z 重做"])]
    }

    private func matches(_ tool: Tool) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        let h = tool.help
        return ([tool.title] + h.steps + h.tips).contains { $0.localizedCaseInsensitiveContains(q) }
    }

    private func matches(_ topic: HelpTopic) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return ([topic.title] + topic.lines).contains { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索工具或功能，例如 截面、滑块", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if query.isEmpty, editor.tool != .select {
                        currentToolCard
                    }
                    toolList
                    topicList
                    if !anyMatch {
                        Text("没有找到“\(query)”相关的说明")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                }
                .padding(12)
            }
        }
    }

    private var anyMatch: Bool {
        Tool.allCases.contains(where: matches) || topics.contains(where: matches)
    }

    /// 正在使用的工具
    private var currentToolCard: some View {
        let tool = editor.tool
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolIcon(tool: tool).frame(width: 20, height: 20).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("当前工具").font(.caption).foregroundStyle(.secondary)
                    Text(tool.title).font(.headline)
                }
                Spacer()
                shortcutBadge(tool)
            }
            ToolHelpBody(help: tool.help)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor.opacity(0.3)))
    }

    @ViewBuilder
    private var toolList: some View {
        ForEach(Array(Tool.groups.enumerated()), id: \.offset) { i, group in
            let tools = group.filter(matches)
            if !tools.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i < Tool.groupTitles.count ? Tool.groupTitles[i] : "其他")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 2)
                    ForEach(tools) { tool in toolRow(tool) }
                }
            }
        }
    }

    private func toolRow(_ tool: Tool) -> some View {
        let open = expanded.contains(tool) || !query.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if expanded.contains(tool) { expanded.remove(tool) } else { expanded.insert(tool) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    ToolIcon(tool: tool).frame(width: 18, height: 18)
                    Text(tool.title).lineLimit(1)
                    Spacer()
                    shortcutBadge(tool)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ToolHelpBody(help: tool.help)
                    if editor.tool != tool {
                        Button("使用这个工具") { editor.tool = tool }
                            .controlSize(.small)
                    }
                }
                .padding(.leading, 18)
                .padding(.bottom, 4)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func shortcutBadge(_ tool: Tool) -> some View {
        if let k = shortcuts.combo(tool) {
            Text(k.display)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5)))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var topicList: some View {
        let topics = topics.filter(matches)
        if !topics.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("通用功能")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(topics) { t in
                    VStack(alignment: .leading, spacing: 5) {
                        Label(t.title, systemImage: t.icon).font(.callout.weight(.medium))
                        ForEach(t.lines, id: \.self) { line in
                            bullet(line)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary)
            Text(s).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

/// 一个工具的步骤 + 技巧
struct ToolHelpBody: View {
    let help: ToolHelp

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(help.steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(help.steps.count > 1 ? "\(i + 1)" : "•")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(help.steps.count > 1 ? Color.accentColor : Color.secondary))
                    Text(s).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
            ForEach(help.tips, id: \.self) { t in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lightbulb").font(.caption).foregroundStyle(.orange)
                        .frame(width: 15)
                    Text(t).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
        }
    }
}
