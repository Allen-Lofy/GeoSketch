# 第三方声明 / Third-party notices

GeoSketch 使用了下列软件和字体，它们按各自的许可证发布，不受 GeoSketch 的许可证限制。

## Giac

https://www-fourier.univ-grenoble-alpes.fr/~parisse/giac.html ，计算机代数系统，作者 Bernard Parisse、Renée De Graeve，GNU General Public License 第 3 版或更新版本（GPL-3.0-or-later）。用来求零点、极值点、定积分的精确值。

使用的是作者发布的 WebAssembly 版（`giacwasm.js`，取自上面网站的 `giac/` 目录），没有修改：只是把其中以 base64 内嵌的 wasm 原样取出存成 `giac.wasm`，加载脚本里相应的那一串换成文件名，得到 `giac-loader.js`。Mac 版在 App 里的 `Contents/Resources/Giac`（源码仓库的 `Resources/Giac`），由系统的 JavaScriptCore 运行；Windows 版在安装包的 `site/giac`，由 WebView2 运行。浏览器里的网页版不带它。

Giac 的完整源代码可以从上面的网站获取，也可以从 npm 的 `giac` 包（https://www.npmjs.com/package/giac ）获取。GPL 第 3 版第 13 条允许它和按 AGPL 第 3 版发布的 GeoSketch 合在一起分发，两部分各自按自己的许可证。

## MathJax

https://www.mathjax.org/ ，版本 3.2.2，Copyright (c) The MathJax Consortium，Apache License 2.0。用来排版标注里的公式：Mac 版在 App 里的 `Contents/Resources/MathJax`（源码仓库的 `Resources/MathJax`，许可证全文是其中的 `LICENSE`），Windows 版在安装包的 `site/vendor`（许可证全文 `site/vendor/LICENSE-MathJax-Apache-2.0.txt`）。没有修改。

## MathLive

https://mathlive.io/ ，版本 0.111.4，Copyright (c) 2017 - present Arno Gourdol，MIT License。用来做可视化公式输入（标注、文本、曲线方程的输入框），自带的 KaTeX 字体同样是 MIT License。Mac 版在 App 里的 `Contents/Resources/MathLive`（源码仓库的 `Resources/MathLive`，许可证全文是其中的 `LICENSE.txt`；`editor.html` 是 GeoSketch 自己写的外壳），网页版和 Windows 版在 `vendor/mathlive`。没有修改。

## Microsoft WebView2 SDK（只用于 Windows 桌面版）

https://www.nuget.org/packages/Microsoft.Web.WebView2 ，版本 1.0.4370.26，Copyright (C) Microsoft Corporation，BSD 风格许可证（全文和第三方声明见安装包里的 `WebView2-LICENSE.txt`、`WebView2-NOTICE.txt`）。
