<p align="center">
  <img src="Icon/icon_1024.png" width="120" alt="GeoSketch 图标">
</p>

<h1 align="center">GeoSketch</h1>

<p align="center">
  为数学讲义而生的几何画板（macOS · Windows）<br>
  动态作图 · LaTeX 标注 · 函数与圆锥曲线 · 立体几何 · 一键导出 TikZ
</p>

<p align="center">
  <a href="https://github.com/Allen-Lofy/GeoSketch/releases/latest"><b>⬇︎ 下载</b></a>
  &nbsp;·&nbsp; macOS 14 及以上（Apple 芯片 / Intel 通用）&nbsp;·&nbsp; Windows 10/11 测试版 &nbsp;·&nbsp; 免费 &nbsp;·&nbsp; <a href="docs/入门指南.md">入门指南</a>
</p>

<p align="center">
  交流、反馈 QQ 群：<b>972442239</b>
</p>

![GeoSketch 主界面：三角形的外接圆，标注里的正弦定理随图形实时计算](docs/images/main.jpg)

GeoSketch 是一个几何画板，专门为写数学讲义、出题、备课设计：Mac 上是原生应用，Windows 有测试版。和几何画板、GeoGebra 一样可以动态作图，又补上了做讲义时最需要的几样：**标注直接写 LaTeX**，**立体几何好画**，**图能原样导出成 TikZ** 粘贴进 LaTeX 文档。

## 拖一下，关系始终成立

<img src="docs/images/drag.gif" width="440" align="right" alt="拖动顶点，垂直平分线、外心、外接圆一起更新">

点、线、圆、垂线、平行线、中点、交点、角平分线……一步步构造出来的图形，拖动任何一个点，所有依赖它的对象都会实时重算。

- 拖点时自动吸附网格、坐标轴，并与其他点对齐；靠近线或圆会“粘”上去，变成线上的点。
- 交点、中点这类由别的点决定的点也能拖：它所依赖的、在线上或曲线上的点会沿着线跟着动。比如拖两条切线的交点，切点沿着椭圆移动，正好用来研究极点与极线。
- **智能吸附**：作图时按住 ⌃（Windows 上是 Ctrl），吸附到中点、垂足、平行、平行且相等的位置；按住 ⌘（Windows 上是 Alt），吸附水平、竖直、垂直和三角形的四心。方向碰到圆、线或曲线时，吸到两者的交点。吸附出来的是真实的几何关系，拖动后仍然成立。
- 线上、圆上、曲线上的点可以自动运动，打开“追踪”能留下轨迹，也能作出完整的轨迹曲线。

<br clear="right">

## 标注就是 LaTeX

任何对象的标注、画布上的任何文字都直接写 LaTeX，中文和公式可以混排。

把测量值写进标注，比如 `{{len(B,C)}}`、`{{angle(B,A,C)}}`、`{{area(poly1)}}`，拖动图形时数值实时更新，见上面那张图里的正弦定理。

- **可视化输入**：输入框里直接看到排好的公式，`/` 变分式、`^` 上标，打 `\` 开头的命令有补全，Tab 跳到下一个空位（基于 MathLive）。习惯写源码的可以在设置里换回纯 LaTeX。
- **自定义宏**：在 设置 → 标签 里写 `\newcommand{\R}{\mathbb{R}}` 这样的宏，标注里直接用；导出 TikZ 时自动带上宏和你附加的导言区内容（比如 `\usepackage{amssymb}`）。

## 函数、切线与积分

<img src="docs/images/tangent.gif" width="460" align="right" alt="切线沿曲线滑动，斜率实时显示">

- **曲线类型**：函数图像 `y = f(x)`、参数方程、极坐标方程、隐函数（`x³+y³=3xy`，也可以写 r、θ 的等式）、圆锥曲线方程都能画。
- **用点的坐标作参数**：式子里可以写 `x(A)`、`y(A)`、`dist(A,B)`、`angle(A,B,C)` 等，比如 `y=5x+y(A)-x(A)`；拖动点，曲线跟着变，点改名后式子也跟着改。
- **分段函数和周期函数**：逐段写表达式和区间（开闭可选），端点自动画实心点、空心点；指定一个周期区间（如 `[−1, 1)`）就能向两边重复，也可以只画在某个范围内。
- **零点和极值点**：点一下就能标出来。
- **切线**：可以作曲线上一点的切线，也可以过曲线外一点作所有切线。
- **导函数**：符号求导，化简后显示，比如 `f'(x)=\frac{x^{2}}{2}-1`，一键作出导函数图像，还能接着求二阶导。
- **定积分**：可以画曲线下或两曲线之间的区域，同时算出定积分和面积。结果能识别成精确值，比如 $\frac{7\sqrt{7}}{3}$、$e^2-1$、$\frac{\pi}{4}$，上下限可以写 √7、e、π。
- **滑块参数**：表达式里可以用滑块的名字，比如 `a x^2 + b`，拖动滑块，图像跟着变。

<br clear="right">

**输入面板**：点工具栏的“函数”，画布下方会出现输入面板，边输入边在画布上看到曲线。面板和作图工具互不影响：开着也能换工具、作图；不用时收成一行，还能接着写。
- **写法**：可视化输入，或直接写 LaTeX，比如 `\frac{3}{x^{2}+1}`、`\sqrt[3]{x}`、`\sin^{2}x`、`\log_{2}(x)`；也有取整函数 `\lfloor x\rfloor`、`\lceil x\rceil` 和小数部分 `\{x\}`。
- **右侧辅助栏**：常用曲线点一下就填好；表达式里出现新字母（如 `a`、`b`）时一键建滑块；还会列出零点、极值点和与 y 轴的交点。

![输入面板：输入的同时曲线实时画在画布上，右侧是符号键盘](docs/images/function-panel.jpg)

## 立体几何

<img src="docs/images/section.gif" width="300" align="right" alt="正方体截面随点移动变形">

- **立体图形**：长方体、棱柱、棱锥、圆柱、圆锥、圆台、球，用斜二测画法绘制，被挡住的棱自动画成虚线。
- **拖动变形**：拖顶点改形状、拖棱平移；可以变成斜棱柱、斜圆柱、不规则底面，棱锥的顶点会吸附到 PA⊥底面这样的位置。打开“保形”则只改大小；底面拖乱了可以一键变回平行四边形、矩形、正方形。
- **空间里的垂足和心**：立体上的垂线、三角形的心按空间里的真实位置算，不受斜投影影响。
- **截面**：在棱上、母线上、底面圆周上取点，过三点作截面。截面的可见和不可见部分自动区分，并给出截面形状和面积。
- **空间测量**：可以测空间中的长度和角度，比如 `len3d`、`angle3d`。

<br clear="right">

![立体几何：正方体与圆柱的截面，右侧显示截面面积、周长和形状](docs/images/solids.jpg)

### 三维画板（测试中）

菜单 **文件 → 新建三维画板**（⇧⌘N）：一块有空间直角坐标系、可以转动的画板，和上面的二维立体图形是两回事。

- **视角**：默认是课本斜二测，拖空白处自由转动，顶栏可以切到正视、侧视、俯视、等轴测；支持平行和透视投影，虚实线随视角自动更新。
- **线面图形**：单击放入平面 α，或从十一个常用图形里挑一个（线面角、二面角、三垂线定理、异面直线……）；按住往上拖就能把点抬到空中，垂足、线面交点能直接拖并留在平面里，平面拖四个角改大小，画线时自动吸到垂足，按住键吸到平行、垂直方向。
- **作图**：点、线、平面、垂线、平行线、垂足、交点、截面、各种立体，自动吸附网格、坐标轴、棱的中点、面的中心和两线的交点。
- **空间的角**：点两条线、一线一面或两个面，自动作出异面直线所成的角、线面角、二面角的平面角，并给出根式值；属性栏里可以直接改度数，图形跟着转。
- **外接球、内切球、补形**：点一下立体就作出球和球心，右侧列出半径的算法、表面积和体积；墙角、对棱相等这类三棱锥自动补成长方体。
- **三视图、展开图**：一键画出三视图，拷到二维画板或 Word；立体可以播放展开的过程，正方体的 11 种展开图都能选。
- **测量**：长度、距离、面积、表面积、体积。
- **多个场景**：一个文件里放原题、补形、辅助线等几张图。
- **放进二维画板或 Word**：点“导出 → 放进二维画板”直接放过去，之后还能换视角；不选任何对象时 ⌘C，可以粘到 Word；也能导出 PDF、PNG、SVG、TikZ（网页和 Windows 版没有 PDF）。

## 填充与等分

- **挖空填充**：圆里挖掉正方形这样的阴影，选中图形右键一下就好，面积直接显示 $9\pi-4$；也能填充公共部分。用线段围成的图形同样可以。
- **n 等分点**：线段、圆弧、圆，全部或只作第几个。

## 一键导出 TikZ

文件 → 导出 TikZ…（⇧⌘T），生成可以直接粘贴进 LaTeX 讲义的 `tikzpicture`。

- **和画布一致**：用的是和画布同一套尺寸规则，线宽、虚线、点、标注位置、坐标轴刻度一一对应，编译出来和画布上一样。
- **代码可读**：点会命名成 `\coordinate (A)`，线段、圆、圆弧用 TikZ 原生命令，方便手动修改。
- **线宽单位**：设置里可以选 pt、mm 或 px，和其他软件对得上。
- **Typst**：同一个窗口还能导出 CeTZ 代码（Typst），标注里的 LaTeX 自动换成 Typst 写法。
- **其他格式**：也能导出 PDF（矢量）、PNG、SVG，或者直接拷贝成 PDF、SVG 粘贴到别处。SVG 里每个对象一组、线条保持描边，在 Illustrator、Affinity、Figma、Inkscape 里可以接着改。⌘C 默认拷贝成 PNG，可以在设置里改成 PDF 或 SVG。白色底色导出为透明。
- **和 Word 往返**：⌘C 拷贝的图粘到 Word 里，再拷回 GeoSketch 可以接着编辑；PNG 和 .docx 也能拖回来。
- **标尺与 EE 比例**。在「设置 → 画布与导出」可打开二维标尺，选择数学单位、mm 或 cm。EE 默认每个数学单位为 10 mm，缩放画板不改变这个比例；想让大小跟着画板缩放走，打开「导出和拷贝到 EE 时跟随画板缩放」。导出 WSD 时可预览含留白的尺寸。读回 0.4.2 及以前导出的文件前，请打开「读取旧版（0.4.2 及以前）导出的 EE 图形」，用完关掉；它不影响导出。使用自定义比例的文件要按导出时的毫米数读回。
- **EE 自带的坐标轴**。导出 WSD、用「SDE Graphics」复制到 EE 时，直角坐标轴会变成 EE 自己的坐标轴，在 EE 里双击就能改；刻度跟着比例走，画板放大多少，(1,1) 都在刻度上。拷回 GeoSketch 时按刻度换算，坐标不变。小数、π 的刻度，拖动过的 O、x、y 由 GeoSketch 画好带过去；极坐标、只有一根轴的坐标系照原样画成线条。不想要坐标轴，复制前先把它隐藏。
- **网格和 EE 互通**。放在画板上的网格到 EE 里是一整个对象，能一起拖动、改色；拷回来还是能改格数、格子大小的网格。带坐标轴的网格也一样。
- **把 EE 里的图拿过来**。在 EE 里选中图形复制，回到 GeoSketch 粘贴，矩形、椭圆、圆、弧、扇形、正多边形、直线、箭头、组合都变成能改的对象；曲线变成一笔手写线，圆角矩形变成直角。不认识的图形会跳过，其余的照常读进来。
- **三维视角**。在同一页打开「限制下方视角」后，拖动视角最多转到水平面。默认关闭，仍能从下方观察立体。
- **EduEditor**：Mac 和 Windows 版都能导出 `.wsd` 文档，在 EduEditor 里是可以编辑的图形；把 `.wsd` 拖进画布（或用“插入图片…”选它），又会变成 GeoSketch 里可以编辑的对象。椭圆、手写笔迹、圆和扇形的填充目前写不进去，有分段函数的图不能导出。

![左：画布；右：导出的 TikZ 编译结果](docs/images/tikz.png)

## 模板库与 AI 助手

- **模板库**：常用图形存成模板一键插入，内置坐标系、单位圆、三角形和各种立体图形，可以收藏、分类、重命名。三维画板也有模板库：内置线面角、三垂线、二面角、外接球等 11 个，自己画的场景也能存；放进二维画板时是一张可以转视角的三维图。
- **自定义工具和插件**：选中作好的图，右键“把所选做成自定义工具”，以后依次单击已知的点就能作出同样的图。不想点的点可以设成辅助点，自动摆好。可以导出成插件文件（`.gsplugin`）发给别人。每个工具在工具栏上有自己的按钮，可以带参数、图标和快捷键；插件还能带样式、宏和工作区，装之前会列出来。插件里没有程序，不会执行代码。
- **按条件显示**：在属性栏的“显示条件”里写 `a > 1`、`dist(A,B) < 2` 这样的式子，成立时才显示。点的坐标也能写成式子，比如 `(a+1, 2x(A))`。
- **输入栏**：在设置里打开后，在状态栏写一行脚本就能作图，比如 `A = (1, 2)`、`incircle(A, B, C)`。
- **工作区与快捷键**：只显示你常用的工具，自带的工作区也能改；所有工具和命令都能自定义快捷键。
- **标签**：新建时自动标注，自动避让图形和其他标签；默认字号在设置里改，已画好的可以一次全部改。
- **检查更新**：每天最多查一次有没有新版本，可以在设置里关掉。只查询版本号，不发送个人信息。
- **AI 助手**：点右上角的 ✦，用一句话作图、改图、测量，也可以粘贴题目截图让它照着画。平面和三维画板都能用。用你自己的密钥，支持 DeepSeek、通义千问、Kimi、智谱、豆包、OpenAI、Claude、Gemini 等，以及兼容 OpenAI 格式的接口和本机的 Ollama。题目配图画成黑白讲义样式，讲定理时画带标题和图例的彩色讲解图。
- **MCP**：App 内置 MCP 服务，接入 Claude 等 AI 后，可以让它一次画一批图、照着试卷照片重画、看图检查、导出、改 .geosketch 文件、测量、整理模板，也能按你的要求调整设置和工作区。

![右侧模板库：内置的立体图形，以及自己保存的“极点与极线”](docs/images/templates.jpg)

## 更多

- **网格和坐标轴**：可以放多个，能拖动、改格数和样式，随图一起导出。
- **三角形**：外心、内心、重心、垂心，外接圆、内切圆，可以带辅助线。
- **常用作图**：定长线段、圆心加半径、正多边形、定角、圆规、向量。
- **圆锥曲线**：椭圆、双曲线、抛物线，可以用焦点画，也可以用标准方程画；能测 a、b、c、e，也能和其他曲线求交点。
- **变换**：平移、旋转、轴对称、中心对称、位似，函数图像也可以。旋转角和位似比可以绑定滑块，旋转还能直接在画布上拖。
- **右键菜单**：颜色、线型、填充、等分、变换、父子对象都在右键里；在空白处右键可以直接填充这块区域、插入或开关坐标系。
- **修剪**：像 AutoCAD 一样，点哪段删哪段（以交点为界），线段、直线、圆、圆锥曲线、函数图像都能修剪。
- **手写批注**：钢笔、荧光笔、橡皮擦，上课直接在图上圈画；iPad 上用 Apple Pencil 书写，手指照常平移缩放。
- **操作按钮**：画布上放“显示 / 隐藏辅助线”“开始动画”“移动到…”按钮，上课点一下就演示，也能把几个按钮串成一个。
- **数列**：通项或递推，画成点列、折线、竖条、数轴上的点或蛛网图，可以叠加前 n 项和，还能画极限的 ε 带并标出从第几项起落进带子。
- **迭代**：把一段作图自动重复 n 层，画谢尔宾斯基三角形、逐层内接的正方形，层数可以用滑块控制。
- **工具栏**：分栏、分组都能拖动自定义，也可以像 Photoshop 那样折叠，双击或长按换同组的工具。
- **坐标系**：可以无限延伸，也可以拖动端点有限延伸；x、y 轴的刻度间距分开设，可以写 `\pi/2`、`113/335`、`1+\sqrt{2}` 这样的式子，刻度精确地标；O、x、y 三个字可以拖动，双击改字和字号。数列自带的坐标轴点“编辑坐标轴…”就能改。
- **文档**：自动保存，支持撤销和重做；文件格式 `.geosketch`（JSON）。

## 安装

第一次用，可以先看 [入门指南](docs/入门指南.md)：安装、界面、设置在哪、Word 往返、快捷键对照、AI 密钥怎么填。软件里也有简版：第一次打开时右侧会显示“入门”，之后从 **帮助 → 入门** 或右上角的 **?** 打开。

### macOS

1. 从 [Releases](https://github.com/Allen-Lofy/GeoSketch/releases/latest) 下载 `GeoSketch-x.y.z.dmg`，打开后把 GeoSketch 拖进“应用程序”。
2. GeoSketch 没有经过苹果公证，第一次打开会被拦截：
   - 打开“系统设置 → 隐私与安全性”，在页面下方点“仍要打开”；
   - 如果提示“已损坏”，在终端运行：
     ```bash
     xattr -dr com.apple.quarantine /Applications/GeoSketch.app
     ```

### Windows（测试版）

1. 从 [Releases](https://github.com/Allen-Lofy/GeoSketch/releases/latest) 下载 `GeoSketch-Windows-x.y.z.zip`，整个解压，运行里面的 `GeoSketch.exe`，不用安装。
2. 提示“已保护你的电脑”时，点“更多信息 → 仍要运行”。
3. 需要 64 位的 Windows 10 或 11。和 Word、WPS 之间可以拷贝粘贴，拷回来仍能编辑。

## 常用操作

| 操作 | Mac | Windows |
|---|---|---|
| 入门 | 帮助 → 入门，或右上角 ? | 同左 |
| 设置 | 菜单栏 GeoSketch → 设置…（⌘,） | 右上角像两个滑块的按钮（Ctrl+,） |
| 切换工具 | V 选择、P 点、S 线段、L 直线、R 射线、C 圆、G 多边形、M 中点、I 交点、T 文本 | 同左 |
| 多选 | ⌘ 或 ⇧ 单击，或在空白处拖动框选 | Ctrl 或 Shift 单击，或框选 |
| 退回一步 | 作图途中单击右键 | 同左 |
| 编辑标注 | 双击对象，或在右侧属性面板点“编辑…” | 同左 |
| 移动标注 | 直接拖动标注文字 | 同左 |
| 平移 / 缩放 | 触控板双指 / 捏合；空格或右键拖动；⌘ 或 ⌥ + 滚轮；底部缩放划条（双击回到 100%）；⌘0 适应画面，⌥⌘0 标准视图 | 空格或右键拖动；滚轮，或 Ctrl / Alt + 滚轮；底部缩放划条；Ctrl+0 适应画面，Ctrl+Alt+0 标准视图 |
| 暂停吸附 | 按住 ⌥ 拖动 | 按住 Shift 拖动 |
| 智能吸附 | 作图时按住 ⌃（中点、垂足、平行）或 ⌘（水平竖直、垂直、四心） | 按住 Ctrl 或 Alt |
| 自由变换 | ⌘T：拖角缩放、拖边拉伸、拖圆点旋转 | Ctrl+T |
| 取消 / 删除 | Esc / Delete；方向键微调（按住 ⇧ 移动 10 倍） | Esc / Delete；方向键微调（按住 Shift 移动 10 倍） |
| AI 助手 | 右上角 ✦（⌘K） | 右上角 ✦（Ctrl+K） |
| 使用说明 | 右上角 ?（⇧⌘/），按工具分组，可搜索 | 右上角 ? |

吸附用的键和所有快捷键都能在设置里改；完整对照见 [入门指南](docs/入门指南.md#7-常用快捷键)。

## 许可证

GeoSketch 是自由软件，采用 [GNU AGPL-3.0](LICENSE)，另见[补充说明](LICENSE-ADDITIONAL.md)：

- 免费使用、学习、修改和再分发；个人、学校、老师和培训机构（包括收费教学）都可以用。
- 用它画的图、导出的图片和 TikZ 代码归你自己，可以用于任何目的，包括收费的讲义、试卷和出版物。
- 分发修改版，或者把修改版做成网站、在线服务，需要同样以 AGPL-3.0 公开源码。
- 修改版请换一个名称和图标，不要冒充官方版本。

官方下载只有本仓库的 [Releases](https://github.com/Allen-Lofy/GeoSketch/releases/latest)。用到的第三方软件和字体见[第三方声明](THIRD-PARTY-NOTICES.md)。

---

## 开发

用 Swift、SwiftUI 和 AppKit 编写，公式由 [MathJax](https://www.mathjax.org) 排版。只需要 Command Line Tools，不需要 Xcode：

```bash
./build.sh                        # 生成 build/GeoSketch.app
open build/GeoSketch.app
swift test                        # 几何内核单元测试
scripts/make-release.sh 0.2.0     # 打包通用版 DMG 到 build/release/
```

```
Sources/GeoKernel/      几何内核：模型、求解、表达式、构造脚本、模板库（不依赖 UI，可单测）
Sources/GeoSketch/      App：画布、交互、渲染、LaTeX、检查器、模板库、TikZ 导出
Sources/GeoSketchMCP/   MCP 服务（画图和设置由 App 以 --mcp-helper 方式完成；Windows 版把同一份代码编进网页内核，见 web/Sources/GeoMCP）
Tests/                  内核单元测试；Tests/tikz/ 是 TikZ 比对样例
web/                    同一份代码编译成 WebAssembly，作为 Windows 版的界面（见 web/README.md）
windows/                Windows 桌面版：WebView2 窗口、系统剪贴板、文件关联（见 windows/README.md）
```

Windows 版在 Mac 上也能编译：先 `web/build.sh`，再 `windows/build.sh`，成品是 `build/GeoSketch-Windows.zip`。

### 接入 MCP（让 AI 使用 GeoSketch）

MCP 服务打包在 `GeoSketch.app/Contents/MacOS/geosketch-mcp`（stdio，无额外依赖），读写的就是 App 的模板文件夹 `~/Library/Application Support/GeoSketch`。App 开着时，模板库会自动刷新。

```bash
claude mcp add geosketch -s user -- /Applications/GeoSketch.app/Contents/MacOS/geosketch-mcp
```

Claude Desktop：在 `~/Library/Application Support/Claude/claude_desktop_config.json` 的 `mcpServers` 里加：

```json
"geosketch": { "command": "/Applications/GeoSketch.app/Contents/MacOS/geosketch-mcp" }
```

Codex CLI（用 ChatGPT 账号登录即可，不需要 API 密钥）：在 `~/.codex/config.toml` 里加：

```toml
[mcp_servers.geosketch]
command = "/Applications/GeoSketch.app/Contents/MacOS/geosketch-mcp"
```

MCP 是通用的协议，其他支持 MCP 的客户端（Cursor、Cherry Studio 等）也照这样填命令路径。

**Windows 版**：服务就是程序自己，加参数 `--mcp`。在 设置 → AI 助手 里点“拷贝配置”，贴进客户端的 MCP 设置；手写是这样（路径换成你解压的位置）：

```json
"geosketch": { "command": "D:\\GeoSketch\\GeoSketch.exe", "args": ["--mcp"] }
```

设置、模板和开着的窗口是同一份，改了马上看到。Windows 版暂时没有识图（`read_images`、`compare_images`）、录动画（`export_animation`）和 PDF 导出。

提供的工具：

| 用途 | 工具 |
|---|---|
| 批量出图 | `draw_figures`：一次最多 100 张，检查脚本、核对数据、返回总览图，存成 PNG / PDF / SVG / TikZ / 画板；平面和三维都行 |
| 识图重画 | `read_images`（裁图、铺坐标格、认字；整页的试卷自动把图分开）、`compare_images`（和原图叠在一起比，指出差在哪） |
| 看图、导出一张 | `preview`、`export_figure`（PNG / PDF / SVG / TikZ） |
| 画板文件 | `read_sketch`、`create_sketch`、`update_sketch`（改之前自动备份到 `Backups`） |
| 改几个对象 | `edit_objects`（模板或文件，三维画板也行） |
| 动画 | `set_animation`（速度、方向、只播一次、自动播放）、`export_animation`（录成 MP4 或 GIF；三维画板可以让视角转一圈） |
| 测量 | `measure`（认得出精确值） |
| 设置与工作区 | `get_settings`、`update_settings`、`set_shortcut`、`list_workspaces`、`change_workspace` |
| 查看模板 | `list_templates`、`get_template` |
| 新建与修改 | `create_template`、`update_template`（平面图、三维图都行；三维模板存一个场景） |
| 删除与恢复 | `delete_template`（移到废纸篓）、`restore_template` |
| 收藏 | `set_favorite` |
| 脚本 | `validate_script`、`script_reference`（可以只读一类） |

还带三个提示词（在 Claude Code 里是 `/mcp__geosketch__draw` 这样的命令）：`draw` 按题目出图、`redraw` 照图片重画、`explain` 画彩色讲解图。

图形用“构造脚本”表示（语法见 `Sources/GeoKernel/ScriptReference.swift`）：

```
A = (-2, 0)
B = (2, 0)
c = circle(A, B)
P = (0, 6)
t = tangent(c, P) [color=red]
```

### TikZ 比对

`scripts/tikz-compare.sh` 把 `Tests/tikz/*.txt` 里的样例分别用画布渲染、用 TikZ 编译（xelatex），在 `build/tikz-compare/<样例>/compare.png` 生成对比图：
- 左：画布
- 中：TikZ
- 右：叠加（红色只在画布上有，蓝色只在 TikZ 里有）
