# GeoSketch 鸿蒙电脑版

面向鸿蒙电脑（`2in1`）的 DevEco Studio 工程。ArkWeb 离线加载画板，键鼠操作、绘图内核和公式输入沿用原版。ArkTS 负责系统窗口、文件选择、剪贴板、视频写入和 AI 助手的网络请求。

## 在 Windows 上构建

使用 Windows 版 DevEco Studio，安装 HarmonyOS SDK 26.0.1。工程的最低兼容版本是 API 18。以下命令在仓库根目录的 PowerShell 中运行。

1. 从 [Releases](https://github.com/Allen-Lofy/GeoSketch/releases) 下载与当前源码版本一致的 Windows 压缩包，解压到仓库外。下例使用 `v0.3.9`，请把最后一个参数改成解压后含有 `geo.wasm` 和 `icon.png` 的目录。
2. 生成 ArkWeb 离线页面、应用图标和许可证文件。

```powershell
$node = "C:\Program Files\Huawei\DevEco Studio\tools\node\node.exe"
& $node .\harmonyos\board\build.mjs "D:\GeoSketch-Windows-0.3.9\GeoSketch\site"
```

3. 用 DevEco Studio 打开 `harmonyos` 目录，选择 `entry` 和电脑模拟器（如 MateBook Pro），编译运行。真机调试需要自行配置签名。

若已有 [Web 构建产物](../web/README.md) `build/web-dist`，可省略命令的最后一个参数。修改画板源码或更新上游版本后，请重新运行脚本。脚本使用 Node.js 内置模块，直接读取仓库中的 `web/site`、MathJax、MathLive 和 Giac，无需下载 npm 依赖。

## 版本与发布

构建脚本优先读取 `GEOSKETCH_VERSION`，其次取当前提交可达的最近版本标签。源码压缩包没有 Git 标签时使用 `AppScope/app.json5` 中的版本。应用、两个 oh-package 清单、设置面板和平台信息共用该版本。鸿蒙的 `versionCode` 按 `主版本 × 1000000 + 次版本 × 1000 + 修订号` 计算，次版本和修订号各占三位。

当前 DevEco 工具链的 OHPM 模块版本校验要求主版本大于零。与上游同步为 `0.3.9` 时，`entry` 会触发一条版本警告，仍可构建 HAP。此工程无需将 `entry` 作为独立的 OHPM 包发布。

工程名和应用包名为 `com.allenlofy.geosketch`，画板文件类型为 `com.allenlofy.geosketch.board`。真机调试时，请使用与该包名匹配的 Profile。仓库不包含签名、密钥或应用安装包。关于再分发、名称和图标，请参阅 [LICENSE](../LICENSE) 和 [补充说明](../LICENSE-ADDITIONAL.md)。

## 验证要点

- 在两扇窗口之间复制图形，保存并重新打开 `.geosketch`，确认关闭未保存的画板时可取消操作。
- 在公式输入框中使用 MathLive，检查函数零点和定积分的 Giac 精确值。首次加载 Giac 需要等待 WebAssembly 编译完成。
- 选取有运动对象的画板，导出 MP4 并检查播放和取消录制。编码能力取决于设备的 WebCodecs 和 H.264 支持。
- AI 助手需要用户自行配置服务商。提问时会向所选服务发送请求和相关画板内容。仅支持 HTTPS 和设备回环地址的 HTTP 服务。独立浏览器预览没有鸿蒙系统桥接能力。
