# GeoSketch

一个 macOS 上的动态几何画板（类似几何画板 / GeoGebra 的作图部分），用 Swift + SwiftUI + AppKit 编写，LaTeX 标注由 [SwiftMath](https://github.com/mgriebling/SwiftMath) 渲染。

## 构建与运行

只需要 Command Line Tools（不需要 Xcode）：

```bash
./build.sh            # 生成 build/GeoSketch.app
open build/GeoSketch.app
swift test            # 运行几何内核单元测试
```

## 第一阶段已实现

- 作图：点、线段、直线、射线、圆（圆心+点 / 三点）、多边形（自动生成各边）
- 构造：中点、交点、垂线、平行线、垂直平分线、角平分线；点可落在线 / 圆上或交点处
- 动态联动：拖动自由点，依赖它的对象实时重算（依赖图 + 拓扑序）
- LaTeX：对象标注、独立 LaTeX 文本、常用符号快捷按钮、实时预览；支持中英混排（`\text{中文}`）
- 坐标轴对象：网格、刻度、数字、箭头可开关，刻度间距自动或手动，网格吸附
- 模板：8 个内置模板；可把所选对象（自动带上依赖）或整个画板存为模板，支持重命名 / 删除
- 文档：`.geosketch`（JSON），自动保存、撤销 / 重做
- 导出：PDF（矢量）、PNG（3 倍）、拷贝为 PDF；没有坐标轴时自动裁到内容范围

## 第二阶段已实现

- 表达式引擎：`+ − × ÷ ^`、隐式乘法（`2x`、`3(x+1)`、`sinx`）、`|x|`、常用函数、`pi`、`e`
- 度量与动态文本：标注里写 `{{len(A,B)}}`、`{{angle(A,B,C)}}`、`{{area(poly1)}}`、`{{x(A)}}` 等会实时更新；`{{…:3}}` 指定小数位；属性面板“测量”一键添加
- 函数图像：`y = f(x)`（可限定定义域）、参数方程；自动生成 `y = …` 的 LaTeX 标注；可在图像上取点并沿曲线拖动
- 角标记（90° 自动画直角符号，可选 1–3 条弧、显示度数）；线段等长标记
- 立体几何：长方体、棱柱、棱锥、圆柱、圆锥、圆台、球；斜二测（或正视俯视）投影，被挡住的棱 / 底面后半自动画虚线，圆锥母线与底面椭圆相切；顶点是可继续作图的点
- 作图时每次点击单独一步撤销

## 第三阶段已实现

- 圆锥曲线：椭圆 / 双曲线（两焦点 + 一点）、抛物线（焦点 + 准线）、标准方程（可用滑块参数）；测量 a、b、c、e
- 圆弧 / 扇形（圆心 + 起点 + 终点方向），弧长、圆心角、扇形面积
- 求交：直线、圆、圆弧、圆锥曲线、函数图像两两求交（函数与 x 轴交点即零点）
- 变换：平移、旋转、轴对称、中心对称、位似；可先选中多个对象再选工具；像保持构造关系（A′B′C′）；旋转角 / 位似比可用表达式和滑块
- 参数滑块：名字即变量，可用于函数、方程、旋转角、位似比、动态文本；拖动或播放动画
- 动画：滑块、线上 / 圆上 / 曲线上 / 棱上的点可自动运动；点可“追踪”留下痕迹
- 轨迹：由驱动点（或滑块）带动的点的轨迹曲线，随图形实时更新、可导出
- 立体几何进阶：棱上取点；空间长度 len3d、空间角度 angle3d；角标记按空间角度识别直角；三点截面（自动区分可见 / 不可见边）及截面面积
- 旋转体截面：在圆柱 / 圆锥 / 圆台的底面圆周、母线上取点（可拖动、可输入精确方位角和高度比例）；截出椭圆、矩形、抛物线、双曲线、三角形 / 梯形（轴截面），自动判断截面形状
- 切线：圆、圆弧、圆锥曲线、函数图像、参数曲线；点在曲线上作该点切线，在曲线外作出所有切线并标出切点；测量切线斜率、方程、切点
- 说明面板：右侧“说明”页（工具栏 ? 按钮或 ⇧⌘/），按工具分组的使用步骤和技巧，可搜索，自动显示当前工具的用法

## 第四阶段已实现

- 定长线段、圆（圆心 + 半径）、正多边形；向量与平移向量（相等向量，平行四边形法则）
- 函数图像的零点与极值点、曲线下 / 两曲线间的区域（定积分与面积）
- 输入栏（状态栏右侧）：直接输入构造脚本，可引用已有对象、省略名字、`A = (1, 2)` 简写、给已有名字赋值即重新定义
- 说明页点 ? 才显示；窗口 → 工作区：按需只显示部分工具，可自定义
- 三角形的心（外心、内心、重心、垂心，外接圆、内切圆，可带辅助线）、定角、圆规
- 点可以“不画圆点”（仍可拖动，向量终点默认如此）；向量箭头大小可调；默认工作区“常用”

## 导出 TikZ

文件 → 导出 TikZ…（⇧⌘T）：生成可粘贴进 LaTeX 讲义的 `tikzpicture`，和画布效果一致。
- 与画布用同一套几何与尺寸规则：线宽、虚线、点、标注位置、坐标轴刻度都一一对应；可调整整体大小（60% 时标注约为五号字）
- 线段、圆、椭圆、圆弧用 TikZ 原语，点用 `\coordinate (A)` 命名；函数图像、双曲线等采样后简化
- 导言区只需 `\usepackage{tikz}`（含 `\text` 时加 amsmath，含中文需 ctex）

比对工具：`scripts/tikz-compare.sh` 把 `Tests/tikz/*.txt` 里的样例分别用画布渲染和 TikZ 编译（xelatex），
在 `build/tikz-compare/<样例>/compare.png` 生成 左 = 画布、中 = TikZ、右 = 叠加（红 = 只有画布、蓝 = 只有 TikZ）的对比图。

## MCP：让 Claude 管理模板

`build.sh` 会把模板库的 MCP 服务一起打包到 `build/GeoSketch.app/Contents/MacOS/geosketch-mcp`（stdio，无额外依赖）。
它读写的就是 App 的模板文件夹（`~/Library/Application Support/GeoSketch`），App 开着时模板库会自动刷新。

接入 Claude Code：

```bash
claude mcp add geosketch -s user -- "$PWD/build/GeoSketch.app/Contents/MacOS/geosketch-mcp"
```

接入 Claude Desktop：在 `~/Library/Application Support/Claude/claude_desktop_config.json` 的 `mcpServers` 里加

```json
"geosketch": { "command": "/完整路径/GeoSketch.app/Contents/MacOS/geosketch-mcp" }
```

提供的工具：list_templates、get_template、create_template、update_template、delete_template（移到废纸篓）、
restore_template、set_favorite、validate_script、script_reference。
模板内容用“构造脚本”表示（`Sources/GeoKernel/ConstructionScript.swift`，语法见 `ScriptReference.swift`），例如：

```
A = point(-2, 0)
B = point(2, 0)
c = circle(A, B)
P = point(0, 6)
t = tangent(c, P) [color=red]
```

冒烟测试（在临时目录里跑，不碰真实模板）：`scripts/mcp-smoke.sh`

## 操作

| 操作 | 方式 |
|---|---|
| 切换工具 | V 选择、P 点、S 线段、L 直线、R 射线、C 圆、G 多边形、M 中点、I 交点、T 文本 |
| 编辑标注 | 双击对象，或在右侧属性面板点“编辑…” |
| 移动标注 | 直接拖动标注文字 |
| 平移 / 缩放 | 触控板双指 / 捏合；空格或右键拖动；⌘+滚轮；⌘0 显示全部 |
| 吸附 | 拖点时吸附网格交点、坐标轴、网格线，并与其他点水平 / 竖直对齐（粉色虚线提示，触控板轻震）；按住 ⌘ 拖动可关闭 |
| 附着 | 单独拖一个自由点靠近线 / 圆 / 交点时会吸上去，松手后附着（之后只能沿它移动）；属性面板“变为自由点”可解除 |
| 取消 / 删除 | Esc / Delete；方向键微调（Shift ×10） |

## 目录

```
Sources/GeoKernel/   纯几何内核（模型、求解、模板），无 UI 依赖，可单测
Sources/GeoSketch/   App：画布、交互、渲染、LaTeX、检查器、模板库、导出
Tests/               内核单元测试
```

用户模板保存在 `~/Library/Application Support/GeoSketch/Templates/`。
