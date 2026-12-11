# GeoGebra 源码学习笔记

2026-12-09 读的是 https://github.com/geogebra/geogebra 的 main 分支。下文的路径都相对于 `source/shared/common/src/main/java/org/geogebra/common/`。

**许可**：源码是 EUPL 1.2，每个文件头都写着“只能在兼容的项目里按 EUPL 1.2 使用”。GeoSketch 是 AGPL-3.0。所以这里只记思路，实现一律用 Swift 自己写，不复制代码。如果哪天确实要搬代码，先核对 EUPL 附录的兼容许可清单，再在文件头和 THIRD-PARTY-NOTICES.md 注明出处。

## 一、总体：和 GeoSketch 很像

GeoGebra 的内核也是“构造图”：

- 每个对象（`GeoElement`）由一个算法（`AlgoElement`，比如 `AlgoMidpoint`）根据输入对象算出来；
- 自由对象没有算法；
- 改动一个对象时，按依赖关系向下更新（`updateCascade`）。

这和 GeoSketch 的 `Definition` 加 `Solver` 是同一个思路，所以两边的文件可以互相转换。

不同的地方：

| | GeoGebra | GeoSketch |
|---|---|---|
| 一个算法的输出 | 可以有多个（`Polygon(A,B,C)` 同时输出多边形和三条边） | 一个定义一个对象 |
| 对象怎么写出来 | 命令和表达式（`Midpoint(A,B)`、`f(x)=x^2`），输入框就是命令行 | 工具和右键菜单为主，构造脚本为辅 |
| 交点的序号 | 拖动时会跟踪：按上一帧的位置重新配对（见下文第三节） | 固定的序号 `branch` |
| 符号计算 | 内置 Giac（体积大） | 自己写的 `Symbolic`、`ExactValue`，只管常见的情况 |

## 二、文件格式（.ggb）和兼容方案

### 格式

`.ggb` 是 zip 包，主要文件是 `geogebra.xml`。另外还有 `geogebra_thumbnail.png`（缩略图）、`geogebra_defaults2d.xml`（默认样式）、`geogebra_javascript.js`（脚本）。格式有公开的 XSD：仓库里的 `doc/xsd/ggb.xsd` 和 `common.xsd`。读文件的代码在 `io/MyXMLHandler.java`、`io/ConsElementXMLHandler.java`。

`<construction>` 里按顺序排着三种东西：

```xml
<element type="point" label="A">            <!-- 自由对象：直接给坐标和样式 -->
  <show object="true" label="true"/>
  <objColor r="77" g="77" b="255" alpha="0.0"/>
  <coords x="1.54" y="1.78" z="1.0"/>       <!-- 齐次坐标 -->
  <pointSize val="5"/>
</element>
<command name="Circle">                     <!-- 由命令得到的对象 -->
  <input a0="A" a1="B"/>
  <output a0="c"/>
</command>
<element type="conic" label="c">            <!-- 紧跟着写这个输出的样式和当前的计算结果 -->
  <lineStyle thickness="5" type="0"/>
  <matrix A0="1" A1="1" A2="0.335" A3="0" A4="-1.54" A5="-1.78"/>
</element>
<expression label="f" exp="x^2 - 1"/>        <!-- 用表达式定义的对象，后面也跟着 element -->
```

要点：

- **命令名用内部的英文名**，和界面语言无关。有几个和现在的英文界面名不一样：轴对称是 `Mirror`（界面叫 Reflect），垂线是 `OrthogonalLine`，中垂线是 `LineBisector`，角平分线是 `AngularBisector`，圆弧是 `CircleArc`，扇形是 `CircleSector`，过三点的弧是 `CircumcircleArc`。
- **每个对象都存了当前的计算结果**：点的 `coords`、直线的 `coords`（ax + by + c = 0）、圆锥曲线的 `matrix`。所以就算某条命令我们不认识，也能按存下的结果把它画成一个固定的图形。
- 样式：
  - 颜色 `objColor`；
  - 线 `lineStyle`：粗细 `thickness`、线型 `type`（0 实线，其他是各种虚线）；
  - 点 `pointSize` / `pointStyle`；
  - 显示 `show object / label`、标签 `labelMode`、标题 `caption`；
  - `fixed`、`auxiliary`、`layer`。
- 滑块：`type="numeric"` 或 `"angle"` 的 element，里面有 `<slider min max width x y fixed horizontal/>`、`<value val/>`、`<animation step speed type playing/>`。
- 视图：`<euclidianView>` 里的 `<coordSystem xZero yZero scale yscale/>`、坐标轴和网格的开关。
- 线上的点：`<command name="Point"><input a0="c"/>`，element 里同时存了坐标。参数可以由坐标反算，不用解读它的路径参数。

### 兼容方案：先做“导入”，以后再做“导出”

1. **读包**：zip 用现有的 `Docx` 里的读取代码（三个平台共用）。XML 自己写一个小解析器：只需要元素、属性、文本。不用 Foundation 的 `XMLParser`，因为网页版（wasm）不一定有。
2. **逐条转换**：按顺序读 `command`、`expression`、`element`，用标签名（A、B、c）建立对应关系，翻译成我们的 `Definition`。第一版要覆盖的命令：

   | GeoGebra | GeoSketch |
   |---|---|
   | 自由点、`Point(路径)` | `freePoint`、`pointOnLine` / `pointOnCircle` / `pointOnCurve`（参数由存下的坐标反算） |
   | `Midpoint`、`Center` | `midpoint`；圆心取圆的定义里的点 |
   | `Intersect`（两个对象加序号） | `intersection`：**序号不直接照搬**，算出我们所有的候选交点，取离存下的坐标最近的那个 |
   | `Segment`、`Ray`、`Line(A,B)`、`Vector` | `lineThrough` 的四种 |
   | `Line(A, l)`、`OrthogonalLine`、`LineBisector`、`AngularBisector`、`Tangent` | `parallel`、`perpendicular`、`perpendicularBisector`、`angleBisector`、`tangent` |
   | `Circle(O,A)`、`Circle(O,r)`、`Circle(A,B,C)`、`Incircle` | `circle`、`circleRadius`、`circle3`、`incircle` |
   | `CircleArc`、`CircleSector`、`Semicircle`、`CircumcircleArc` | `arc`（后两个要换算） |
   | `Polygon(A,B,C,…)` | `polygon`。输出里的各条边另建 `lineThrough` 线段，按 GeoGebra 的名字命名 |
   | `Polygon(A,B,n)`（正多边形） | `regularVertex` 加 `polygon` |
   | `TriangleCenter(A,B,C,k)`、`Centroid` | `triangleCenter`（k = 1 内心、2 重心、3 外心、4 垂心） |
   | `Ellipse`、`Hyperbola`、`Parabola` | 同名定义 |
   | `Rotate`、`Mirror`、`Translate`、`Dilate` | `transformed` |
   | `Locus` | `locus` |
   | `Angle(A,B,C)` | `angleMark` |
   | `f(x) = …`、`Curve(...)` | `function`、`parametric`：表达式要翻译（`If(条件, a, b)` 分段、`pi`、`ℯ`、`°`、隐式乘法等） |
   | 滑块 | `slider`（范围、步长、位置、动画设置） |
   | 文本、图片 | `text`、`image` |

3. **不认识的命令就按结果导入**：点按坐标变成自由点，直线和圆按存下的方程变成固定的图形，其他画不出来的列出来。导入完给一个报告：“共 N 个对象，M 个只按位置导入（命令：…）”。
4. **导入后核对**：用我们的求解器算一遍，和文件里存的结果逐个比较。差得多的（比如交点选错了一支）自动换支或改成按结果导入，不让图形悄悄变样。
5. **样式和视图**：颜色、粗细、虚线、点的大小、显示 / 隐藏、标签和标题、坐标系的原点和比例、坐标轴和网格都照搬。粗细和点大小要定一个换算表。
6. **不支持的**（导入时提示）：3D 视图、CAS、表格、脚本（GGBScript / JavaScript）、复选框控制的显示条件（等第 7 批的按钮做完可以接上）。
7. **入口**：打开文件时认 `.ggb`；也可以拖进画板。三个平台共用一份代码。
8. **测试**：用 GeoGebra Classic 自己画一组典型图当测试文件（尺规作图、函数、圆锥曲线、变换、滑块动画），放进 `Tests/`。geogebra.org 上别人的作品是非商业许可，只能自己本地试，不放进仓库。

**导出 .ggb**（以后再做）：把我们的定义翻回命令。GeoGebra 没有对应命令的（挖空填充、等分点、立体图形等）按结果导出为固定图形。用处是方便把图给用 GeoGebra 的人。

估计：导入的解析和常见命令 3–4 天，核对、按结果导入和报告 1 天，样式、视图和打开入口 1 天。导出 2–3 天。

## 三、值得学、也值得改进我们自己的地方

### 1. 拖动时交点不互换（优先）

- **GeoGebra**（`kernel/algos/AlgoIntersectConics.java` 的 `computeContinuous`、`kernel/PointPairList.java`）：
  - 每次重算时，记住上一次各交点的位置；
  - 把新算出的交点和旧的配对，使距离的平方和最小；
  - 暂时消失的交点也记着旧位置，并按消失了多久（age）降低权重，重新出现时还能接回原来的名字；
  - 第一次算（包括刚打开文件）时按固定顺序。
- **我们**（`Solver.swift` 的 `.intersection`）：直接取 `intersections(a, b)[branch]`。候选交点的顺序一变，交点 C、D 就会互换，或者跳到另一支上。
- **要做**：
  - 先写测试，找出哪些组合拖动时会跳（圆和圆、直线和圆锥曲线、圆锥曲线和圆锥曲线、函数和函数）；
  - 再在编辑器里给交点加一份“上一帧的位置”（只在运行时有，不进文件），拖动时按最近距离重新配对；
  - 松手时把配对结果写回 `branch`，保证存盘、撤销以后图不变。

### 2. 函数图像的自适应采样

- **GeoGebra**（`euclidian/plot/CurveSegmentPlotter.java`）：
  - 对参数区间不断二分；
  - 停止条件：相邻两点在屏幕上相距不超过 10 像素，并且相邻两段的夹角不超过 10°；
  - 最多二分 16 层；
  - 遇到没有定义的点，就在附近继续二分，找有定义的部分；
  - 另外检查连续性，两点之间有跳跃就断开。
- **我们**（`Renderer.sample`）：每 1.5 像素取一个点，跳跃处二分断开。直线也取很多点，浪费；很陡或振荡很快的地方（`sin(1/x)`、`x^100`）又不够。
- **要做**：换成“按距离和弯曲程度二分”的采样，保留现在找跳跃间断的 `jump`。第 10 批的分段函数和周期函数也会受益。

GeoGebra 还有一套更稳的区间算术画法（`kernel/interval/`）：对一个 x 区间算出 y 的范围，靠它判断渐近线和定义域边界。工作量大，先不做，记着。

### 3. 零点、极值点

- **GeoGebra**（`kernel/algos/AlgoRoots.java`、`AlgoExtremumMulti.java`）：
  - 只在当前看得见的范围里找；
  - 采样数按屏幕像素定，数出的根的个数不稳定时加密再试；
  - 精确的值用 Brent 法求。
- **我们**（`FunctionFeatures.swift`）：
  - 固定在 [−100, 100] 里，用 8000 个采样点；
  - 范围以外的零点找不到；
  - 振荡很快的函数（如 sin(1000x)）会漏掉；
  - 二分和黄金分割要迭代 80 次。
- **要做**：
  - 范围改成“定义域 ∩（可见范围放宽一些）”；
  - 采样数按像素和函数的变化程度来定；
  - 求精用 Brent 法，更快更准。

### 4. 动画（第 9 批用）

- **GeoGebra**：
  - 滑块每帧的步长是“范围 × 速度 ÷ (10 秒 × 帧率)”，`kernel/geos/GeoNumeric.java` 的 `doAnimationStep`；
  - 线上的点把位置换成 0–1 的“标准化参数”来动，无限长的直线也映射进这个范围（`PathNormalizer`），所以动起来不是按长度匀速；
  - 帧率按计算耗时在 6–30 帧之间自动调；
  - 方式有往返、递增、递减、递增一次。
- **结论**：动画方式和自动调帧率照着学；线上的点按屏幕距离匀速，这一点学几何画板，比 GeoGebra 的做法好。

### 5. 轨迹

- **GeoGebra**（`kernel/algos/AlgoLocus.java` 加 `PathMoverGeneric.java`）：驱动点沿路径走的步长是自适应的。算出的轨迹点相距太远（在屏幕上）就把步长减半，太近就加大；两头无限长的路径会特殊处理。
- **我们**：`locus(tracer:driver:samples:)` 用固定的采样数，轨迹弯得急的地方不够细，平缓的地方又浪费。
- **要做**：改成按屏幕距离自适应，和第 2 条的采样共用一套思路。

### 6. 数列、迭代（第 8、10 批用）

- `kernel/algos/AlgoSequence.java`：`Sequence(表达式, 变量, 起, 止, 步长)`，把变量依次代入表达式，生成一个列表。生成的列表里的对象可以是点、线段、多边形，所以“一串图形”也用它画。
- `AlgoIteration.java` / `AlgoIterationList.java`：反复代入一个函数，得到 x₀、f(x₀)、f(f(x₀))……
- **借鉴**：我们的“数列”对象可以从一开始就允许“每一项是一个图形”。这样以后做迭代、做一串点或线段，都能复用同一套东西。

### 7. 表达式

- 语法写在 `kernel/parser/Parser.jj`（JavaCC），树在 `kernel/arithmetic/ExpressionNode.java`，运算种类在 `kernel/arithmetic/Operation`。
- 支持的写法比我们多：`If(条件, 值, 否则)` 分段、`x ≤ 2` 这样的不等式、列表、隐式乘法，以及大量内置函数。
- **要做**：导入 .ggb 时写一个“GeoGebra 表达式 → 我们的表达式”的翻译。第 10 批做分段函数时，语法可以考虑兼容 `If(...)`，用过 GeoGebra 的老师会顺手。

### 8. 数值计算

| 方面 | GeoGebra | 我们 | 要做 |
|---|---|---|---|
| 精度约定 | `Kernel.java` 里分几档：`STANDARD_PRECISION` 1e-8（一般比较）、`MIN_PRECISION` 1e-5（宽松，滑块取整等）、`MAX_PRECISION` 1e-12；比较大小、判断相等都走 `util/DoubleUtil.java`（`isEqual`、`isZero`、`isGreater`，有绝对误差也有相对误差 `isRatioEqualTo1`） | 只有一个 `geoEpsilon = 1e-9`，其余各处自己写阈值 | 定几档精度、统一比较函数；尤其是“相切 / 重合 / 平行”的判断要用相对误差，图形放大缩小时才稳 |
| 多项式求根 | `kernel/EquationSolver.java`：先去掉零根和高次的零系数；1 次直接算；2 次用《Numerical Recipes》里不丢精度的写法（一个根用 (−b ± d)/2a，另一个用 2c/(−b ± d)）；3 次、4 次用公式（4 次改自 GSL 的 quartic）；更高次用 Laguerre 法求全部根 | 直线和圆、直线和圆锥曲线是解析解；其他组合（圆和椭圆、两条圆锥曲线、函数和曲线）都走 `Conic.swift` 的 `numericIntersections`：采样找变号再二分 | ① 二次方程改成不丢精度的写法；② 圆锥曲线和圆锥曲线改为解析：化成一元四次方程求根，能正确得到**相切**的交点（变号法会漏掉相切，因为相切时不变号）；③ 函数和直线、函数和函数：变号之外再找 \|差\| 的极小值点，补上相切的交点 |
| 根的“取整校正” | `DoubleUtil.checkRoot`：算出 0.29999998 这样的根时，试着取整成 0.3、或者化成分母不大于 20 的分数（如 1/3），代回去误差更小就用取整后的值 | 没有 | 零点、极值点、交点、测量值都可以这样校正，显示更干净，也方便我们的“精确值”（`ExactValue`）识别 |
| 小数清理 | `DoubleUtil.checkDecimalFraction`：滑块等按 1e-5 的格子对齐，消掉 2.8000000001 这种尾巴 | 显示时按位数取整 | 滑块步进、动画取值时也做一次对齐 |
| 积分 | `kernel/cas/AlgoIntegralDefinite.java`：先试符号积分（Giac）；数值积分用 3 点和 5 点 Gauss–Legendre 比较，差得多就对半分，递归细分，调用次数有上限；手绘函数放宽 | 自适应 Simpson（`FunctionFeatures.adaptive`），算不动时退回固定 2000 段；中途有一个点没定义就整个失败 | 已做：可去间断点用两侧的平均。真正的无穷间断仍然算不出 |
| 极值 | `kernel/optimization/ExtremumFinder.java`：Brent 法（抛物线插值加黄金分割） | 黄金分割 80 次 | 换成 Brent，收敛快得多 |
| 牛顿法求根 | `AlgoRootNewton.java`：给初值时用牛顿法，失败退回 Brent | 无 | 以后做“在这附近找根”时用 |

### 9. 精确值（√3、π/4、2/3 这类怎么显示）

GeoGebra 分三层，越往上越“真”：

1. **按算式精确计算**（`kernel/arithmetic/Fractions.java`，加上 `kernel/arithmetic/simplifiers/` 里的化简，例如 `RationalizeFractionAlgo` 做分母有理化）：
   - 对象的值由算式得来时（比如半径写成 `2/3`），顺着表达式树用整数分子、分母做加减乘除和整数次幂，得到的分数本来就是精确的，不是猜出来的；
   - 根号经化简规则处理，例如 √12 / 2 → √3；
   - 遇到算不了精确值的运算（sin、ln 等）就放弃，显示小数；
   - 只在“代数区”对象打开了“符号模式”（`HasSymbolicMode`）时用。
2. **符号计算**（Giac CAS）：符号模式的对象（`GeoSymbolic`）和 CAS 窗口，用真正的计算机代数系统化简，Distance 就能得到 √13。代价是带一个很大的 C++ 库。
3. **从小数“猜”精确值**（`kernel/cas/AlgoSurdText.java` 的 SurdText 命令、`AlgoFractionText.java` 的 FractionText 命令）：
   - 先试分数：分母不超过 1000；
   - 再试“常数的整系数组合”：x = (a₁√2 + a₂√3 + a₃√5 + a₄√6 + a₅√7 + a₆√10 + a₇π) / b，用整数关系算法 **PSLQ**（Ferguson–Bailey 1992）一次找出所有整数系数，比我们逐个试快得多，也能找多个常数的组合；
   - 还有二次根式 (A + B√C)/D 等几种形式（`AlgebraicFittingType` 列了 9 种）；
   - 防误判：系数设了上限（太大就当作“认不出”），找到后再代回去算一遍，和原数相等才用。

**对比我们**（`ExactValue.swift`）：

- 我们只有第 3 层，而且是枚举（分数、a + b·c，c 取 π、√n 等常数，再加 a√b/c）。思路和 GeoGebra 的 SurdText 一样，只是枚举代替了 PSLQ。
- 猜的前提是数字本身够准（我们要求误差在 1e-10 以内）。零点、交点用 Brent 法以后够准；但极值点的位置只能精确到约 1e-8（函数在极值附近很平，这是原理上的限制），所以 x³ − x 的极值点显示 0.577，认不出 √3/3。
- GeoGebra 的 `DoubleUtil.checkRoot` 只把根校正成短小数和小分数，不校正根式。

**可以学的**：

- 第 1 层：半径、角度、滑块这类写成算式的值，按算式精确计算（整数分子分母，再加上 √n），不用猜。比较好做，也最可靠。
- 第 3 层换成 PSLQ：能认出 √2 + √3 这类多个常数的组合，也更快；系数上限和“代回去验算”照学。
- 极值点：可以先用导数的零点求（我们有符号求导，`Symbolic.derivative`），导数的零点能精确到 1e-15，再交给第 3 层去认。这比“把极值点取整成根式”更稳，不会误判。

## 四、要不要一开始就照着 GeoGebra 做

内核的思路本来就和 GeoGebra 一样，所以现在补课不晚，文件也能互通。

GeoGebra 的强项在算法细节：

- 交点跟踪；
- 自适应采样；
- 求根；
- 大量命令。

这些可以按上面的清单一项项学过来，不需要推倒重来。

它的弱项正是用户嫌繁琐的地方：

- 很多操作要在输入框里敲命令；
- 菜单和对象属性很深；
- 默认样式不适合直接放进试卷和讲义。

GeoSketch 在交互、出图（拷贝到 Word、TikZ）上的设计，应该保留自己的路子。
