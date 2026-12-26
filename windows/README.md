# GeoSketch Windows 桌面版

网页版（`web/`）当界面，外面套一个 WebView2 窗口。这里只做网页做不了的事：

| 文件 | 内容 |
|---|---|
| `Program.cs` | 启动、单进程多窗口、打开文件 |
| `MainWindow.cs` | 一个窗口：载入网页，处理网页发来的请求（打开、存储、关闭前提醒……） |
| `ClipboardBridge.cs` | 系统剪贴板、文件关联 |
| `Formats.cs` | GVML、位图的拼装，不碰系统接口 |
| `wsd-header.bin` | EduEditer 文件固定的开头，和 exe 放在一起。不要写回代码里：exe 里有大段 base64 容易被杀毒软件误报 |
| `bridge.js` | 给网页的接口 `window.geoNative`，网页里的用法见 `web/site/app.js` |

C#，.NET Framework 4.8（Windows 10/11 自带），所以程序很小、不用装运行库，在 Mac 上也能编译：

- `web/build.sh`，再 `windows/build.sh` → `build/GeoSketch-Windows.zip`
- 需要 .NET SDK 8，默认在 `build/dotnet/` 里找
- MCP：`GeoSketch.exe --mcp`（`Mcp.cs` 收发消息，`McpFiles.cs` 读写文件，工具在网页内核里）。`node web/tests/mcp.cjs` 用假的桌面程序接口在浏览器里把工具走一遍。
- 格式的测试：`dotnet run --project windows/tests -- samples/png-with-metadata.png <输出文件夹>`
- `GeoSketch.exe --dev`：可以用 F12

## 剪贴板

写：`GeoSketch Objects`（图形数据）→ `Art::GVML ClipFormat`（Office、WPS 的格式，保留原 PNG 和分辨率，纯绘图另附 SVG 矢量图）→ `PNG`（原样，带数据和分辨率）→ `CF_DIB`（像素里也藏了数据）。
设置里选了拷贝为 SVG 时：`GeoSketch Objects` → `image/svg+xml` → `CF_UNICODETEXT`（SVG 源码），不放图片，否则 Affinity 等软件会粘成图片。
读：同样的顺序，中间多一个 RTF。GVML 里是原图，所以在 Word、WPS 里缩放过的图拷回来仍能还原。
