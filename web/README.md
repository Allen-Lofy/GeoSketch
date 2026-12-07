# GeoSketch 网页版

和 Mac 版共用同一份代码（`Sources/` 里是指向 Mac 源码的链接，`Shims/` 用来代替苹果的框架），编译成 WebAssembly 在浏览器里运行。

- `web/build.sh`：编译，成品在 `build/web-dist/`
- `build/web-dist/GeoSketch.html`：单文件版，双击就能打开，不用联网
- `build/web-dist/index.html` 及其余文件：放到网站上用

需要 Swift 6.4.3 和对应的 Wasm SDK，默认在 `build/wasm-toolchain/` 里找，也可以用环境变量 `GEOSKETCH_WASM_TOOLCHAIN` 指定。
