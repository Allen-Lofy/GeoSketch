# 第三方声明 / Third-party notices

GeoSketch 使用了下列软件和字体，它们按各自的许可证发布，不受 GeoSketch 的许可证限制。

## MathJax

https://www.mathjax.org/ ，版本 3.2.2，Copyright (c) The MathJax Consortium，Apache License 2.0。用来排版标注里的公式：Mac 版在 App 里的 `Contents/Resources/MathJax`（源码仓库的 `Resources/MathJax`，许可证全文是其中的 `LICENSE`），Windows 版在安装包的 `site/vendor`（许可证全文 `site/vendor/LICENSE-MathJax-Apache-2.0.txt`）。没有修改。

## MathLive

https://mathlive.io/ ，版本 0.111.4，Copyright (c) 2017 - present Arno Gourdol，MIT License。用来做可视化公式输入（标注、文本、曲线方程的输入框），自带的 KaTeX 字体同样是 MIT License。Mac 版在 App 里的 `Contents/Resources/MathLive`（源码仓库的 `Resources/MathLive`，许可证全文是其中的 `LICENSE.txt`；`editor.html` 是 GeoSketch 自己写的外壳），网页版和 Windows 版在 `vendor/mathlive`。没有修改。

## QuickJS（只用于 Windows 桌面版）

https://github.com/quickjs-ng/quickjs ，QuickJS-ng 0.19.0，Copyright (c) 2017-2026 Fabrice Bellard、Charlie Gordon、Ben Noordhuis、Saúl Ibarra Corretgé 等，MIT License。编译在 `geosketch-kernel.dll` 里，MCP 服务用它运行 MathJax 排版公式（源码仓库的 `windows/kernel/quickjs`，许可证全文是其中的 `LICENSE`）。没有修改。

## Microsoft WebView2 SDK（只用于 Windows 桌面版）

https://www.nuget.org/packages/Microsoft.Web.WebView2 ，版本 1.0.4370.26，Copyright (C) Microsoft Corporation，BSD 风格许可证（全文和第三方声明见安装包里的 `WebView2-LICENSE.txt`、`WebView2-NOTICE.txt`）。
