# GeoSketch Windows 桌面版

网页版（`web/`）当界面，外面套一个 WebView2 窗口。这里只做网页做不了的事：

| 文件 | 内容 |
|---|---|
| `Program.cs` | 启动、单进程多窗口、打开文件 |
| `MainWindow.cs` | 一个窗口：载入网页，处理网页发来的请求（打开、存储、关闭前提醒……） |
| `ClipboardBridge.cs` | 系统剪贴板、文件关联 |
| `Formats.cs` | GVML、位图的拼装，不碰系统接口 |
| `wsd-header.bin` | EduEditer 文件固定的开头，和 exe 放在一起。不要写回代码里：exe 里有大段 base64 容易被杀毒软件误报 |
| `Updater.cs` | 下载新版的安装程序、核对、运行；查有没有新版在网页那边（`app.js` 的 `checkUpdate`）。试的时候用 `--dev` 启动，环境变量 `GEOSKETCH_UPDATE` 指到本机的假发布 |
| `McpCheck.cs` | “检查 MCP.bat”：画图、PDF、动画、识图各试一次，结果和做出来的文件放进一个文件夹 |
| `bridge.js` | 给网页的接口 `window.geoNative`，网页里的用法见 `web/site/app.js` |

C#，.NET Framework 4.8（Windows 10/11 自带），所以程序很小、不用装运行库，在 Mac 上也能编译：

- `web/build.sh`，再 `windows/build.sh` → `build/GeoSketch-Windows.zip`（免安装）和 `build/GeoSketch-Setup.exe`（安装程序，里面就是这个压缩包；界面在 `setup/`，安装和卸载在 `Install.cs`；`/S` 不显示界面，`/D=文件夹` 指定位置）
- 需要 .NET SDK 8，默认在 `build/dotnet/` 里找
- MCP：`geosketch-mcp.exe`（`mcp/`；`GeoSketch.exe --mcp` 是同一份代码），不用 WebView2：
  - `kernel/`：把网页版的 `geo.wasm` 翻译成 C（`wasm2c.py`），再用编译网页版的那套工具链里的 clang、lld 编成 `geosketch-kernel.dll`（约半分钟，内核没变就跳过）。公式引擎是 QuickJS + MathJax，打包时先启动好，把内存存进 DLL（`snapshot.mjs`）。`rt.c` 接住越界、除以零、嵌套太深，不会带崩程序。
  - `Kernel.cs` 调用它，并提供网页里 `web/site/host.js` 做的事：`Formulas.cs` 拆公式，`Painter.cs` 用 GDI+ 画 PNG、量文字，`McpFiles.cs` 读写文件。改了 `host.js` 的画图指令、接口，这里要跟着改。
  - `Pictures.cs` 打开图片、PDF，认字（WinRT，运行时按名字找，编译不用引用）；`Movie.cs` 写 MP4（Media Foundation）。网页里没有这几样，`host.js` 只回一句说明。
  - `Mcp.cs` 收发消息；`SharedStore.cs` 是和画板窗口共用的设置、模板。
  - 测试：`node windows/tests/mcp.cjs`（真的 exe，27 个工具、乱填参数；在 Mac 上用 Wine，见文件开头），`node web/tests/mcp.cjs`（同一个内核在浏览器里，再看窗口有没有跟着变）。
- 格式的测试：`dotnet run --project windows/tests -- samples/png-with-metadata.png <输出文件夹>`
- `GeoSketch.exe --dev`：可以用 F12

## 剪贴板

写：`GeoSketch Objects`（图形数据）→ `Art::GVML ClipFormat`（Office、WPS 的格式，保留原 PNG 和分辨率，纯绘图另附 SVG 矢量图）→ `PNG`（原样，带数据和分辨率）→ `CF_DIB`（像素里也藏了数据）。
设置里选了拷贝为 SVG 时：`GeoSketch Objects` → `image/svg+xml` → `CF_UNICODETEXT`（SVG 源码），不放图片，否则 Affinity 等软件会粘成图片。
读：同样的顺序，中间多一个 RTF。GVML 里是原图，所以在 Word、WPS 里缩放过的图拷回来仍能还原。
