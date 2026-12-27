import Foundation

/// 画图的规矩：AI 助手的提示词和 MCP 共用
public enum FigureGuide {
    public static let construct = #"""
    - 用真正的几何构造（中点、垂足、交点、切线……），不要用算好的坐标凑，这样用户拖动时关系不变。自由点越少越好：只有真正可以随便拖的点（一般两三个）写坐标，题目说的正方形、平行四边形、直角、等长、“在边上”、中点、垂足都要作出来。
      一行画完（缺的顶点自动作出来，边叫 AB、BC……）：square(A, B, C, D)、rectangle(A, B, C, D, 3)、rhombus(A, B, C, D, 60)、equilateral(A, B, C) 先写 A、B；parallelogram(A, B, C, D) 先写 A、B、C；triangle(A, B, C)
      直角三角形：过直角顶点作 perpendicular，另一个顶点用 pointOnLine；等腰：B = rotate(C, A, "40") 或 pointOnCircle
      边 BC 上的点 F：F = pointOnLine(BC, 0.3)，不要把边拆成两段来画；CF = AE：k = compass(C, A, E) [hidden]，F = intersection(k, BC)；CF = 2AE：k = circle(C, r="2*dist(A,E)") [hidden]
      标长度时写动态的数，例如 label="AB={{len(A,B)}}"，拖动时跟着变；题目给定的数才写死。
    - 自由点取整齐的坐标，图形放在可见范围中间，大小合适，一般位置不要画成特殊图形。有专门的构造就用它：外接圆 circle3、内切圆 incircle、四心 triangleCenter、垂足 foot；作某个心时，把说明它的线（高、中线、角平分线等，画成到垂足、中点的线段）用虚线画出来。
    """#

    /// 每个能写脚本的工具都带上的几句：有的 AI 软件不一次给全部说明，有的 AI 不看 draw_figures
    public static let short = "脚本的写法见 draw_figures 的说明（或 script_reference，topic=examples 是题目和写法的对照）。先数清题目里的点、线、条件，再写：只有能随便拖的两三个点写坐标，其余的作出来，用户拖动时关系才不变。square(A,B,C,D)、triangle(A,B,C)、foot(P,BC)、pointOnLine(BC,0.3) 都可以直接写。不要写 labelDx、labelDy，字母会自动避让；角的度数、边长写在角标记、线段自己的 label 里，不要另放 text。"

    public static let composition = #"""
    - 只为构造服务的线和点一律加 hidden；辅助线用虚线。函数和线一般不显示标签。坐标轴不写范围、不写 grid。字母会自动避让，不要写 labelDx、labelDy（真要固定位置时再加 autoLabel=false）。题目里有字母的点都要看得见字母。
    - 不要让直线贯穿整个画面：作交点用的直线加 hidden，再画需要的线段。要看得出是直线时，两头各伸出一点：
      l = line(A, B) [hidden]
      E1 = pointOnLine(l, -0.25) [hidden]
      E2 = pointOnLine(l, 1.25) [hidden]
      s = segment(E1, E2)
    - 构图像教材：三角形底边水平，顶点偏一侧，不要太钝太扁，也不要接近等腰、直角；梯形、平行四边形底边水平；线不要挤在一起，点不要几乎重合；割线中一条过圆心更清楚，切线的切点画在割线的另一侧。图形宽约 6 到 10，高约 4 到 8。
    - 函数、有方程的圆锥曲线一定先画坐标轴 axes()（它自带原点标记 O，不用另作点 O，除非要连线）。函数只画有代表性的一段（写 xMin、xMax，让图像高度和宽度差不多），圆锥曲线用 conic；要标出函数的关键点时，用虚线段连到坐标轴。
    - 角度、长度、线的名字写在那个对象自己的 label 里（会贴着它），不要另用 text 估位置。题目里提到的角、三角形，它的每条边都要画出来。
    - 数轴用 axes(yAxis=false, tickStep=1)，或给端点写 label，用到的数一定要标出来。两条曲线求交时，每条都要画过交点一段。
    - 立体图形用 solid，棱和虚实会自动处理，不要再画一遍棱；截面用 section，颜色用 color，填充深浅用 fill。让要看的面朝前，底面顶点不要挡在一条线上。
    - 动画：线上、圆上、曲线上的点和滑块可以动。给它们写 anim（加进运动控制台），按需要写 animSpeed、animDir=forward（圆上逆时针一直转）、animOnce。要“随角度变化”的图，用滑块当角度（例如 t = slider(0.8, 0, 6.2832, 0, x, y) [label="\theta", animDir=forward, anim]），再用 rotate(E, C, "t*180/pi") 这类构造让图跟着滑块走；只画到当前角度的函数图像可以写成 "sin(x)+0*sqrt(t-x)"。横轴按 π 标刻度写 axes(piTicks=true)。用户要视频时用 canvas_record 录下来。
    """#

    public static let rich = #"""
    讲解图（rich）的做法：
    - 把定理涉及的东西画全，一个不漏：主体、定理用到的圆和线、每个关键点、垂足处的直角标记、相等的量（用 marks）。定理里自然相关的图形（例如讲九点圆、欧拉线时的外接圆）也画上，帮助理解。
    - 配色要素净，像印刷的教材：大部分是中性色，彩色最多两种，只给两个主角用。
      中性色：主体的线和点 #2b3440，次要文字 #6b7683，辅助虚线和直角标记 #9aa4b0，背景性的圆（如外接圆）#b8c0ca。
      彩色：第一主角 #b5524a，第二主角 #3d6a94；确实有第三样要区分时才用 #5b8266。不要用别的颜色，不要更鲜艳的。
      点跟着它所属的主角上色，不要一类点一种颜色；标签一律不写 labelColor（深色字），靠名字区分类别。
    - 层次靠粗细和明暗：主体线 width=1.8，主角 width=2，背景性的圆 1.3，辅助虚线 1.1；点 size=3 到 3.2；只给第一主角（圆或区域）加很浅的填充 fill=0.04，别的不填充；直角标记 angleMark(…, radius=8) [color=#9aa4b0, fill=0, showLabel=false]。
    - 定理说到的每个点都要有标签，同类的点用下标命名（M_a、M_b、M_c），顶点 fontSize=18，其余 16。点挤在一起时，把三角形调得更不对称一些。
    - 文字要少：左上方标题 fontSize=24、#2b3440，下面一行结论 fontSize=15、#6b7683（公式用 LaTeX，中文放在 \text{} 里，字母用数学字体）。右侧图例按主角分组：组名用主角的颜色、fontSize=17，下面每行说明用 #6b7683、fontSize=15，一共不超过 7 行，每行不超过 14 个字。图上不另加小标注。
      文字的 (x, y) 是它左下角的位置，大小不随缩放变：缩放 60 时 15 号汉字每个宽约 0.25。行距 0.55，组间 1。图例放在图形右边之外 0.8 处，标题放在图形上边之外 0.9 处，左对齐。
    - 例（九点圆与欧拉线，每类只写了一行，其余同类的行也要有）：
      A = point(-1.6, 3.2) [color=#2b3440, size=3, fontSize=18, autoLabel]
      w = circle3(A, B, C) [color=#b8c0ca, width=1.3]
      c = segment(A, B) [color=#2b3440, width=1.8]
      O = triangleCenter(A, B, C, circumcenter) [color=#3d6a94, size=3.2, fontSize=16, autoLabel]
      M_a = midpoint(B, C) [color=#b5524a, size=3.2, fontSize=16, autoLabel]
      D = foot(A, B, C) [color=#b5524a, size=3.2, fontSize=16, autoLabel]
      P_a = midpoint(A, H) [color=#b5524a, size=3.2, fontSize=16, autoLabel]
      n = circle3(M_a, M_b, M_c) [color=#b5524a, width=2, fill=0.04]
      h1 = segment(A, D) [color=#9aa4b0, width=1.1, dash=dashed]
      r1 = angleMark(A, D, C, radius=8) [color=#9aa4b0, fill=0, showLabel=false]
      s = segment(L1, L2) [color=#3d6a94, width=2]
      t0 = text(-4.4, 5) [label="\text{九点圆与欧拉线}", fontSize=24, color=#2b3440]
      t1 = text(-4.4, 4.2) [label="O,\ G,\ N,\ H\ \text{共线，}OG:GN:NH=2:1:3", fontSize=15, color=#6b7683]
      g1 = text(5.4, 2.4) [label="\text{九点圆}", fontSize=17, color=#b5524a]
      g2 = text(5.4, 1.8) [label="\text{三边中点 }M_a,\ M_b,\ M_c", fontSize=15, color=#6b7683]
      g3 = text(5.4, 1.25) [label="\text{三高垂足 }D,\ E,\ F", fontSize=15, color=#6b7683]
      g4 = text(5.4, 0.7) [label="\text{欧拉点 }P_a,\ P_b,\ P_c", fontSize=15, color=#6b7683]
      g5 = text(5.4, -0.3) [label="\text{欧拉线}", fontSize=17, color=#3d6a94]
    """#

    /// 三维画板（AI 助手用）
    public static let space = #"""
    - 用真正的构造（中点、垂足、交点、截面、平行线、垂面……），不要用算好的坐标凑，这样用户拖动时关系不变。棱长、边长取 2 左右，整个图形不超过 4；底面放在 xOy 平面上，图形靠近原点。
    - 立体自带棱、面和虚实线，不要再用线段画一遍棱，也不要给看不见的线写 dash。
      带顶点字母的棱柱、棱锥从底面画起，顶点就是你起的名字：
      A = point3(0, 0, 0)   B = point3(2, 0, 0)   C = point3(2, 2, 0)   D = point3(0, 2, 0)
      g = polygon3(A, B, C, D) [fill=0, width=0]
      棱锥 P = point3("x(A)", "y(A)", 2)   c = pyramidFrom(g, P)；棱柱 c = prismFrom(g, 2)，上底的顶点依次是 vertex3(c, 4)…（底面 n 个点就从 n 起），例如 A_1 = vertex3(c, 4)。
      cube、box 自己不带字母，也用 vertex3 取顶点：下底 0（左前）、1（右前）、2（右后）、3（左后），上底 4 到 7 在它们正上方。标出 ABCD-A₁B₁C₁D₁ 时八个顶点都要取。
    - 截面用 section3，切它的平面加 hidden；只为构造服务的线、面、点都加 hidden。截面、要突出的面写 color 和 fill=0.2。
    - 线面角、二面角、异面直线所成的角用 angleMark3(…)，写 [label="{{angle3(k)}}°", autoLabel=true] 显示度数；直角标记写 [fill=0]，不写度数。点和线的标签写 autoLabel=true 让它自动避让。
    - 视角：默认斜二测，适合课本上的正方体、长方体、棱锥，不用写 view。有球、圆柱、圆锥、曲面时写 view(preset=isometric)。斜二测下有点重叠、要看的面被挡住时，换成 view(yaw=35, pitch=20) 这样的角度；正方体不要用 isometric（两个顶点会重合）。不要写 scale 和 cx、cy、cz，会自动缩放到合适的大小。
    - 坐标轴默认显示。题目用不到坐标时写 axes3(show=false, grid=false)；用空间向量做题、画曲面时留着。改用户已有的图时不要动视角和坐标轴，除非要求。
    """#

    /// 照着图片重画
    public static let recognition = #"""
    照着图片重画的步骤：
    - 先读懂这张图讲什么，再下笔：是三角形、圆、立体、函数图像，还是示意图；哪些点在线上、圆上，哪里是中点、垂足、切点、平行。题目文字里的条件比图上量出来的准，两者不一致时以文字为准。
    - 坐标只从自由点读：三角形的顶点、圆心、线段的端点。其余的点一律用构造得到（中点 midpoint、交点 intersection、垂足 foot、切线 tangent、圆上的点 pointOnCircle），不要读坐标。接近水平、竖直的边就写成正好水平、竖直。
    - 点画在线的交点和端点上，字母只是在旁边；分清 A 和 A_1、B 和 B′、O 和 0、l 和 1。
    - 逐项核对，一样不漏：每个字母、每条线（虚实、粗细）、直角标记、相等标记、角的弧线、箭头、阴影、标注的数字。原图没有的不要加。
    - 立体图形：课本的斜二测图用 solid，读出底面和高，不要一条棱一条棱地画，看不见的棱会自动变虚线；底面不规则时用 base=。有坐标轴、要旋转视角、有二面角时用三维画板（point3、cube、prismFrom…）。
    - 函数、数列、圆锥曲线：从图上的刻度、零点、顶点、渐近线推出式子，用 function、conic 画，不要描点。
    - 手写草图、歪斜的照片：按它想表达的关系画端正，不要照抄歪的线。
    - 看不清、有两种可能时，按题意取合理的那种，最后说一句哪里不确定。
    """#
}
