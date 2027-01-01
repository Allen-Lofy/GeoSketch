extension ConstructionScript {
    /// 构造脚本的说明（MCP 的 script_reference 工具返回它）
    public static let reference = #"""
    # GeoSketch 构造脚本

    每行定义一个对象：  名字 = 构造(参数, …) [属性, …]
    - 对象要先定义、后引用（按名字引用）。名字可以含中文、数字、_ 和撇号，例如 A、A_1、C′、x轴；
      其他名字用反引号括起来：`A_{1}`。名字就是画布上默认显示的标注（LaTeX）。
    - 以 # 或 // 开头的行是注释。
    - 字符串用双引号；LaTeX 直接写（"\frac{1}{2}"），只有 \" 和 \\ 是转义。
    - 坐标是数学坐标（y 轴向上），1 个单位默认 50 像素；一般图形放在 -6…6 的范围里比较合适。
    - 数字参数可以写表达式：sqrt(2)、pi/3、2*cos(pi/6)。引号里的表达式也可以用 LaTeX 写法：
      "\sqrt{2}"、"\frac{\pi}{3}"、"\lfloor x\rfloor"、"\{x\}"、"\log_{2}(x)"、"\sin^{2}x"、"x \bmod 3"。
    - 引号里的表达式参数可以用滑块的名字作变量（函数、圆锥曲线方程、旋转角、位似比）。
    - 也可以用点的坐标和测量：x(A)、y(A)、dist(A,B)、angle(A,B,C)、radius(c)、slope(l)、area(poly)。
      例如函数式子 "5x+y(A)-x(A)"、圆的半径 "dist(A,B)"，拖动 A 图形跟着变。A 不能又由这条曲线作出来。

    ## 点
    A = point(x, y)                      自由点
    A = point("a+1", "2*y(B)")           坐标由式子决定的点（带引号；可用滑块和 x(B)、dist(A,B) 这类测量），跟着变，不能直接拖
    P = pointOnLine(l, t)                直线 / 线段上的点，t 为比例（线段上 0…1）
    P = pointOnCircle(c, angle)          圆上的点，angle 为弧度
    P = pointOnCurve(f, t)               函数图像（t 为 x）、参数曲线（t 为参数）、圆锥曲线上的点
    M = midpoint(A, B)                   中点
    X = intersection(a, b, 0)            交点；第 3 个参数选第几个交点（0、1、…，按顺序），可省略
    T = tangentPoint(t)                  切线 t 的切点

    ## 线
    s = segment(A, B)    l = line(A, B)    r = ray(A, B)    v = vector(A, B)（向量，终点画箭头）
    相等向量：D = translate(C, A, B) 然后 w = vector(C, D)（以 C 为起点、与 AB 相等）
    p = perpendicular(l, P)              过 P 垂直于 l
    q = parallel(l, P)                   过 P 平行于 l
    m = perpendicularBisector(A, B)      垂直平分线
    b = angleBisector(A, V, C)           ∠AVC 的平分线
    t = tangent(c, P, 0)                 过 P 的切线（c 为圆、圆弧、圆锥曲线、函数图像）；
                                         P 在曲线上为该点处的切线，在曲线外第 3 个参数选第几条
    x轴 = xAxis(ax)    y轴 = yAxis(ax)    坐标轴对应的直线（可用于作垂线、求交点）

    ## 圆、弧、多边形
    c = circle(O, A)                     圆心 O，过 A
    c = circle3(A, B, C)                 过三点
    c = circleRadius(O, "2")             圆心 + 半径（表达式，可写滑块名字，例如 "r"、"2a"）
    c = compass(O, A, B)                 圆规：以 O 为圆心、|AB| 为半径（随 A、B 变化）
    I = triangleCenter(A, B, C, incenter)  三角形的心：circumcenter 外心、incenter 内心、centroid 重心、orthocenter 垂心
    B = polarPoint(A, "3", "30")         极坐标给点：从 A 出发、长 3、方向 30°（从 x 轴正方向逆时针，度）；省略 A 为原点 polarPoint("2", "45")。长度、角度可写滑块
    D = harmonic(A, B, C)                调和点：直线 AB 上的 D，使 (A, B; C, D) = −1
    d = harmonicLine(a, b, c)            调和线：共点直线 a、b、c 的第四调和线
    p = piece(k, X, Y, 0.5, 2)           曲线 k（函数图像、参数曲线、极坐标曲线、圆锥曲线）从点 X 到点 Y 的一段（修剪留下的）；none 表示到端点，后两个数是作的时候的参数
    k = incircle(A, B, C)                内切圆（外接圆用 circle3(A, B, C)）
    定角：A′ = rotate(A, V, "60")（A 绕顶点 V 逆时针转 60°），再 angleMark(A, V, A′)；弧度写 "(pi/6)*180/pi"
    作一个角等于已知角 ∠PQR：A′ = rotateByAngle(A, V, P, Q, R)（逆时针；顺时针加 clockwise=true），∠PQR 变它跟着变
    定长线段 AB（长 3，B 可绕 A 转动）：  k = circleRadius(A, "3") [hidden]
                                         B = pointOnCircle(k, 0)
                                         s = segment(A, B)
    正多边形：以 AB 为一边逆时针作正 n 边形，其余顶点为
    P = division(A, B, 5, 2)             线段 AB 的 5 等分点中的第 2 个（从 A 数）；圆弧、圆用 curveDivision(k, 5, 2, 起点)
    H = foot(P, A, B)                    P 到直线 AB 的垂足；P、A、B 在同一个立体上时是空间里的垂足
    S = fillDifference(k, poly)          k 里挖掉 poly 剩下的部分（可以挖多个）；fillIntersection(k1, k2) 公共部分
    S = fillRegion(k, s, 0, 1.9)         填充由 k、s 等线围成、包含点 (0, 1.9) 的那块区域（像油漆桶：边界可以由不同对象的边拼成，
                                         如弦和弧围成的弓形、直线和抛物线之间）；后面可以写多个点，一起填多块
    C = regularVertex(A, B, 4, 2)        第 2 个顶点（A 为 0、B 为 1）；正方形还需要 D = regularVertex(A, B, 4, 3)
                                         然后 polygon(A, B, C, D) 和各条边的 segment
    a = arc(O, A, B)                     以 O 为圆心、从 A 逆时针到射线 OB；arc(O, A, B, sector=true) 为扇形
    poly = polygon(A, B, C, …)           多边形（边要另外用 segment 画），可加 [showLengths=true, showAngles=true] 显示边长和内角

    ## 常见图形（一行画完：缺的顶点作出来，边画好，叫 AB、BC……，拖动时形状不变）
    triangle(A, B, C)                    三条边；equilateral(A, B, C) 等边：A、B 写坐标，C 作出来
    square(A, B, C, D)                   正方形：A、B 写坐标，C、D 作出来（从 A 到 B 的左边，AB 朝右就是上面）
    rectangle(A, B, C, D, 3)             长方形：最后一个数是 AD 的长；rhombus(A, B, C, D, 60) 菱形：∠A 的度数
    parallelogram(A, B, C, D)            平行四边形：A、B、C 写坐标，D 作出来（写了 D 没写 C 就作 C）
    regular(A, B, C, D, E)               正多边形，写几个字母就是几边；quadrilateral(A, B, C, D) 一般四边形的四条边
    p = square(A, B, C, D) [fill=0.1]    写了名字另外得到一个多边形，可以填色、量面积
    altitude(A, B, C)                    A 到 BC 的高；median(A, B, C) 中线；semicircle(A, B) 以 AB 为直径的半圆（在 A 到 B 的左边）
    没画过的线段可以直接用两个端点的名字：foot(P, BC)、pointOnLine(BC, 0.3)、perpendicular(BC, A)

    ## 网格、小坐标系
    gr = grid(0, 0, 8, 6)                放在画板上的网格（方格纸）：左下角、列数、行数，也可以写 x y columns rows，不写就是这一行的值
                                         可选 cell=1 cellY major=5（每 5 格一条粗线）；颜色、线宽、线型写在方括号里
    fr = frame(3, 2, 10, 8)              放在画板上的坐标轴（原点、横向和纵向格数，原点默认在中间）；可选 left、down（原点左边、下边几格）
                                         cell cellY lines=true（同时画网格）ticks numbers arrows origin xAxis yAxis xLabel yLabel originLabel
                                         一张图要几个小坐标系时用 frame；函数图像只画在 axes 上

    ## 坐标轴、函数、圆锥曲线
    ax = axes()                          坐标轴；可选 grid=false ticks numbers arrows origin xAxis yAxis（true/false）
                                         只要网格：axes(xAxis=false, yAxis=false)；极坐标系（同心圆网格 + 极轴）：axes(polar=true, radius=4)（radius 为网格半径，默认 5）
                                         tickStep=1 刻度间距（两根轴都用；可以写式子，刻度照样精确地标：113/335、sqrt(2)、1+sqrt(2)、ln(2)、pi/2；含 π、e、根号的只管横轴，纵轴自动）、xLabel="x"、yLabel="y"
                                         yTickStep=0.5 单独定纵轴刻度（0 为自动）；originLabel="O" 原点的字；originDx、originDy、originSize 挪动原点的字、改字号（单位点，xLabelDx、yLabelDy 等同理）；textScale=1.25 轴上全部字的大小
                                         xMin=-3, xMax=5 让 x 轴只画这一段（yMin、yMax 同理）；不写则无限延伸
                                         （写了 axes 而没写 xAxis/yAxis 时，会自动生成名为 x轴、y轴 的直线）
    f = function("x^2-2x", xMin=-1, xMax=3)    y = f(x)，定义域可省略
    f = piecewise("x^2", "", "0", "()", "2x+1", "0", "", "[)")
                                         分段函数：每段 4 个参数（表达式、左端点、右端点、开闭标记 "[]"/"[)"/"(]"/"()"），
                                         端点留空 "" 表示 −∞ / +∞，可写表达式或滑块名（如 "2*pi"）；
                                         可选 period=[-1,1) 取该区间内的图像，每隔 2 重复，支持四种开闭组合。
                                         两端都开时分界点无定义，两端都闭时保留两个端点。省略 period 则不延拓。
                                         range=[-5,5] 限定延拓范围，端点可用滑块，留空不限，如 range=[-1,]。
                                         endpoints=true|false 控制端点标记（默认 true）。兼容 period="2"、extend=both|right。
    g = parametric("cos(t)", "sin(t)", 0, 2*pi)  参数方程 (x(t), y(t))，t 的范围
    k = implicit("x^2+y^2=4")            隐函数曲线，省略等号时右边为 0；极坐标写 implicit("r^2=4cos(2theta)", polar=true)
    h = polar("2*cos(theta)")            极坐标方程 r = f(θ)（θ 写 theta 或 θ，弧度）；可加范围 polar("theta", 0, 4*pi)
    Z = functionPoint(f, zero, 0)        函数图像的第 0 个零点（按 x 从小到大）；extremum 为极值点
    S = region(f, "0", "2")              f 与 x 轴之间、x 从 0 到 2 的区域（填充）；region(f, g, "a", "b") 为两条曲线之间
    e = ellipse(F1, F2, P)               两焦点 + 曲线上一点
    h = hyperbola(F1, F2, P)
    p = parabola(F, l)                   焦点 + 准线（直线）
    k = conic(ellipse, "3", "2", "0", "0")   标准方程：类型、a、b、中心 h、k；vertical=true 时焦点在 y 轴
                                         抛物线：conic(parabola, "p", "0", "h", "k") 即 (y−k)² = 2p(x−h)
    a = sequence("1/n", N=20, style=points)  数列（通项，自变量 n）；N 可写数字、滑块名或表达式（上限 2000），start=1 为起始项号；notes=false 不画自带的坐标轴和标注
                                         画法 style=points|polyline|bars|numberLine|cobweb（点列/折线/竖条/数轴/蛛网图，蛛网图仅一阶递推），sums=true 叠加前 n 项和 Sₙ
                                         极限带：limit="0", eps="e"（ε–N 演示：带子宽 2ε，自动标出从第 N₀ 项起全部落在带内）
    b = sequence(recursive="a_n/2+1", first="1", N=15, style=cobweb)
                                         递推数列 aₙ₊₁ = g(aₙ, aₙ₋₁, …, n)：用 a_n（或 a_{n}、旧写法 a）表示前一项，a_{n-1}、a_{n-2}… 表示更前项（最多 4 阶；单字母对象名如 b 也接受 b_n、b_{n-1}）
    f = sequence(recursive="a_n+a_{n-1}", first="1, 1", N=15)
                                         高阶递推的首项用逗号分隔（个数等于阶数，可引用滑块或表达式），从 start 开始依次为 a_start, a_{start+1}, …

    ## 变换（像会随原图变化）
    A′ = translate(src, A, B)            按向量 AB 平移
    s′ = rotate(src, O, "90")            绕 O 逆时针旋转（角度，表达式）
    s′ = reflect(src, l)                 关于直线 l 对称
    s′ = reflectPoint(src, O)            关于点 O 中心对称
    s′ = dilate(src, O, "2")             位似（比例，表达式）
    s′ = invert(src, c)                  关于圆 c 反演（直线、圆互变；线段、射线变成圆弧；函数、圆锥曲线变成曲线）
    s′ = matrix(src, "a", "b", "c", "d") 按矩阵 (a b; c d) 变换：x′ = ax + by，y′ = cx + dy（表达式）；后面可再写平移 "tx", "ty"。圆变成椭圆
                                         （这两种的像会带一个 kind=…，是程序记的类型，自己写时不用写）
    （可变换：点、线、圆、多边形、圆锥曲线、圆弧、角标记、立体、轨迹）
    it = iterate([A, B, C, D] -> [E, F, G, H], depth=4)
                                         迭代：把依赖于原象点（A,B,C,D）的一段构造自动重复 depth 层（depth 可写数字、滑块名或表达式，0 不迭代，最多 12 层 / 8000 份）
                                         多组对应画分形（如谢尔宾斯基三角形）：
                                         it = iterate([A, B, C] -> [A, D, F], [A, B, C] -> [D, B, E], [A, B, C] -> [F, E, C], depth=5, onlyLast=true)
                                         onlyLast=true 时只显示最后一层（原图照常显示）；showPoints=true 时副本里也画点（默认不画）；各组原象点必须相同

    ## 标注、参数
    ang = angleMark(A, V, C)             ∠AVC 的角标记（从 VA 逆时针转到 VC；90° 自动画直角符号）；radius=20 为大小（像素）
    T = text(x, y) [label="\text{文字} \frac{a}{b}"]   文本，内容写在 label 里（LaTeX，中文直接写）
                                         动态数值：label="|AB|={{len(A,B):2}}"，还有 angle(A,B,C)、area(poly)、
                                         perimeter(…)、radius(c)、slope(l)、x(A)、y(A)、len3d、angle3d，
                                         以及数列第 k 项 a(5) 与前 k 项和 S_a(5)（单个数列也可简写 S(5)）
    k = slider(value, min, max, step, x, y)  滑块，名字 k 即变量；x、y 为滑块在画布上的位置
    L = locus(P, D)                      D（线上 / 圆上的点或滑块）运动时 P 的轨迹；samples=300
    ink1 = ink(x1, y1, x2, y2, …)        手写批注（世界坐标点列）；荧光笔加 highlighter=true
    b1 = button("辅助线", toggle, A, B, l1, x=-5, y=4)
                                         操作按钮：点击执行演示动作（x、y 为按钮左上角坐标，默认 0, 0）
                                         toggle：显示/隐藏目标；只写一个标题自动加“显示/隐藏”前缀，可加 alt="隐藏辅助线" 分别指定
                                         animate：button("动", animate, P) 开始/停止目标（动点、滑块）的动画
                                         move：button("", move, P, Q, duration=1, return=true) 平滑移动自由点 P 到目标点 Q，再点回原位
                                         series：button("演示", series, b1, b2, simultaneous=false) 依次（或同时）执行其他按钮

    ## 立体几何
    S = solid(cuboid, width=4, depth=3, height=3)
        类型：cuboid prism pyramid cylinder cone frustum sphere
        参数：x y（底面中心位置）width depth height radius topRadius sides angle ratio dashHidden
        cuboid、prism、pyramid 还可以写 base="x,y x,y …"（底面顶点，凸多边形，俯视逆时针，替代 radius、sides）
        除球以外都可以写 shift="x,y"（上底 / 顶点的水平偏移：斜棱柱、斜圆柱；棱锥 PA⊥底面时写 A 的底面坐标）
        keepShape=true：保形，在 App 里拖动时只改大小
        默认斜二测（angle=45, ratio=0.5；旋转体为 angle=90, ratio=0.35）。
        顶点会自动生成并命名：长方体 / 棱柱 A B C D A_1 B_1 …；棱锥 A B C … P；
        圆柱 / 圆台 O O_1；圆锥 P O；球 O。之后可以直接引用这些名字。
    V = vertex(S, i)                     第 i 个顶点（只有想自定义顶点名字 / 样式时才需要写）
    E = edgePoint(S, i, j, t)            顶点 i、j 之间的棱上，比例 t
    Q = surfacePoint(S, angle, t)        圆柱 / 圆锥 / 圆台表面：方位角（弧度，0 在右、π/2 在后），t 为高度比例
    sec = section(P, Q, R)               过三点的截面

    ## 独立三维画板（与二维脚本分开）
    scene("原题")                         开始一个场景，名字在各场景独立；current=true 指定当前场景
    view(preset=oblique)                  斜二测（球会画成椭圆，有球时用 isometric）；其他预设 front、side、top、isometric
    view(yaw=45, pitch=30, scale=50, cx=0, cy=0, cz=0, distance=15)  自由视角（度），省略透视距离时默认平行
    axes3(show=true, grid=false, ticks=false, step=1, negative=false, extent=1, dashHidden=true)
        默认只画正半轴，长度随图形自动；maxx=4, maxy=4, maxz=4 改为固定长度；negative=true 加画负半轴；extent 为显示平面片的半边长
    a = slider(2, 0, 5, 0.1, 20, 30)     值、最小、最大、步长、屏幕 x 和 y
    A = point3(1, 2, "a+1")              坐标可引用滑块、度量
    s = segment3(A, B)   l = line3(A, B)   r = ray3(A, B)   v = vector3(A, B)
    p = plane(A, B, C)   q = planePointLine(P, l)   g = polygon3(A, B, C)
    M = midpoint3(A, B)   D = division3(A, B, n, k)   E = onLine3(l, t)   F = onPlane3(p, u, v)
    X = intersectLines(l, m)   Y = intersectLinePlane(l, p)   h = intersectPlanes(p, q)
    L = perp3(P, p)（垂直于面）   m = perpLine3(P, l)（垂直于线）   H = foot3(P, p)（目标也可为线）
    b = parallel3(P, l)   f = parallelPlane(P, p)   j = planePerpendicular(P, l)
    c = cube(A, 2)   c = box(A, 长, 宽, 高)   c = prism3(A, 边数, 半径, 高)   c = pyramid3(A, 边数, 半径, 高)
    c = cylinder3(A, 半径, 高)   c = cone3(A, 半径, 高)   c = frustum3(A, 下半径, 上半径, 高)   c = sphere3(A, 半径)
        A 是底面中心或球心；也可用 none 加 ox、oy、oz 指定固定中心。ax、ay、az 指定轴向，默认 (0,0,1)
    c = prismFrom(g, 高)   c = prismFrom(g, vector=v)   c = pyramidFrom(g, P)   sec = section3(c, p)
    n = net3(c, 0.5)   n = net3(c, "t", pattern=3)   展开图，进度从 0（合上）到 1（展平），剪法编号从 0 起
    S = circumsphere3(c)   S = insphere3(c)   外接球、内切球：参数是一个立体，也可以是四个点 circumsphere3(A, B, C, D)；不存在时不画
    O = center3(S)                        球心
    b = complete3(c)                      补形：三条棱两两垂直、对棱相等等情况的棱锥补成长方体，只有一条侧棱垂直于底面的补成直棱柱
    V = vertex3(c, i)   U = onEdge3(c, i, t)   W = onFace3(c, i, u, v)   下标从 0 起，面内参数沿首顶点的两条邻边
    f = surface3("x^2-y^2", -2, 2, -2, 2) 曲面 z = f(x, y)：式子、x 的范围、y 的范围；grid=12 每个方向的网格线数（0 不画），下同
    f = paramSurface3("2cos(u)", "2sin(u)", "v", 0, "2pi", 0, 3)   参数曲面 (x, y, z)(u, v)：u 的范围、v 的范围
    f = revolve3("sqrt(t)", "t", 0, 4)    旋转曲面：到 z 轴的距离、高度都写成 t 的式子，t 的范围；后面可以再写转过的角度，默认 0, 360
    C = curve3("2cos(t)", "2sin(t)", "t/3", 0, "4pi")   空间曲线，参数 t
    C = sectionCurve3(f, p)               曲面和平面的交线
    P = hit3(l, f, 0)                     直线和曲面（或空间曲线和平面）的第几个交点，从 0 起
    P = onSurface3(f, u, v)   P = onCurve3(C, t)   曲面、曲线上的点，参数值（z = f(x, y) 的 u、v 就是 x、y）
    p = planePatch(3, 4)                  一块平面 α：纵深 3、左右 4，中心用 ox、oy、oz，法向用 ax、ay、az（默认水平）
    k = angleMark3(A, V, C)               ∠AVC
    k = angleMark3(l, m)                  作出空间的角并标记：两条线（异面时自动平移）、一线一面、两个面（二面角）
                                          标注写 [label="{{angle3(k)}}°"] 显示度数；angle3(k) 对二面角给出真正的二面角（可以是钝角）
    F = frame3(A, B, D)                   建空间直角坐标系：以 A 为原点，AB、AD 为 x、y 轴正方向，z 轴由右手定则确定；也可写四点 frame3(A, B, D, A1)
    n = normalVector(p1)                  平面或多边形的法向量（方向尽量取整）；也可指定起点 normalVector(p1, A)
    T = text3(20, 50, "体积 {{volume(c)}}")  屏幕文本。对象支持下方的样式、标注、隐藏及锁定属性
    度量：x(a)、y(a)、z(a)（点、线段或向量，可加第二个参数坐标系如 x(A,F)）、dot3(a,b)、dot3(a,b,F)、angleVec(a,b)（0…180°）、norm3(a)、
    dist(A,B)、dist(A,l)、dist(A,p)、dist(l,m)、angle3(l,m)、angle3(l,p)、angle3(p,q)（度）、volume(c)、surface(c)（表面积）、radius(S)（球、圆柱、圆锥的半径）、area(g)、area(sec)

    ## 属性（方括号里，都可省略）
    color=#d93a33（或 red blue green orange purple gray black、rgba(r,g,b,a)）
    width=2   dash=dashed|dotted|solid   size=4（点的大小）  hollow=true（空心点）  outline=black（点的外圈颜色）   fill=0.2（填充透明度）
    pattern=hatch|backHatch|crossHatch|horizontal|vertical|dots|solid（填充样式：斜线、反斜线、交叉线、横线、竖线、点、纯色；图案时 fill 控制线的深浅，0.25 以上为实线）
    right=false（角标记 90° 时不画直角符号；right=true 总画）  marks=1（线段等长标记数 / 角标记弧数）  dot=false（点不画圆点，仍可拖动）  arrow=1.5（向量箭头大小）
    label="A_1"（标注的 LaTeX）  showLabel=false  fontSize=20  labelColor=#…  labelDx=6 labelDy=6（标注偏移，像素）
    autoLabel  hidden  locked  name="真实名字"
    showWhen="a > 1"                     条件成立时才显示；可写 0 < a <= 3、"a > 1 且 dist(A,B) < 2"、"a = 1 或 a = 2"，滑块、测量都能用
    动画（滑块、线上 / 圆上 / 曲线上 / 棱上的点；写了任何一个就加进运动控制台，只写 anim 为默认设置）：animDir=bounce|forward|backward（往返 / 正向 / 反向，圆上默认逆时针绕圈）
    animSpeed=1（1 为中速：点每秒在屏幕上走约 100 点，滑块 4 秒一趟）  animOnce（只播放一次）
    animFrom=0 animTo=2（滑块只在这一段里动）  autoplay（打开文件时自动播放）

    ## 例子：三角形的外接圆
    A = point(-1, 2.5)
    B = point(-3, -1.5)
    C = point(3.5, -1.5)
    c = segment(A, B)
    a = segment(B, C)
    b = segment(C, A)
    m1 = perpendicularBisector(A, B) [color=gray, width=1, dash=dashed]
    m2 = perpendicularBisector(B, C) [color=gray, width=1, dash=dashed]
    O = intersection(m1, m2)
    k = circle(O, A) [color=blue]
    """#
}
