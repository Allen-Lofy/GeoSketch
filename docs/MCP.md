# 用 MCP 让 AI 直接画图

GeoSketch 自带标准的 MCP 服务（stdio）。接上以后，Claude、Cursor、Codex 等软件就能直接画图、照图重画、改画板文件。

- [Mac](#mac)
- [Windows](#windows)
- [提供的工具](#提供的工具)
- [构造脚本](#构造脚本)

## Mac

MCP 服务打包在 `GeoSketch.app/Contents/MacOS/geosketch-mcp`，不用另外安装别的东西，读写的就是 App 的模板文件夹 `~/Library/Application Support/GeoSketch`。App 开着时，模板库会自动刷新。

Claude Code：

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

其他支持 MCP 的软件（Cursor、Cherry Studio 等）也照这样填命令路径，类型选 stdio。

## Windows

服务是 GeoSketch 文件夹里的 `geosketch-mcp.exe`，不需要参数。在 设置 → AI 助手 里点“拷贝配置”，贴进客户端的 MCP 设置；手写是这样（路径换成它的位置，安装版在 `%LOCALAPPDATA%\Programs\GeoSketch`）：

```json
"geosketch": { "command": "D:\\GeoSketch\\geosketch-mcp.exe", "args": [] }
```

以前的写法（`GeoSketch.exe` 加参数 `--mcp`）也还能用。它不需要 WebView2，不打开窗口也能画图。从 0.5.3 或更早的版本更新后，先打开一次 GeoSketch 窗口，把以前的设置和模板搬过来。

安装版更新后路径不变，不用重新配置；免安装版换了解压的文件夹，要重新拷贝一次配置。

连不上时，双击压缩包里的 **检查 MCP.bat**，它会逐步检查并写明卡在哪一步；也可以把 `%LOCALAPPDATA%\GeoSketch\mcp.log` 发给我们。

用户说“打开”“显示”时，AI 会用 `open_sketch` 直接把画板开在窗口里，不需要它自己去找程序、运行命令。

打开 GeoSketch 时提示“数据文件夹正被别的程序占着”（旧版是“请求的资源在使用中 0x800700AA”），说明 AI 软件里还开着 0.5.3 或更早的 MCP：关掉那个 AI 软件，把配置换成新版的路径。

设置、模板和开着的窗口是同一份，改了马上看到。识图认字、读 PDF、写 MP4 用 Windows 自带的部件，不联网：少了某一样（精简版系统、N 版），工具会说明，图还是能读，动画可以改存 GIF。

## 提供的工具

| 用途 | 工具 |
|---|---|
| 批量出图 | `draw_figures`：一次最多 100 张，检查脚本、核对数据、返回总览图，存成 PNG / PDF / SVG / TikZ / 画板；平面和三维都行 |
| 识图重画 | `read_images`（裁图、铺坐标格、认字；整页的试卷自动把图分开）、`compare_images`（和原图叠在一起比，指出差在哪） |
| 看图、导出一张 | `preview`、`export_figure`（PNG / PDF / SVG / TikZ） |
| 画板文件 | `read_sketch`、`create_sketch`、`update_sketch`（改之前自动备份到 `Backups`） |
| 给用户看 | `open_sketch`（在 GeoSketch 窗口里打开画板文件） |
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

画出来的图可以拖动：AI 把正方形写成四个坐标点时，程序会换成“由 A、B 作出来”的写法，图形不变，拖动时一直是正方形；边上的点、交点、直角、相等记号也一样。完全按脚本画用 `style=none`。

AI 没学过 GeoSketch 的构造脚本，只能现看说明。为了少出错：

- 每个画图工具的说明里都带着最要紧的几条规矩；`script_reference` 给 `topic=examples` 是八道题目和写法的对照。
- 常见图形一行画完：`square(A, B, C, D)`、`triangle(A, B, C)`、`rectangle(A, B, C, D, 3)`、`parallelogram(A, B, C, D)`……缺的顶点作出来，边也画好。
- 顺手写的别的名字和写法也认（`circumcircle`、`foot(P, BC)`、`midpoint(BC)`、`pointOnLine(BC, t)`……），存下来的仍是标准写法。
- 画完把图里的关系列出来（哪些点能拖、谁是谁的垂足、画了哪些线），让 AI 和题目逐条对照。
- 作不出来的对象会说明原因，例如两条线平行、交点在延长线上。角的两条边写反时自动标小于 180° 的角；真要标大角，把度数写进 label。
- 字母压在线上会报出来；以前的图用 `edit_objects` 的 `relabel=true` 让全部字母重新避让。

### 核对折叠和拖动

在 `draw_figures` 的每个图项里写 `check`。已画过折痕 CD 时，沿折痕翻折写 `A′ = reflect(A,CD)`。检查距离相等、平行、垂直和共线可以这样写。

```json
{
  "name": "沿 CD 翻折",
  "script": "A=(1,2)\nC=(0,0)\nD=(4,0)\nCD=segment(C,D)\nA′=reflect(A,CD)\nH=foot(A,CD)\ns=segment(A,A′)",
  "check": ["len(C,A)=len(C,A′)", "perpendicular(A,A′,C,D)", "collinear(A,H,A′)", "len(A,H)>0"],
  "check_drag": true
}
```

`parallel(A,B,C,D)` 检查 AB 和 CD 的方向。数值关系支持 `=`、`<`、`>`、`<=`、`>=`。只有拖动时也必须保持的条件才打开 `check_drag`。它先查初始图，再在副本上小幅移动未锁定的自由点、直线或圆上的点，朝两个方向各试一次。适用于 400 个对象以内的二维图，默认关闭。抽查只能发现部分问题，仍要按题意核对条件是否齐全。

## 构造脚本

图形用“构造脚本”表示，一行一个对象，语法见 [`ScriptReference.swift`](../Sources/GeoKernel/ScriptReference.swift)：

```
A = (-2, 0)
B = (2, 0)
c = circle(A, B)
P = (0, 6)
t = tangent(c, P) [color=red]
```
